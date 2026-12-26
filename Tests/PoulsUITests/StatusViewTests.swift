import AppKit
import PoulsCore
import XCTest
@testable import PoulsUI

@MainActor
final class StatusViewLayoutTests: XCTestCase {
    func testLargeurDeLElementProcesseur() {
        let slot = BarLayout.percentSlot
        XCTAssertGreaterThan(slot, 20)
        XCTAssertEqual(CPUStatusView.width(style: .text, showsPercent: false), 8 + slot)
        XCTAssertEqual(CPUStatusView.width(style: .text, showsPercent: true), 8 + slot)
        XCTAssertEqual(CPUStatusView.width(style: .bar, showsPercent: false), 14)
        XCTAssertEqual(CPUStatusView.width(style: .bar, showsPercent: true), 14 + 4 + slot)
        XCTAssertEqual(CPUStatusView.width(style: .graph, showsPercent: false), 40)
        XCTAssertEqual(CPUStatusView.width(style: .graph, showsPercent: true), 40 + 4 + slot)
    }

    func testLesChiffresOntTousLaMemeChasse() {
        // Sans cela, la largeur d'un pourcentage dépendrait de sa valeur.
        let widths = Set((0...9).map { BarLayout.width(of: "\($0)\($0)", font: BarLayout.font) })
        XCTAssertEqual(widths.count, 1)
        XCTAssertGreaterThanOrEqual(BarLayout.percentSlot, BarLayout.width(of: Format.barPercent(100), font: BarLayout.font))
    }

    func testAlignementSurLesPixels() {
        // Hauteur impaire : 11 points dans 22 laissent 5,5 points, soit 11 pixels entiers à l'échelle 2.
        XCTAssertEqual(BarLayout.glyphOrigin(in: 22, glyphHeight: 11, scale: 2), 5.5)
        // À l'échelle 1, pas de demi-pixel.
        XCTAssertEqual(BarLayout.glyphOrigin(in: 22, glyphHeight: 11, scale: 1), 6)
        XCTAssertEqual(BarLayout.glyphOrigin(in: 22, glyphHeight: 14, scale: 2), 4)
        let baseline = BarLayout.baseline(in: 22, scale: 2)
        XCTAssertEqual(baseline * 2, (baseline * 2).rounded())
    }
}

@MainActor
final class StatusViewBehaviourTests: XCTestCase {
    private let graph = CPUDisplayState(style: .graph, showsText: false, percent: nil, barLevel: 0,
                                        columns: [UInt8](repeating: 3, count: 32))

    func testLaVueNeDemandeUnDessinQueSiLEtatChange() {
        let view = CPUStatusView(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
        XCTAssertNil(view.displayedState)
        XCTAssertTrue(view.show(graph))
        XCTAssertFalse(view.show(graph))
        XCTAssertFalse(view.show(graph))
        var other = graph
        other.columns[31] = 9
        XCTAssertTrue(view.show(other))
        XCTAssertEqual(view.redrawsRequested, 2)
        XCTAssertEqual(view.redrawsAvoided, 2)
        XCTAssertEqual(view.displayedState, other)
    }

    func testIdemPourLaBatterie() {
        let state = Rendering.battery(58, toEmpty: 205)
        let view = BatteryStatusView(frame: NSRect(x: 0, y: 0, width: 96, height: 22))
        XCTAssertTrue(view.show(state))
        XCTAssertFalse(view.show(Rendering.battery(58, toEmpty: 205)))
        XCTAssertTrue(view.show(Rendering.battery(58, toEmpty: 204)))
        XCTAssertEqual(view.redrawsRequested, 2)
        XCTAssertEqual(view.redrawsAvoided, 1)
    }

    func testChaqueDessinEstCompte() {
        let view = Rendering.cpuView(graph)
        XCTAssertEqual(view.drawCount, 0)
        let renderer = OffscreenRenderer()
        renderer.draw(view)
        renderer.draw(view)
        XCTAssertEqual(view.drawCount, 2)
    }

    /// Contenu du sous-calque de l'élément, après remplacement direct.
    private func contents(of view: StatusElementView) -> CGImage? {
        guard let value = view.layer?.sublayers?.first?.contents else { return nil }
        // `contents` est un `Any?` : on vérifie le type avant de le convertir.
        guard CFGetTypeID(value as CFTypeRef) == CGImage.typeID else { return nil }
        return (value as! CGImage)
    }

    func testMiseAJourDirecteAvecUnSeulEcran() throws {
        let view = CPUStatusView(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
        view.directUpdatesAllowed = true
        view.show(graph, now: 0)
        XCTAssertEqual(view.completeUpdates, 1)
        XCTAssertEqual(view.drawCount, 0, "le passage complet est laissé à AppKit")
        var next = graph
        next.columns[31] = 9
        view.show(next, now: 2)
        XCTAssertEqual(view.directUpdates, 1)
        XCTAssertEqual(view.drawCount, 1, "la mise à jour directe dessine tout de suite")
        let first = try XCTUnwrap(contents(of: view))
        XCTAssertEqual(first.width, 80)
        XCTAssertEqual(first.height, 44)
        // État identique : ni dessin, ni changement de calque.
        view.show(next, now: 4)
        XCTAssertEqual(view.drawCount, 1)
        XCTAssertTrue(contents(of: view) === first)
        // Dix secondes après le premier passage, les répliques sont rattrapées une fois.
        view.show(next, now: 10)
        view.show(next, now: 20)
        XCTAssertEqual(view.completeUpdates, 2)
        XCTAssertEqual(view.directUpdates, 1)
        XCTAssertEqual(view.redrawsRequested, 2)
    }

    func testLesDeuxCheminsDonnentLaMemeImage() throws {
        let view = CPUStatusView(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
        view.appearance = Rendering.appearance(dark: true)
        view.directUpdatesAllowed = true
        view.show(CPUDisplayState(style: .graph, showsText: false, percent: nil, barLevel: 0,
                                  columns: [UInt8](repeating: 1, count: 32)), now: 0)
        view.show(graph, now: 1)
        let direct = try XCTUnwrap(contents(of: view)?.dataProvider?.data as Data?)
        view.updateLayer()
        let complete = try XCTUnwrap(contents(of: view)?.dataProvider?.data as Data?)
        XCTAssertEqual(direct, complete)
        // Et c'est bien le dessin attendu : non vide, identique au rendu hors écran.
        XCTAssertTrue(direct.contains { $0 != 0 })
        let offscreen = OffscreenRenderer()
        offscreen.draw(view)
        XCTAssertEqual(offscreen.image?.dataProvider?.data as Data?, direct)
    }

    func testPlusieursEcransPassentToujoursParAppKit() {
        let view = CPUStatusView(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
        for step in 0..<10 {
            var state = graph
            state.columns[31] = UInt8(step)
            view.show(state, now: Double(step))
        }
        XCTAssertEqual(view.completeUpdates, 10)
        XCTAssertEqual(view.directUpdates, 0)
    }

    func testLesClicsTraversentLaVue() {
        let view = Rendering.cpuView(graph)
        XCTAssertNil(view.hitTest(NSPoint(x: 10, y: 10)))
        XCTAssertFalse(view.isOpaque)
    }

    func testValeurPourLesAidesTechniques() {
        let view = Rendering.cpuView(graph)
        XCTAssertTrue(view.isAccessibilityElement())
        XCTAssertNil(view.accessibilityValue())
        var asked = 0
        view.spokenValue = {
            asked += 1
            return "12 %"
        }
        // Calculée à la demande seulement.
        XCTAssertEqual(asked, 0)
        XCTAssertEqual(view.accessibilityValue() as? String, "12 %")
        XCTAssertEqual(asked, 1)
    }

    func testUnChangementDEchelleRedessineSansChangerLEtat() {
        let view = Rendering.cpuView(graph)
        view.setPixelScale(1)
        XCTAssertEqual(view.pixelScale, 1)
        view.setPixelScale(0)
        XCTAssertEqual(view.pixelScale, 1)
        XCTAssertEqual(view.redrawsRequested, 1)
        XCTAssertEqual(view.displayedState, graph)
    }
}

/// Rendu hors écran : on vérifie les pixels eux-mêmes.
@MainActor
final class StatusRenderingTests: XCTestCase {
    private func graphState(_ columns: [UInt8], percent: Int? = nil) -> CPUDisplayState {
        CPUDisplayState(style: .graph, showsText: percent != nil, percent: percent, barLevel: 0, columns: columns)
    }

    func testGraphique() {
        var columns = [UInt8](repeating: 0, count: 32)
        columns[0] = 14
        columns[10] = 14
        columns[12] = 7
        columns[20] = 1
        let image = Rendered(Rendering.cpuView(graphState(columns)))
        // Le graphique occupe x de 4 à 36 et y de 4 à 18 ; une colonne par point.
        XCTAssertGreaterThan(image.alpha(16.5, 7.5), 200, "colonne 12, sous son niveau")
        XCTAssertTrue((15...80).contains(image.alpha(16.5, 11.5)), "colonne 12, au-dessus : fond seul")
        XCTAssertGreaterThan(image.alpha(14.5, 17.25), 200, "colonne 10, pleine hauteur")
        XCTAssertTrue((15...80).contains(image.alpha(15.5, 4.5)), "colonne 11, vide")
        XCTAssertGreaterThan(image.alpha(24.5, 4.25), 200, "colonne 20, un point de haut")
        XCTAssertTrue((15...80).contains(image.alpha(24.5, 5.25)))
        // Hors du graphique : rien.
        XCTAssertEqual(image.alpha(2, 11), 0)
        XCTAssertEqual(image.alpha(38, 11), 0)
        XCTAssertEqual(image.alpha(20, 2), 0)
        XCTAssertEqual(image.alpha(20, 20), 0)
        // Coins arrondis : la colonne 0, pleine, est rognée dans l'angle.
        XCTAssertEqual(image.alpha(4.25, 4.25), 0)
        XCTAssertGreaterThan(image.alpha(4.5, 11), 200)
    }

    func testGraphiqueALEchelle1() {
        var columns = [UInt8](repeating: 0, count: 32)
        columns[12] = 7
        let image = Rendered(Rendering.cpuView(graphState(columns)), scale: 1)
        XCTAssertEqual(image.renderer.pixelSize.width, 40)
        XCTAssertEqual(image.renderer.pixelSize.height, 22)
        XCTAssertGreaterThan(image.alpha(16.5, 7.5), 200)
        XCTAssertTrue((15...80).contains(image.alpha(16.5, 11.5)))
    }

    func testJauge() {
        let state = CPUDisplayState(style: .bar, showsText: false, percent: nil, barLevel: 5, columns: [])
        let image = Rendered(Rendering.cpuView(state))
        XCTAssertEqual(image.renderer.pixelSize.width, 28)
        // La jauge occupe x de 4 à 10, y de 4 à 18, remplie sur 5 points.
        XCTAssertGreaterThan(image.alpha(7, 6.5), 200)
        XCTAssertGreaterThan(image.alpha(7, 8.75), 200)
        XCTAssertTrue((15...80).contains(image.alpha(7, 9.25)))
        XCTAssertTrue((15...80).contains(image.alpha(7, 15)))
        XCTAssertEqual(image.alpha(2, 11), 0)
        XCTAssertEqual(image.alpha(12, 11), 0)
        let empty = Rendered(Rendering.cpuView(CPUDisplayState(style: .bar, showsText: false, percent: nil, barLevel: 0, columns: [])))
        XCTAssertTrue((15...80).contains(empty.alpha(7, 6.5)))
    }

    func testTexte() throws {
        let state = { (percent: Int?) in
            CPUDisplayState(style: .text, showsText: true, percent: percent, barLevel: 0, columns: [])
        }
        let image = Rendered(Rendering.cpuView(state(42)))
        let ink = try XCTUnwrap(image.inkBounds())
        let size = image.renderer.pixelSize
        // L'encre tient dans les marges et se termine à la marge droite.
        XCTAssertGreaterThanOrEqual(ink.minX, 7)
        XCTAssertLessThanOrEqual(ink.maxX, size.width - 7)
        XCTAssertGreaterThanOrEqual(ink.maxX, size.width - 12)
        // Les chiffres sont centrés en hauteur, à un pixel et demi près.
        XCTAssertEqual(Double(ink.minY + ink.maxY) / 2, Double(size.height) / 2, accuracy: 2.5)
        XCTAssertNotEqual(image.bytes, Rendered(Rendering.cpuView(state(43))).bytes)
        XCTAssertNotNil(Rendered(Rendering.cpuView(state(nil))).inkBounds(), "valeur absente : un tiret")
        // Un nombre court laisse la gauche vide : la largeur de l'élément, elle, ne bouge pas.
        let short = try XCTUnwrap(Rendered(Rendering.cpuView(state(4))).inkBounds())
        let long = try XCTUnwrap(Rendered(Rendering.cpuView(state(100))).inkBounds())
        XCTAssertGreaterThan(short.minX, long.minX + 10)
        XCTAssertEqual(short.maxX, long.maxX)
    }

    func testGraphiqueAvecPourcentage() throws {
        let columns = [UInt8](repeating: 6, count: 32)
        let view = Rendering.cpuView(graphState(columns, percent: 37))
        let image = Rendered(view)
        let width = view.bounds.width
        // Le graphique reste à droite ; le texte est à sa gauche.
        XCTAssertGreaterThan(image.alpha(width - 20, 6), 200)
        let textInk = try XCTUnwrap(image.inkBounds(columns: 0..<Int((width - 36 - 4) * 2)))
        XCTAssertGreaterThanOrEqual(textInk.minX, 7)
        XCTAssertLessThanOrEqual(CGFloat(textInk.maxX), (width - 40) * 2)
    }

    func testCouleursClairesEtSombres() {
        let columns = [UInt8](repeating: 10, count: 32)
        let light = Rendered(Rendering.cpuView(graphState(columns), dark: false)).pixel(20, 8)
        let dark = Rendered(Rendering.cpuView(graphState(columns), dark: true)).pixel(20, 8)
        XCTAssertLessThan(light.red, 40)
        XCTAssertGreaterThan(light.alpha, 200)
        XCTAssertGreaterThan(dark.red, 200)
        XCTAssertGreaterThan(dark.alpha, 200)
    }

    func testAucunEtatRienNEstDessine() {
        let view = CPUStatusView(frame: NSRect(x: 0, y: 0, width: 40, height: 22))
        XCTAssertNil(Rendered(view).inkBounds())
    }
}
