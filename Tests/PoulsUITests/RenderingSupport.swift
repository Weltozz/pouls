import AppKit
import PoulsCore
import XCTest
@testable import PoulsUI

/// Outils communs aux tests de rendu : toutes les vues sont dessinées hors écran, dans
/// une image en mémoire. Aucune fenêtre n'est ouverte, rien n'est capturé à l'écran.
@MainActor
enum Rendering {
    /// Hauteur de la barre de menus, en points.
    static let barHeight: CGFloat = 22

    static func appearance(dark: Bool) -> NSAppearance? {
        NSAppearance(named: dark ? .darkAqua : .aqua)
    }

    static func cpuView(_ state: CPUDisplayState, dark: Bool = false) -> CPUStatusView {
        let width = CPUStatusView.width(style: state.style, showsPercent: state.style != .text && state.showsText)
        let view = CPUStatusView(frame: NSRect(x: 0, y: 0, width: width, height: barHeight))
        view.appearance = appearance(dark: dark)
        view.show(state)
        return view
    }

    static func batteryView(_ state: BatteryDisplayState, dark: Bool = false) -> BatteryStatusView {
        let view = BatteryStatusView(frame: NSRect(x: 0, y: 0, width: BatteryStatusView.width(for: state), height: barHeight))
        view.appearance = appearance(dark: dark)
        view.show(state)
        return view
    }

    static func state(_ percent: Int, ac: Bool = false, charging: Bool = false, charged: Bool = false,
                      toEmpty: Int? = nil, toFull: Int? = nil) -> BatteryState {
        BatteryState(percent: percent, isOnACPower: ac, isCharging: charging, isCharged: charged,
                     minutesToEmpty: toEmpty, minutesToFull: toFull)
    }

    /// État affiché avec l'apparence d'origine, ou celle que `change` en tire.
    static func battery(_ percent: Int, ac: Bool = false, charging: Bool = false, charged: Bool = false,
                        toEmpty: Int? = nil, toFull: Int? = nil,
                        _ change: (inout BatteryAppearance) -> Void = { _ in }) -> BatteryDisplayState {
        display(state(percent, ac: ac, charging: charging, charged: charged, toEmpty: toEmpty, toFull: toFull), change)
    }

    static func display(_ state: BatteryState, _ change: (inout BatteryAppearance) -> Void = { _ in }) -> BatteryDisplayState {
        var appearances = BatteryAppearances()
        change(&appearances[state.phase])
        return BatteryDisplayState(state: state, appearances: appearances)
    }

    /// Dossier des instantanés : `build/instantanes` à la racine du dépôt.
    static var snapshotDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("build/instantanes", isDirectory: true)
    }

    static func write(_ data: Data?, name: String) throws {
        let directory = snapshotDirectory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try XCTUnwrap(data, "image vide : \(name)").write(to: directory.appendingPathComponent(name))
    }
}

/// Une image dessinée, avec des accès en coordonnées de la vue (points, origine en bas à gauche).
@MainActor
struct Rendered {
    let renderer = OffscreenRenderer()
    let height: CGFloat
    let scale: Int

    init(_ view: NSView, scale: Int = 2) {
        (view as? StatusElementView)?.setPixelScale(scale)
        height = view.bounds.height
        self.scale = scale
        XCTAssertTrue(renderer.draw(view, scale: scale))
    }

    func pixel(_ x: CGFloat, _ y: CGFloat) -> (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8) {
        let column = Int(x * CGFloat(scale))
        let row = Int((height - y) * CGFloat(scale))
        return renderer.pixel(x: column, y: row) ?? (0, 0, 0, 0)
    }

    func alpha(_ x: CGFloat, _ y: CGFloat) -> Int {
        Int(pixel(x, y).alpha)
    }

    /// Rectangle englobant l'encre, en pixels (origine en haut à gauche). `nil` si l'image est vide.
    func inkBounds(columns: Range<Int>? = nil) -> (minX: Int, maxX: Int, minY: Int, maxY: Int)? {
        let size = renderer.pixelSize
        var bounds: (minX: Int, maxX: Int, minY: Int, maxY: Int)?
        for y in 0..<size.height {
            for x in columns ?? 0..<size.width {
                guard let pixel = renderer.pixel(x: x, y: y), pixel.alpha > 0 else { continue }
                if let current = bounds {
                    bounds = (min(current.minX, x), max(current.maxX, x), min(current.minY, y), max(current.maxY, y))
                } else {
                    bounds = (x, x, y, y)
                }
            }
        }
        return bounds
    }

    /// Tous les octets de l'image, pour comparer deux rendus.
    var bytes: [UInt8] {
        let size = renderer.pixelSize
        var result: [UInt8] = []
        result.reserveCapacity(size.width * size.height * 4)
        for y in 0..<size.height {
            for x in 0..<size.width {
                let pixel = renderer.pixel(x: x, y: y) ?? (0, 0, 0, 0)
                result.append(contentsOf: [pixel.red, pixel.green, pixel.blue, pixel.alpha])
            }
        }
        return result
    }
}

/// Planche d'instantanés : chaque vue est dessinée sur fond clair et sur fond sombre,
/// agrandie, avec son libellé. Sert à l'inspection visuelle du rendu.
@MainActor
struct ContactSheet {
    struct Entry {
        let label: String
        let make: (_ dark: Bool) -> NSView
    }

    var entries: [Entry] = []
    /// Agrandissement appliqué au rendu à l'échelle 2.
    var zoom: CGFloat = 2
    var labelWidth: CGFloat = 250
    var columnWidth: CGFloat = 0

    mutating func add(_ label: String, _ make: @escaping (_ dark: Bool) -> NSView) {
        entries.append(Entry(label: label, make: make))
    }

    func pngData() -> Data? {
        let renderer = OffscreenRenderer()
        var images: [(light: CGImage, dark: CGImage)] = []
        for entry in entries {
            guard renderer.draw(entry.make(false)), let light = renderer.image,
                  renderer.draw(entry.make(true)), let dark = renderer.image
            else { return nil }
            images.append((light, dark))
        }
        let padding: CGFloat = 14
        let cellWidth = max(columnWidth, (images.map { CGFloat($0.light.width) }.max() ?? 0) * zoom) + 2 * padding
        let heights = images.map { CGFloat($0.light.height) * zoom + 2 * padding }
        let width = Int(labelWidth + 2 * cellWidth)
        let height = Int(heights.reduce(0, +))
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .none
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // Fonds proches de ceux d'une barre de menus claire et d'une barre sombre.
        context.setFillColor(CGColor(srgbRed: 0.90, green: 0.91, blue: 0.93, alpha: 1))
        context.fill(CGRect(x: labelWidth, y: 0, width: cellWidth, height: CGFloat(height)))
        context.setFillColor(CGColor(srgbRed: 0.13, green: 0.14, blue: 0.17, alpha: 1))
        context.fill(CGRect(x: labelWidth + cellWidth, y: 0, width: cellWidth, height: CGFloat(height)))

        let font = NSFont.systemFont(ofSize: 13)
        var top = CGFloat(height)
        for (index, pair) in images.enumerated() {
            let rowHeight = heights[index]
            top -= rowHeight
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: entries[index].label,
                attributes: [.font: font, .foregroundColor: NSColor.black]
            ))
            context.textPosition = CGPoint(x: 10, y: top + rowHeight / 2 - 4)
            CTLineDraw(line, context)
            for (column, image) in [pair.light, pair.dark].enumerated() {
                let size = CGSize(width: CGFloat(image.width) * zoom, height: CGFloat(image.height) * zoom)
                context.draw(image, in: CGRect(
                    x: labelWidth + CGFloat(column) * cellWidth + padding,
                    y: top + padding, width: size.width, height: size.height
                ))
            }
        }
        guard let image = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}

/// Image composée en mémoire, dont on compare les pixels (origine en haut à gauche).
struct PixelImage {
    let width: Int
    let height: Int
    private(set) var bytes: [UInt8]

    init(_ image: CGImage, over background: CGColor? = nil) {
        width = image.width
        height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let (columns, rows) = (width, height)
        pixels.withUnsafeMutableBytes { data in
            guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
                data: data.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return }
            let frame = CGRect(x: 0, y: 0, width: columns, height: rows)
            if let background {
                context.setFillColor(background)
                context.fill(frame)
            }
            context.draw(image, in: frame)
        }
        bytes = pixels
    }

    private init(width: Int, height: Int, bytes: [UInt8]) {
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    func cropped(x: Int, y: Int, width: Int, height: Int) -> PixelImage {
        var result: [UInt8] = []
        for row in y..<(y + height) {
            result += bytes[((row * self.width + x) * 4)..<((row * self.width + x + width) * 4)]
        }
        return PixelImage(width: width, height: height, bytes: result)
    }

    /// Écart moyen, et part des pixels dont une composante diffère de plus d'un quart de l'échelle.
    func difference(from other: PixelImage) -> (mean: Double, far: Double) {
        var total = 0, far = 0
        for index in 0..<(width * height) {
            let gaps = (0..<3).map { abs(Int(bytes[index * 4 + $0]) - Int(other.bytes[index * 4 + $0])) }
            total += gaps.reduce(0, +)
            far += (gaps.max() ?? 0) > 64 ? 1 : 0
        }
        let count = Double(width * height)
        return (Double(total) / count / 3 / 255, Double(far) / count)
    }
}
