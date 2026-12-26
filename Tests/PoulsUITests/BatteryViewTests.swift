import AppKit
import PoulsCore
import XCTest
@testable import PoulsUI

/// Toutes les apparences possibles dans un état.
private func allAppearances(_ phase: BatteryState.Phase) -> [BatteryAppearance] {
    BatteryText.choices(for: phase).flatMap { text in
        [true, false].flatMap { cell in
            BatterySymbol.allCases.map { symbol in
                BatteryAppearance(text: text, showsCell: cell, symbol: symbol, levelColor: .automatic).sanitized(for: phase)
            }
        }
    }
}

/// Lectures qui couvrent toutes les longueurs de texte possibles dans un état.
@MainActor
private func readings(_ phase: BatteryState.Phase) -> [BatteryState] {
    let minutes: [Int?] = [nil, 1, 9, 59, 60, 599, 600, 1_439, 5_999]
    let percents = [0, 1, 9, 10, 11, 44, 88, 99, 100]
    return percents.flatMap { percent -> [BatteryState] in
        switch phase {
        case .charging:
            minutes.map { Rendering.state(percent, ac: true, charging: true, toFull: $0) }
        case .discharging:
            minutes.map { Rendering.state(percent, toEmpty: $0) }
        case .pluggedNotCharging:
            percent < 100 ? [Rendering.state(percent, ac: true)] : []
        case .charged:
            [Rendering.state(percent, ac: true, charged: true)]
        }
    }
}

@MainActor
final class BatteryLayoutTests: XCTestCase {
    func testLaLargeurNeDependPasDeLaValeur() {
        for phase in BatteryState.Phase.allCases {
            for appearance in allAppearances(phase) {
                var appearances = BatteryAppearances()
                appearances[phase] = appearance
                let states = readings(phase)
                XCTAssertTrue(states.allSatisfy { $0.phase == phase })
                let widths = Set(states.map { BatteryStatusView.width(for: BatteryDisplayState(state: $0, appearances: appearances)) })
                XCTAssertEqual(widths.count, 1, "\(phase) \(appearance)")
            }
        }
    }

    func testLargeurs() {
        let width = { (state: BatteryDisplayState) in BatteryStatusView.width(for: state) }
        // Marges de 1 point, texte, 5,5 points, pile de 25 points.
        XCTAssertEqual(width(Rendering.battery(76, ac: true, charging: true, toFull: 52)), 59, "largeur en points")
        XCTAssertEqual(width(Rendering.battery(44, toEmpty: 142)), 59)
        XCTAssertEqual(width(Rendering.battery(80, ac: true)), 53)
        XCTAssertEqual(width(Rendering.battery(100, ac: true, charged: true)), 67)
        XCTAssertEqual(width(Rendering.battery(44) { $0.text = .nothing }), 27)
        XCTAssertEqual(width(Rendering.battery(44) { $0.showsCell = false }), 29)
        XCTAssertEqual(width(Rendering.battery(44) { $0.text = .nothing; $0.showsCell = false; $0.symbol = .bolt }), 12)
        XCTAssertEqual(width(BatteryDisplayState(state: nil, appearances: .standard)), 27)
    }

    /// Dessine l'élément au milieu d'une toile plus grande : ce qui déborderait se verrait.
    private final class Canvas: NSView {
        var state: BatteryDisplayState?
        static let margin: CGFloat = 10
        override func draw(_ dirtyRect: NSRect) {
            guard let state, let context = NSGraphicsContext.current?.cgContext else { return }
            context.translateBy(x: Self.margin, y: Self.margin)
            BatteryArtwork().draw(state, in: context, height: Rendering.barHeight, scale: 2, palette: .light)
        }
    }

    func testRienNeDeborde() throws {
        for phase in BatteryState.Phase.allCases {
            for appearance in allAppearances(phase) {
                var appearances = BatteryAppearances()
                appearances[phase] = appearance
                for reading in readings(phase) where [0, 9, 88, 100].contains(reading.percent) {
                    let state = BatteryDisplayState(state: reading, appearances: appearances)
                    let width = BatteryStatusView.width(for: state)
                    let canvas = Canvas(frame: NSRect(x: 0, y: 0, width: width + 20, height: Rendering.barHeight + 20))
                    canvas.state = state
                    let ink = try XCTUnwrap(Rendered(canvas).inkBounds(), "\(phase) \(appearance) : rien de visible")
                    XCTAssertGreaterThanOrEqual(ink.minX, 20, "\(phase) \(reading) \(appearance)")
                    XCTAssertLessThan(ink.maxX, Int(width) * 2 + 20, "\(phase) \(reading) \(appearance)")
                    XCTAssertGreaterThanOrEqual(ink.minY, 20)
                    XCTAssertLessThan(ink.maxY, 20 + Int(Rendering.barHeight) * 2)
                }
            }
        }
    }
}

/// Rendu hors écran : on vérifie les pixels eux-mêmes.
@MainActor
final class BatteryRenderingTests: XCTestCase {
    /// Pile seule : corps de x = 1 à 23 et de y = 5 à 17, intérieur de 3,5 à 20,5.
    private func cell(_ percent: Int, ac: Bool = false, charging: Bool = false, charged: Bool = false, dark: Bool = false,
                      _ change: (inout BatteryAppearance) -> Void = { _ in }) -> Rendered {
        Rendered(Rendering.batteryView(Rendering.battery(percent, ac: ac, charging: charging, charged: charged) {
            $0.text = .nothing
            change(&$0)
        }, dark: dark))
    }

    func testPile() {
        // 58 % : 20 demi-points, de x = 3,5 à 13,5.
        let image = cell(58)
        XCTAssertGreaterThan(image.alpha(4.25, 11), 250)
        XCTAssertGreaterThan(image.alpha(13.25, 11), 250)
        XCTAssertEqual(image.alpha(13.75, 11), 0, "au-delà du niveau : vide")
        XCTAssertEqual(image.alpha(20, 11), 0)
        // Contour et borne, plus légers que le niveau.
        XCTAssertTrue((120...200).contains(image.alpha(1.25, 11)), "contour gauche")
        XCTAssertTrue((120...200).contains(image.alpha(22.75, 11)), "contour droit")
        XCTAssertTrue((120...200).contains(image.alpha(24.75, 11)), "borne")
        // Entre le contour et le niveau : un point et demi de vide.
        XCTAssertEqual(image.alpha(2.75, 11), 0)
        XCTAssertEqual(image.alpha(12, 6.75), 0)
        XCTAssertEqual(image.alpha(23.25, 11), 0, "entre la pile et sa borne")
        // Rien au-dessus ni au-dessous de la pile.
        XCTAssertEqual(image.alpha(12, 4.25), 0)
        XCTAssertEqual(image.alpha(12, 17.75), 0)
    }

    func testNiveauxExtremes() {
        let full = cell(100)
        XCTAssertGreaterThan(full.alpha(20.25, 11), 250)
        XCTAssertEqual(full.alpha(20.75, 11), 0)
        XCTAssertEqual(cell(0).alpha(3.75, 11), 0)
        // 1 % : un pixel de large, sans rayon plus grand que lui.
        let trace = cell(1)
        XCTAssertGreaterThan(trace.alpha(3.75, 11), 200)
        XCTAssertEqual(trace.alpha(4.25, 11), 0)
    }

    func testALEchelle1() {
        let view = Rendering.batteryView(Rendering.battery(50) { $0.text = .nothing })
        let image = Rendered(view, scale: 1)
        // Sans demi-point, l'intérieur va de 3 à 21, et aucun bord n'est flou.
        XCTAssertEqual(image.alpha(2.5, 11.5), 0)
        XCTAssertEqual(image.alpha(3.5, 11.5), 255)
        XCTAssertEqual(image.alpha(11.5, 11.5), 255)
        XCTAssertEqual(image.alpha(12.5, 11.5), 0)
    }

    private func isClose(_ pixel: (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8), _ red: Int, _ green: Int, _ blue: Int) -> Bool {
        abs(Int(pixel.red) - red) < 4 && abs(Int(pixel.green) - green) < 4 && abs(Int(pixel.blue) - blue) < 4 && pixel.alpha > 250
    }

    func testCouleurs() {
        // En charge : un vert vif sur barre sombre, un vert plus foncé sur barre claire.
        XCTAssertTrue(isClose(cell(76, ac: true, charging: true, dark: true).pixel(4.25, 11), 52, 255, 0))
        XCTAssertTrue(isClose(cell(76, ac: true, charging: true).pixel(4.25, 11), 17, 126, 34))
        // Automatique : la couleur du texte.
        XCTAssertTrue(isClose(cell(44).pixel(4.25, 11), 0, 0, 0))
        XCTAssertTrue(isClose(cell(44, dark: true).pixel(4.25, 11), 255, 255, 255))
        // Rouge à 10 % et moins, sur batterie seulement.
        XCTAssertTrue(isClose(cell(10).pixel(3.75, 11), 214, 33, 28))
        XCTAssertTrue(isClose(cell(10, dark: true).pixel(3.75, 11), 255, 112, 104))
        XCTAssertTrue(isClose(cell(11).pixel(3.75, 11), 0, 0, 0))
        XCTAssertTrue(isClose(cell(10, ac: true, charging: true, dark: true).pixel(3.75, 11), 52, 255, 0))
        // Chaque couleur se distingue des autres, en clair comme en sombre.
        for dark in [false, true] {
            let colors = BatteryLevelColor.allCases.map { color -> [UInt8] in
                let pixel = cell(44, dark: dark) { $0.levelColor = color }.pixel(4.25, 11)
                return [pixel.red, pixel.green, pixel.blue]
            }
            XCTAssertEqual(Set(colors).count, BatteryLevelColor.allCases.count)
        }
    }

    func testSymboles() {
        let none = cell(100, ac: true, charged: true) { $0.symbol = .nothing }
        let bolt = cell(100, ac: true, charged: true) { $0.symbol = .bolt }
        let plug = cell(100, ac: true, charged: true) { $0.symbol = .plug }
        XCTAssertGreaterThan(none.alpha(12.25, 11), 250)
        XCTAssertGreaterThan(bolt.alpha(12.25, 11), 250, "éclair")
        XCTAssertGreaterThan(plug.alpha(12.25, 11), 250, "corps de la prise")
        // Les symboles dépassent de la pile, en haut et en bas.
        XCTAssertEqual(none.alpha(13.75, 17.75), 0)
        XCTAssertGreaterThan(bolt.alpha(13.75, 17.75), 200)
        XCTAssertGreaterThan(plug.alpha(13.75, 17.75), 200)
        XCTAssertGreaterThan(plug.alpha(12.25, 4.25), 200, "cordon")
        // Détourage : autour du symbole, ni niveau ni contour.
        XCTAssertGreaterThan(none.alpha(6.75, 11.25), 250)
        XCTAssertLessThan(plug.alpha(6.75, 11.25), 20)
        XCTAssertGreaterThan(none.alpha(12.25, 16.75), 120)
        XCTAssertEqual(plug.alpha(12.25, 16.75), 0, "entre les broches, le contour est effacé")
    }

    func testLaPriseEstPerceeEnPause() {
        let paused = cell(80, ac: true)
        let charged = cell(100, ac: true, charged: true)
        XCTAssertEqual(paused.alpha(12.25, 11.25), 0, "le fond de la barre se voit à travers")
        XCTAssertGreaterThan(paused.alpha(12.25, 9.25), 250)
        XCTAssertGreaterThan(charged.alpha(12.25, 11.25), 250)
    }

    func testTexteSurDeuxLignes() throws {
        let image = Rendered(Rendering.batteryView(Rendering.battery(76, ac: true, charging: true, toFull: 52)))
        // La pile commence à x = 33 ; le texte s'arrête cinq points et demi avant.
        let text = try XCTUnwrap(image.inkBounds(columns: 0..<64))
        XCTAssertLessThanOrEqual(text.maxX, 55)
        XCTAssertGreaterThanOrEqual(text.maxX, 51)
        // Chiffres de 6,3 points de haut ; un vide net sépare les deux lignes.
        let rows = (0..<44).map { row in (0..<64).contains { (image.renderer.pixel(x: $0, y: row)?.alpha ?? 0) > 60 } }
        let lines = rows.split(separator: false).map(\.count)
        XCTAssertEqual(lines.count, 2, "deux lignes : \(lines)")
        XCTAssertTrue(lines.allSatisfy { (12...15).contains($0) }, "\(lines)")
    }

    func testDureeEnCoursDeCalcul() {
        let unknown = Rendered(Rendering.batteryView(Rendering.battery(76, ac: true, charging: true)))
        let known = Rendered(Rendering.batteryView(Rendering.battery(76, ac: true, charging: true, toFull: 52)))
        XCTAssertEqual(unknown.renderer.pixelSize.width, known.renderer.pixelSize.width, "même place")
        // Le pourcentage et la pile sont identiques ; seule la première ligne change.
        XCTAssertNotEqual(unknown.bytes, known.bytes)
        XCTAssertEqual(Array(unknown.bytes[(118 * 4 * 24)...]), Array(known.bytes[(118 * 4 * 24)...]))
    }

    func testPauseCentreeSurLePourcentage() throws {
        let image = Rendered(Rendering.batteryView(Rendering.battery(80, ac: true)))
        let columns = { (rows: Range<Int>) -> [Bool] in
            (0..<52).map { x in rows.contains { (image.renderer.pixel(x: x, y: $0)?.alpha ?? 0) > 200 } }
        }
        let top = columns(8..<18)
        let bars = top.split(separator: false).map(\.count)
        XCTAssertEqual(bars, [4, 4], "deux barres de deux points")
        let bottom = columns(28..<42)
        let center = { (flags: [Bool]) in
            Double((flags.firstIndex(of: true) ?? 0) + (flags.lastIndex(of: true) ?? 0)) / 2
        }
        XCTAssertEqual(center(top), center(bottom), accuracy: 1.5)
    }

    func testRechargeeSurUneLigneCentree() throws {
        let image = Rendered(Rendering.batteryView(Rendering.battery(100, ac: true, charged: true)))
        let text = try XCTUnwrap(image.inkBounds(columns: 0..<76))
        XCTAssertEqual(Double(text.minY + text.maxY) / 2, 21.5, accuracy: 1.5, "centré sur la pile")
        XCTAssertGreaterThan(text.maxY - text.minY, 14, "plus grand que sur deux lignes")
    }

    // MARK: - Lisibilité

    private struct Backdrop {
        let name: String
        let dark: Bool
        let color: (Double, Double, Double)
    }

    /// Fonds de barre : clair, sombre, teintés par le papier peint, et sélectionnés (le système
    /// pose un voile sous l'élément).
    private let backdrops = [
        Backdrop(name: "claire", dark: false, color: (230, 232, 237)),
        Backdrop(name: "claire teintée", dark: false, color: (176, 206, 232)),
        Backdrop(name: "claire sélectionnée", dark: false, color: (201, 203, 208)),
        Backdrop(name: "sombre", dark: true, color: (33, 36, 43)),
        Backdrop(name: "sombre teintée", dark: true, color: (66, 38, 84)),
        Backdrop(name: "sombre sélectionnée", dark: true, color: (76, 79, 86)),
    ]

    private func contrast(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double {
        func luminance(_ color: (Double, Double, Double)) -> Double {
            func linear(_ value: Double) -> Double {
                let unit = value / 255
                return unit <= 0.04045 ? unit / 12.92 : pow((unit + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(color.0) + 0.7152 * linear(color.1) + 0.0722 * linear(color.2)
        }
        let (first, second) = (luminance(a), luminance(b))
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    /// Couleur obtenue en posant un pixel du rendu sur un fond.
    private func blend(_ pixel: (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8), over color: (Double, Double, Double)) -> (Double, Double, Double) {
        let rest = 1 - Double(pixel.alpha) / 255
        return (Double(pixel.red) + color.0 * rest, Double(pixel.green) + color.1 * rest, Double(pixel.blue) + color.2 * rest)
    }

    func testLisibleSurTousLesFonds() {
        for backdrop in backdrops {
            // Pixel le plus opaque du texte seul, puis du symbole pause.
            for (name, state, rows) in [
                ("texte", Rendering.battery(80, ac: true), 26..<44), ("symbole pause", Rendering.battery(80, ac: true), 0..<20),
                ("texte seul", Rendering.battery(100, ac: true, charged: true), 0..<44),
            ] {
                let renderer = Rendered(Rendering.batteryView(state, dark: backdrop.dark)).renderer
                let pixels = rows.flatMap { y in (0..<50).compactMap { renderer.pixel(x: $0, y: y) } }
                if let ink = pixels.max(by: { $0.alpha < $1.alpha }) {
                    XCTAssertGreaterThan(contrast(blend(ink, over: backdrop.color), backdrop.color), 7, "\(name) sur barre \(backdrop.name)")
                }
            }
            let image = cell(44, dark: backdrop.dark)
            let outline = blend(image.pixel(1.25, 11), over: backdrop.color)
            XCTAssertGreaterThan(contrast(outline, backdrop.color), 3, "contour sur barre \(backdrop.name)")
            for color in BatteryLevelColor.allCases {
                let level = blend(cell(44, dark: backdrop.dark) { $0.levelColor = color }.pixel(4.25, 11), over: backdrop.color)
                XCTAssertGreaterThan(contrast(level, backdrop.color), 3, "\(color.rawValue) sur barre \(backdrop.name)")
            }
        }
    }

    // MARK: - Planche

    /// Rendus synthétiques de la batterie sur chaque fond.
    func testPlanche() throws {
        let states: [(String, BatteryDisplayState)] = [
            ("En charge", Rendering.battery(76, ac: true, charging: true, toFull: 52)),
            ("Sur batterie", Rendering.battery(44, toEmpty: 142)),
            ("En pause", Rendering.battery(80, ac: true)),
            ("Rechargée", Rendering.battery(100, ac: true, charged: true)),
            ("En charge, calcul en cours", Rendering.battery(76, ac: true, charging: true)),
            ("Sur batterie, 9 %", Rendering.battery(9, toEmpty: 12)),
            ("Sur batterie, plus de 10 h", Rendering.battery(100, toEmpty: 754)),
        ]
        let zoom: CGFloat = 2
        let labelWidth: CGFloat = 210, cellWidth: CGFloat = 150 * zoom + 24, rowHeight: CGFloat = 44 * zoom + 24, header: CGFloat = 34
        let columns = backdrops.count
        let size = CGSize(width: labelWidth + CGFloat(columns) * cellWidth, height: header + CGFloat(states.count) * rowHeight)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.interpolationQuality = .none
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        func label(_ text: String, x: CGFloat, y: CGFloat) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: text, attributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.black]))
            context.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, context)
        }
        func place(_ image: CGImage, x: CGFloat, y: CGFloat) {
            let size = CGSize(width: CGFloat(image.width) * zoom, height: CGFloat(image.height) * zoom)
            context.draw(image, in: CGRect(x: x + cellWidth - 12 - size.width, y: y + (rowHeight - size.height) / 2, width: size.width, height: size.height))
        }
        for (row, state) in states.enumerated() {
            let y = size.height - header - CGFloat(row + 1) * rowHeight
            label(state.0, x: 12, y: y + rowHeight / 2 - 5)
            for (column, backdrop) in backdrops.enumerated() {
                let x = labelWidth + CGFloat(column) * cellWidth
                if row == 0 { label("Barre \(backdrop.name)", x: x + 12, y: size.height - 22) }
                context.setFillColor(CGColor(srgbRed: backdrop.color.0 / 255, green: backdrop.color.1 / 255, blue: backdrop.color.2 / 255, alpha: 1))
                context.fill(CGRect(x: x, y: y, width: cellWidth, height: rowHeight))
                place(try XCTUnwrap(Rendered(Rendering.batteryView(state.1, dark: backdrop.dark)).renderer.image), x: x, y: y)
            }
        }
        let image = try XCTUnwrap(context.makeImage())
        try Rendering.write(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), name: "../planche-batterie.png")
    }
}
