import XCTest
@testable import PoulsCore

final class SettingsTests: XCTestCase {
    func testValeursParDefaut() {
        let settings = Settings(store: MemorySettingsStore())
        XCTAssertEqual(settings, .default)
        XCTAssertEqual(settings.interval, 2)
        XCTAssertEqual(settings.cpuStyle, .graph)
        XCTAssertTrue(settings.showCPU)
        XCTAssertTrue(settings.showBattery)
    }

    func testEnregistrementEtRelecture() {
        let store = MemorySettingsStore()
        var battery = BatteryAppearances()
        battery[.charging] = BatteryAppearance(text: .time, showsCell: false, symbol: .plug, levelColor: .orange)
        battery[.charged].levelColor = .pink
        let settings = Settings(interval: 10, cpuStyle: .bar, cpuShowsPercent: true, showCPU: true, showBattery: false, battery: battery)
        settings.save(to: store)
        XCTAssertEqual(Settings(store: store), settings)
        XCTAssertEqual(store.values["intervalle"] as? Int, 10)
        XCTAssertEqual(store.values["styleProcesseur"] as? String, "barre")
    }

    func testAvecDeVraiesPreferences() throws {
        // Un domaine temporaire, propre au test : les préférences de l'utilisateur ne sont pas touchées.
        let name = "local.pouls.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(Settings(store: defaults), .default)
        var settings = Settings.default
        settings.interval = 5
        settings.cpuStyle = .text
        settings.battery[.discharging].text = .percent
        settings.save(to: defaults)
        XCTAssertEqual(Settings(store: defaults), settings)
    }

    func testPreferencesInvalidesIgnorees() {
        let store = MemorySettingsStore(values: [
            "intervalle": 3,
            "styleProcesseur": "camembert",
            "pourcentageProcesseur": "oui",
            "afficherProcesseur": 12.5,
            "batterieIcone": ["tableau"],
        ])
        XCTAssertEqual(Settings(store: store), .default)
        XCTAssertEqual(Settings(store: MemorySettingsStore(values: ["intervalle": "2"])).interval, 2)
        XCTAssertEqual(Settings(store: MemorySettingsStore(values: ["intervalle": 0])).interval, 2)
        XCTAssertEqual(Settings(store: MemorySettingsStore(values: ["intervalle": -1])).interval, 2)
    }

    func testIlResteToujoursQuelqueChoseALEcran() {
        let hidden = Settings(interval: 2, cpuStyle: .graph, cpuShowsPercent: false, showCPU: false, showBattery: false,
                              battery: .standard)
        XCTAssertTrue(hidden.showCPU)
        let store = MemorySettingsStore(values: ["afficherProcesseur": false, "afficherBatterie": false])
        XCTAssertTrue(Settings(store: store).showCPU)
    }

    func testMacSansBatterie() {
        var settings = Settings.default
        settings.showCPU = false
        XCTAssertTrue(settings.visibleItems(batteryPresent: true) == (cpu: false, battery: true))
        // Sans batterie, l'élément processeur revient : sinon plus rien ne serait visible.
        XCTAssertTrue(settings.visibleItems(batteryPresent: false) == (cpu: true, battery: false))
    }
}

final class MenuCommandTests: XCTestCase {
    private let all: [MenuCommand] = [
        .interval(1), .interval(2), .interval(5), .interval(10),
        .cpuStyle(.text), .cpuStyle(.bar), .cpuStyle(.graph),
        .cpuPercent, .showCPU, .showBattery, .launchAtLogin, .quit, .resetBatteryAppearance,
    ] + BatteryState.Phase.allCases.flatMap { phase in
        BatteryText.choices(for: phase).map { .batteryText(phase, $0) } + [.batteryCell(phase)]
            + BatterySymbol.allCases.map { .batterySymbol(phase, $0) }
            + BatteryLevelColor.allCases.map { .batteryLevelColor(phase, $0) }
    }

    func testAllerRetourDesIdentifiants() {
        for command in all {
            XCTAssertEqual(MenuCommand(identifier: command.identifier), command, command.identifier)
        }
        XCTAssertEqual(Set(all.map(\.identifier)).count, all.count)
    }

    func testIdentifiantsInconnus() {
        for identifier in ["", "intervalle", "intervalle.3", "intervalle.deux", "style.camembert", "autre.chose", "quitter.vite",
                           "batterie", "batterie.EnCharge", "batterie.EnCharge.texte", "batterie.EnCharge.texte.pause-pourcentage",
                           "batterie.EnPause.texte.duree", "batterie.Rechargee.texte.duree-pourcentage", "batterie.Ailleurs.pile",
                           "batterie.EnCharge.pile.oui", "batterie.EnCharge.symbole.fusee", "batterie.EnCharge.couleur.mauve",
                           "batterie.EnCharge.couleur.vert.vif", "batterie.icone"] {
            XCTAssertNil(MenuCommand(identifier: identifier), identifier)
        }
    }

    func testCochesDesArticles() {
        let settings = Settings.default
        XCTAssertEqual(settings.state(of: .interval(2)), .init(isOn: true, isEnabled: true))
        XCTAssertEqual(settings.state(of: .interval(5)), .init(isOn: false, isEnabled: true))
        XCTAssertEqual(settings.state(of: .cpuStyle(.graph)), .init(isOn: true, isEnabled: true))
        XCTAssertEqual(settings.state(of: .cpuPercent), .init(isOn: false, isEnabled: true))
        XCTAssertEqual(settings.state(of: .showBattery), .init(isOn: true, isEnabled: true))
        XCTAssertNil(settings.state(of: .quit))
        XCTAssertNil(settings.state(of: .launchAtLogin))
    }

    func testStyleTexteLePourcentageVaDeSoi() {
        var settings = Settings.default
        settings.apply(.cpuStyle(.text))
        XCTAssertEqual(settings.state(of: .cpuPercent), .init(isOn: true, isEnabled: false))
        XCTAssertFalse(settings.apply(.cpuPercent))
        XCTAssertFalse(settings.cpuShowsPercent)
    }

    func testLeDernierElementVisibleNePeutPasEtreMasque() {
        var settings = Settings.default
        XCTAssertTrue(settings.apply(.showCPU))
        XCTAssertFalse(settings.showCPU)
        XCTAssertEqual(settings.state(of: .showBattery), .init(isOn: true, isEnabled: false))
        XCTAssertFalse(settings.apply(.showBattery))
        XCTAssertTrue(settings.showBattery)
        XCTAssertTrue(settings.apply(.showCPU))
        XCTAssertTrue(settings.showCPU)
    }

    /// Dans chaque état, quel que soit l'ordre des clics, il reste quelque chose à l'écran.
    func testLeDernierComposantDUnEtatNePeutPasEtreMasque() {
        for phase in BatteryState.Phase.allCases {
            let removals: [MenuCommand] = [.batteryText(phase, .nothing), .batteryCell(phase), .batterySymbol(phase, .nothing)]
            for last in removals {
                var settings = Settings.default
                settings.battery[phase].symbol = .bolt
                for command in removals where command != last {
                    XCTAssertTrue(settings.apply(command), command.identifier)
                }
                XCTAssertEqual(settings.state(of: last)?.isEnabled, false, last.identifier)
                XCTAssertFalse(settings.apply(last), last.identifier)
                XCTAssertFalse(settings.battery[phase].isEmpty)
                // Les autres états n'ont pas bougé.
                for other in BatteryState.Phase.allCases where other != phase {
                    XCTAssertEqual(settings.battery[other], .standard(for: other))
                }
            }
        }
    }

    func testReglagesDApparence() {
        var settings = Settings.default
        XCTAssertEqual(settings.state(of: .batteryText(.charging, .timeAndPercent)), .init(isOn: true, isEnabled: true))
        XCTAssertEqual(settings.state(of: .batteryLevelColor(.charging, .green)), .init(isOn: true, isEnabled: true))
        XCTAssertEqual(settings.state(of: .batteryLevelColor(.discharging, .automatic)), .init(isOn: true, isEnabled: true))
        XCTAssertEqual(settings.state(of: .resetBatteryAppearance), .init(isOn: false, isEnabled: false))
        XCTAssertTrue(settings.apply(.batteryLevelColor(.discharging, .blue)))
        XCTAssertTrue(settings.apply(.batteryText(.discharging, .time)))
        XCTAssertTrue(settings.apply(.batterySymbol(.discharging, .plug)))
        XCTAssertEqual(settings.battery[.discharging],
                       BatteryAppearance(text: .time, showsCell: true, symbol: .plug, levelColor: .blue))
        // Sans pile, plus de niveau à colorer : les couleurs sont grisées, le choix est gardé.
        XCTAssertTrue(settings.apply(.batteryCell(.discharging)))
        XCTAssertEqual(settings.state(of: .batteryLevelColor(.discharging, .blue)), .init(isOn: true, isEnabled: false))
        XCTAssertFalse(settings.apply(.batteryLevelColor(.discharging, .red)))
        // Un texte sans sens dans cet état est refusé, même demandé directement.
        XCTAssertFalse(settings.apply(.batteryText(.charged, .time)))
        XCTAssertFalse(settings.apply(.batteryText(.pluggedNotCharging, .timeAndPercent)))
        XCTAssertTrue(settings.apply(.resetBatteryAppearance))
        XCTAssertEqual(settings, .default)
        XCTAssertFalse(settings.apply(.resetBatteryAppearance))
    }

    func testSansBatterie() {
        var settings = Settings.default
        XCTAssertEqual(settings.state(of: .showBattery, batteryPresent: false), .init(isOn: false, isEnabled: false))
        XCTAssertEqual(settings.state(of: .showCPU, batteryPresent: false), .init(isOn: true, isEnabled: false))
        XCTAssertFalse(settings.apply(.showBattery, batteryPresent: false))
        XCTAssertFalse(settings.apply(.showCPU, batteryPresent: false))
        XCTAssertEqual(settings, .default)
    }

    func testAppliquerUneCommande() {
        var settings = Settings.default
        XCTAssertTrue(settings.apply(.interval(10)))
        XCTAssertEqual(settings.interval, 10)
        XCTAssertFalse(settings.apply(.interval(10)))
        XCTAssertTrue(settings.apply(.cpuStyle(.bar)))
        XCTAssertTrue(settings.apply(.cpuPercent))
        XCTAssertTrue(settings.cpuShowsPercent)
        XCTAssertFalse(settings.apply(.quit))
        XCTAssertFalse(settings.apply(.launchAtLogin))
    }
}

final class ActivityGateTests: XCTestCase {
    func testActifParDefaut() {
        XCTAssertTrue(ActivityGate().isActive)
    }

    func testChaqueRaisonSuffitASuspendre() {
        for reason in [\ActivityGate.screensAsleep, \.sessionInactive, \.screenLocked] {
            var gate = ActivityGate()
            gate[keyPath: reason] = true
            XCTAssertFalse(gate.isActive)
            gate[keyPath: reason] = false
            XCTAssertTrue(gate.isActive)
        }
    }

    func testToutesLesRaisonsDoiventCesser() {
        var gate = ActivityGate()
        gate.screensAsleep = true
        gate.screenLocked = true
        gate.screensAsleep = false
        // L'écran se rallume sur la fenêtre de déverrouillage : toujours rien à montrer.
        XCTAssertFalse(gate.isActive)
        gate.screenLocked = false
        XCTAssertTrue(gate.isActive)
    }

    func testUnClicEffaceLesRaisonsRestees() {
        var gate = ActivityGate()
        gate.screensAsleep = true
        gate.sessionInactive = true
        gate.screenLocked = true
        gate.userIsPresent()
        XCTAssertTrue(gate.isActive)
    }
}

final class ItemVisibilityTests: XCTestCase {
    func testUneFenetreJamaisVueNeSuspendPas() {
        var item = ItemVisibility()
        item.observe(windowVisible: false, singleScreen: true)
        XCTAssertFalse(item.isHidden)
    }

    func testCacheePuisVisible() {
        var item = ItemVisibility()
        item.observe(windowVisible: true, singleScreen: true)
        XCTAssertFalse(item.isHidden)
        item.observe(windowVisible: false, singleScreen: true)
        XCTAssertTrue(item.isHidden)
        item.observe(windowVisible: true, singleScreen: true)
        XCTAssertFalse(item.isHidden)
    }

    func testPlusieursEcransNeSuspendentPas() {
        var item = ItemVisibility()
        item.observe(windowVisible: true, singleScreen: false)
        item.observe(windowVisible: false, singleScreen: false)
        XCTAssertFalse(item.isHidden)
        // Le second écran est débranché : la règle redevient celle d'un seul écran.
        item.observe(windowVisible: false, singleScreen: true)
        XCTAssertTrue(item.isHidden)
    }

    func testUnClicMontreQueLElementEstVisible() {
        var item = ItemVisibility()
        item.observe(windowVisible: true, singleScreen: true)
        item.observe(windowVisible: false, singleScreen: true)
        item.wasClicked()
        XCTAssertFalse(item.isHidden)
    }
}
