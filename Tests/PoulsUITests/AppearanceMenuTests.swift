import AppKit
import PoulsCore
import XCTest
@testable import PoulsUI

/// Batterie dont le test choisit chaque lecture.
private final class ScriptedBattery: BatterySource {
    var state: BatteryState?
    private(set) var reads = 0
    init(_ state: BatteryState?) { self.state = state }
    func readState() -> BatteryState? {
        reads += 1
        return state
    }
    func readDetails() -> BatteryDetails { .empty }
}

/// Menus et lectures, avec un contrôleur qui n'ajoute rien à la barre de menus.
@MainActor
final class AppearanceMenuTests: XCTestCase {
    private func controller(_ values: [String: Any] = [:], battery: BatteryState? = Rendering.state(44, toEmpty: 142))
        -> (AppController, MemorySettingsStore, ScriptedBattery) {
        let store = MemorySettingsStore(values: values), source = ScriptedBattery(battery)
        let controller = AppController(options: LaunchOptions(), store: store, batterySource: source, inMenuBar: false)
        controller.batteryState = battery
        controller.batteryPresent = battery != nil
        controller.buildMenus()
        // Retire la minuterie et la source d'alimentation, comme quand l'écran s'éteint.
        addTeardownBlock { @MainActor in controller.updateGate { $0.screensAsleep = true } }
        return (controller, store, source)
    }

    private func appearanceMenu(in menu: NSMenu) throws -> NSMenu {
        try XCTUnwrap(menu.items.first { $0.title == "Apparence de la batterie" }?.submenu)
    }

    /// Déroule le sous-menu d'un état, comme AppKit : le délégué le remplit à ce moment-là.
    private func unroll(_ title: String, in appearance: NSMenu) throws -> NSMenu {
        let menu = try XCTUnwrap(appearance.items.first { $0.title == title }?.submenu)
        menu.delegate?.menuNeedsUpdate?(menu)
        return menu
    }

    /// Pixels de l'aperçu d'un état.
    private func preview(of row: NSMenuItem) throws -> [UInt8] {
        PixelImage(try render([XCTUnwrap(row.image)], dark: false, over: CGColor(gray: 1, alpha: 1))).bytes
    }

    /// Choisit un article comme le ferait un clic : validation d'AppKit, puis action.
    private func choose(_ title: String, after header: String, in menu: NSMenu, _ controller: AppController) throws {
        let start = try XCTUnwrap(menu.items.firstIndex { $0.title == header })
        let item = try XCTUnwrap(menu.items[start...].first { $0.title == title })
        XCTAssertTrue(controller.validateMenuItem(item), "\(header) > \(title) est désactivé")
        controller.commandChosen(item)
    }

    func testUnSousMenuParEtatAvecSonApercu() throws {
        let (controller, _, _) = controller()
        for menu in [controller.batteryMenu, controller.cpuMenu] {
            let appearance = try appearanceMenu(in: menu)
            let rows = appearance.items.filter { $0.submenu != nil }
            XCTAssertEqual(rows.map(\.title), ["En charge", "Sur batterie", "En pause", "Rechargée"])
            XCTAssertTrue(rows.allSatisfy { $0.image != nil })
            XCTAssertEqual(Set(rows.compactMap { $0.image?.size.width }).count, 1, "titres alignés")
            XCTAssertEqual(appearance.items.last?.title, "Rétablir l\u{2019}apparence par défaut")
        }
    }

    /// Chaque aperçu est, au pixel près, l'élément tel que la barre le dessine dans cet état.
    func testChaqueApercuMontreSonEtat() throws {
        let (controller, _, _) = controller()
        let rows = try appearanceMenu(in: controller.batteryMenu).items.filter { $0.submenu != nil }
        let samples = [
            Rendering.battery(76, ac: true, charging: true, toFull: 52), Rendering.battery(44, toEmpty: 142),
            Rendering.battery(80, ac: true), Rendering.battery(100, ac: true, charged: true),
        ]
        let white = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)
        for (row, sample) in zip(rows, samples) {
            let image = PixelImage(try render([XCTUnwrap(row.image)], dark: false, over: white))
            let bar = PixelImage(try XCTUnwrap(Rendered(Rendering.batteryView(sample)).renderer.image), over: white)
            let gap = image.cropped(x: image.width - bar.width, y: 0, width: bar.width, height: bar.height).difference(from: bar)
            XCTAssertLessThan(gap.mean, 0.0005, row.title)
            XCTAssertEqual(gap.far, 0, row.title)
        }
    }

    /// Contenu exact de chaque sous-menu : aucune durée en pause ni une fois rechargée.
    func testContenuDesSousMenus() throws {
        let (controller, _, _) = controller()
        let appearance = try appearanceMenu(in: controller.batteryMenu)
        let timed = ["Durée et pourcentage", "Pourcentage seul", "Durée seule", "Aucun"]
        let texts = [
            "En charge": timed, "Sur batterie": timed,
            "En pause": ["Symbole pause et pourcentage", "Pourcentage seul", "Aucun"],
            "Rechargée": ["Pourcentage seul", "Aucun"],
        ]
        for (title, choices) in texts {
            let menu = try unroll(title, in: appearance)
            // AppKit remplace l'espace insécable par une espace simple dans les titres.
            let note = title == "Sur batterie" ? ["Toujours rouge à 10 % et moins"] : []
            let expected = ["Texte"] + choices + ["Pile", "Afficher la pile", "Symbole", "Éclair", "Prise", "Aucun", "Couleur du niveau",
                "Automatique (celle du texte)", "Vert", "Bleu", "Jaune", "Orange", "Rouge", "Rose"] + note
            XCTAssertEqual(menu.items.map { $0.title.replacingOccurrences(of: "\u{A0}", with: " ") }, expected, title)
            menu.delegate?.menuNeedsUpdate?(menu)
            XCTAssertEqual(menu.items.count, expected.count, "rempli une seule fois")
        }
    }

    func testUnClicChangeEnregistreEtMetLApercuAJour() throws {
        let (controller, store, _) = controller()
        let appearance = try appearanceMenu(in: controller.batteryMenu)
        let row = try XCTUnwrap(appearance.items.first { $0.title == "Sur batterie" })
        let menu = try unroll("Sur batterie", in: appearance)
        let before = try preview(of: row), untouched = try preview(of: XCTUnwrap(appearance.items.first))
        try choose("Durée seule", after: "Texte", in: menu, controller)
        try choose("Bleu", after: "Couleur du niveau", in: menu, controller)
        XCTAssertEqual(controller.settings.battery[.discharging].text, .time)
        XCTAssertEqual(controller.batteryDisplayState().levelColor, .blue)
        XCTAssertNil(controller.batteryDisplayState().percent)
        XCTAssertEqual(store.values["batterieSurBatterieTexte"] as? String, "duree")
        XCTAssertEqual(store.values["batterieSurBatterieCouleur"] as? String, "bleu")
        XCTAssertNotEqual(try preview(of: row), before, "l'aperçu montre la nouvelle apparence")
        XCTAssertEqual(try preview(of: XCTUnwrap(appearance.items.first)), untouched, "celui d'un autre état n'a pas bougé")
        // Les cases suivent.
        let chosen = try XCTUnwrap(menu.items.first { $0.title == "Durée seule" })
        XCTAssertTrue(controller.validateMenuItem(chosen))
        XCTAssertEqual(chosen.state, .on)
        // Retour à l'origine, dans l'autre menu.
        let reset = try XCTUnwrap(try appearanceMenu(in: controller.cpuMenu).items.last)
        XCTAssertTrue(controller.validateMenuItem(reset))
        controller.commandChosen(reset)
        XCTAssertEqual(controller.settings, .default)
        XCTAssertFalse(controller.validateMenuItem(reset), "plus rien à rétablir")
        XCTAssertEqual(try preview(of: row), before, "l'aperçu aussi est revenu")
    }

    func testLeDernierElementVisibleEstGrise() throws {
        let (controller, _, _) = controller()
        let menu = try unroll("Rechargée", in: try appearanceMenu(in: controller.batteryMenu))
        try choose("Aucun", after: "Texte", in: menu, controller)
        try choose("Aucun", after: "Symbole", in: menu, controller)
        let cell = try XCTUnwrap(menu.items.first { $0.title == "Afficher la pile" })
        XCTAssertFalse(controller.validateMenuItem(cell))
        XCTAssertEqual(cell.state, .on)
    }

    /// Les anciens réglages valent dès la lecture, mais rien n'est réécrit avant de savoir
    /// qu'aucune autre instance ne tourne.
    func testReglagesRepris() {
        let (controller, store, _) = controller(["batterieTemps": false, "intervalle": 5])
        XCTAssertEqual(controller.settings.interval, 5)
        XCTAssertEqual(controller.batteryDisplayState().lead, nil)
        XCTAssertEqual(controller.batteryDisplayState().percent, 44)
        XCTAssertEqual(store.values["batterieTemps"] as? Bool, false)
        XCTAssertNil(store.values["batterieEnChargeTexte"])
    }

    // MARK: - Lectures

    /// La batterie n'est lue que sur notification et au retour d'une suspension, jamais par la
    /// minuterie du processeur.
    func testAucuneInterrogationPeriodique() {
        let (controller, _, source) = controller()
        controller.applySettings()
        XCTAssertNil(controller.batteryElement.item, "rien dans la barre")
        XCTAssertTrue(controller.powerNotifier.isEnabled)
        var reads = source.reads
        controller.timer?.fire()
        controller.sampleCPU()
        XCTAssertEqual(source.reads, reads)
        controller.powerNotifier.onChange?()
        XCTAssertEqual(source.reads, reads + 1)
        controller.updateGate { $0.screensAsleep = true }
        XCTAssertFalse(controller.powerNotifier.isEnabled)
        XCTAssertNil(controller.timer)
        reads = source.reads
        controller.updateGate { $0.screensAsleep = false }
        XCTAssertTrue(controller.powerNotifier.isEnabled)
        XCTAssertEqual(source.reads, reads + 1, "un seul rattrapage")
    }

    func testDiagnosticDeLElementMasque() {
        let (controller, _, _) = controller()
        controller.applySettings()
        XCTAssertTrue(controller.batteryDescription.hasPrefix("Sur batterie : 2:22, 44%"))
        controller.settings.showBattery = false
        controller.applySettings()
        XCTAssertEqual(controller.batteryDescription, "masqué")
    }

    /// Le chemin de la notification du système, jusqu'à ce que montre la vue.
    func testBrancheEtDebranche() {
        let (controller, _, source) = controller()
        let view = controller.batteryView
        controller.showBattery()
        XCTAssertEqual(view.displayedState?.lead, .time(142))
        source.state = Rendering.state(44, ac: true, charging: true)
        controller.powerNotifier.onChange?()
        XCTAssertEqual(view.displayedState?.symbol, .bolt)
        XCTAssertEqual(view.displayedState?.levelColor, .green)
        XCTAssertEqual(view.displayedState?.lead, .time(nil), "pas l'ancienne durée")
        source.state = Rendering.state(44)
        controller.powerNotifier.onChange?()
        XCTAssertEqual(view.displayedState?.symbol, .nothing)
        XCTAssertEqual(view.displayedState?.lead, .time(nil))
        XCTAssertEqual(controller.counters.batteryEvents, 2)
        // Une notification qui n'apporte rien de visible ne redessine rien.
        let redraws = view.redrawsRequested
        controller.powerNotifier.onChange?()
        XCTAssertEqual(view.redrawsRequested, redraws)
    }

    func testUneLectureRateeNeGardePasLAncienneDuree() {
        let (controller, _, source) = controller()
        let view = controller.batteryView
        // Menu ouvert : il doit suivre la barre.
        controller.openMenu = controller.batteryMenu
        func menuTime() -> String? {
            controller.batteryDetail.rows.lazy.compactMap { row -> String? in
                if case .pair(label: "Temps restant", let value) = row { value } else { nil }
            }.first
        }
        controller.refreshBattery()
        XCTAssertEqual(menuTime(), "2\u{A0}h 22\u{A0}min")
        source.state = nil
        controller.refreshBattery()
        XCTAssertEqual(view.displayedState?.percent, 44)
        XCTAssertEqual(view.displayedState?.lead, .time(nil))
        XCTAssertEqual(menuTime(), "Calcul en cours")
        controller.refreshBattery()
        XCTAssertEqual(view.displayedState, BatteryDisplayState(state: nil, appearances: .standard), "deux échecs de suite")
        XCTAssertEqual(view.accessibilityValue() as? String, "état inconnu")
        source.state = Rendering.state(43, toEmpty: 139)
        controller.refreshBattery()
        XCTAssertEqual(view.displayedState?.lead, .time(139))
        XCTAssertEqual(view.accessibilityValue() as? String, DetailRows.spoken(Rendering.state(43, toEmpty: 139)))
    }

    func testDescriptionPourLeDiagnostic() {
        let text = { (state: BatteryState) in
            AppController.describe(BatteryDisplayState(state: state, appearances: .standard), phase: state.phase)
        }
        XCTAssertEqual(text(Rendering.state(76, ac: true, charging: true, toFull: 52)), "En charge : 0:52, 76%, pile, niveau 26 sur 34 (vert), éclair")
        XCTAssertEqual(text(Rendering.state(44)), "Sur batterie : -:--, 44%, pile, niveau 15 sur 34 (automatique)")
        XCTAssertEqual(text(Rendering.state(80, ac: true)), "En pause : symbole pause, 80%, pile, niveau 27 sur 34 (automatique), prise")
    }

    func testPhraseDesAidesTechniques() {
        XCTAssertEqual(DetailRows.spoken(Rendering.state(76, ac: true, charging: true, toFull: 52)), "76\u{A0}%, en charge, charge complète dans 52\u{A0}min")
        XCTAssertEqual(DetailRows.spoken(Rendering.state(44, toEmpty: 142)), "44\u{A0}%, sur batterie, temps restant 2\u{A0}h 22\u{A0}min")
        XCTAssertEqual(DetailRows.spoken(Rendering.state(44)), "44\u{A0}%, sur batterie, durée en cours de calcul")
        XCTAssertEqual(DetailRows.spoken(Rendering.state(100, ac: true, charging: true, toFull: 0)), "100\u{A0}%, en charge, charge complète dans moins d\u{2019}une minute")
        XCTAssertEqual(DetailRows.spoken(Rendering.state(80, ac: true)), "80\u{A0}%, charge en pause")
        XCTAssertEqual(DetailRows.spoken(Rendering.state(100, ac: true, charged: true)), "100\u{A0}%, rechargée")
    }

    // MARK: - Aperçus

    /// Dessine des images côte à côte sur un fond uni, comme le menu, à l'échelle 2.
    private func render(_ images: [NSImage], dark: Bool, over background: CGColor) throws -> CGImage {
        let width = images.map(\.size.width).reduce(0, +), height = images.map(\.size.height).max() ?? 0
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(width) * 2, height: Int(height) * 2, bitsPerComponent: 8, bytesPerRow: 0,
            space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.scaleBy(x: 2, y: 2)
        context.setFillColor(background)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        defer { NSGraphicsContext.current = previous }
        Rendering.appearance(dark: dark)?.performAsCurrentDrawingAppearance {
            var x: CGFloat = 0
            for image in images {
                image.draw(in: NSRect(origin: NSPoint(x: x, y: 0), size: image.size))
                x += image.size.width
            }
        }
        return try XCTUnwrap(context.makeImage())
    }

    /// L'aperçu suit l'apparence du menu, et son détourage n'efface pas le fond du menu.
    func testDessinDesApercus() throws {
        for dark in [false, true] {
            for phase in BatteryState.Phase.allCases {
                let image = BatteryPreview.image(for: phase, appearances: .standard)
                let pixels = PixelImage(try render([image], dark: dark, over: CGColor(srgbRed: 0.5, green: 0.2, blue: 0.2, alpha: 1)))
                let values = stride(from: 0, to: pixels.bytes.count, by: 4).map { Array(pixels.bytes[$0..<($0 + 4)]) }
                XCTAssertTrue(values.allSatisfy { $0[3] == 255 }, "le fond du menu n'est pas percé")
                XCTAssertTrue(values.contains(dark ? [255, 255, 255, 255] : [0, 0, 0, 255]), "texte de la bonne couleur")
                XCTAssertFalse(values.contains(dark ? [0, 0, 0, 255] : [255, 255, 255, 255]))
            }
            let images = BatteryState.Phase.allCases.map { BatteryPreview.image(for: $0, appearances: .standard) }
                + BatteryLevelColor.allCases.map(BatteryPreview.swatch)
            let strip = try render(images, dark: dark, over: CGColor(gray: dark ? 0.16 : 0.93, alpha: 1))
            try Rendering.write(NSBitmapImageRep(cgImage: strip).representation(using: .png, properties: [:]),
                                name: "apercus-\(dark ? "sombre" : "clair").png")
        }
    }
}
