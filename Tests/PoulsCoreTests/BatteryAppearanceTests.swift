import XCTest
@testable import PoulsCore

final class BatteryAppearanceTests: XCTestCase {
    private typealias Phase = BatteryState.Phase

    func testTextesProposesParEtat() {
        XCTAssertEqual(BatteryText.choices(for: .charging), [.timeAndPercent, .percent, .time, .nothing])
        XCTAssertEqual(BatteryText.choices(for: .discharging), [.timeAndPercent, .percent, .time, .nothing])
        // Ni en pause ni rechargée il n'y a de durée à montrer.
        XCTAssertEqual(BatteryText.choices(for: .pluggedNotCharging), [.pauseAndPercent, .percent, .nothing])
        XCTAssertEqual(BatteryText.choices(for: .charged), [.percent, .nothing])
        for phase in Phase.allCases {
            XCTAssertTrue(BatteryText.choices(for: phase).contains(BatteryAppearance.standard(for: phase).text))
        }
    }

    func testAucuneApparenceVideNiSansSens() {
        for phase in Phase.allCases {
            for text in BatteryText.allCases {
                for cell in [true, false] {
                    for symbol in BatterySymbol.allCases {
                        var appearances = BatteryAppearances()
                        appearances[phase] = BatteryAppearance(text: text, showsCell: cell, symbol: symbol, levelColor: .blue)
                        let kept = appearances[phase]
                        XCTAssertFalse(kept.isEmpty)
                        XCTAssertTrue(BatteryText.choices(for: phase).contains(kept.text))
                        XCTAssertEqual(kept.symbol, symbol)
                        if cell || symbol != .nothing || text != .nothing {
                            XCTAssertEqual(kept.showsCell, cell, "rien d'autre à corriger")
                        } else {
                            XCTAssertTrue(kept.showsCell, "la pile revient quand il ne reste rien")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Enregistrement

    /// Toutes les apparences possibles, écrites puis relues.
    func testAllerRetour() {
        for phase in Phase.allCases {
            for text in BatteryText.choices(for: phase) {
                for color in BatteryLevelColor.allCases {
                    for symbol in BatterySymbol.allCases {
                        var settings = Settings.default
                        settings.battery[phase] = BatteryAppearance(text: text, showsCell: symbol == .nothing, symbol: symbol, levelColor: color)
                        let store = MemorySettingsStore()
                        settings.save(to: store)
                        XCTAssertEqual(Settings(store: store), settings)
                    }
                }
            }
        }
    }

    func testClesEtValeursEnregistrees() {
        let store = MemorySettingsStore()
        Settings.default.save(to: store)
        XCTAssertEqual(store.values["batterieEnChargeTexte"] as? String, "duree-pourcentage")
        XCTAssertEqual(store.values["batterieEnChargePile"] as? Bool, true)
        XCTAssertEqual(store.values["batterieEnChargeSymbole"] as? String, "eclair")
        XCTAssertEqual(store.values["batterieEnChargeCouleur"] as? String, "vert")
        XCTAssertEqual(store.values["batterieSurBatterieSymbole"] as? String, "aucun")
        XCTAssertEqual(store.values["batterieEnPauseTexte"] as? String, "pause-pourcentage")
        XCTAssertEqual(store.values["batterieRechargeeTexte"] as? String, "pourcentage")
        XCTAssertEqual(store.values.keys.filter { $0.hasPrefix("batterie") }.count, 16)
    }

    func testValeursInvalidesRemplacees() {
        let bad: [Any] = [12, "camembert", "", ["tableau"], Date(), true, 12.5, "DUREE", "Vert"]
        for phase in Phase.allCases {
            for field in ["Texte", "Symbole", "Couleur"] {
                for value in bad {
                    let store = MemorySettingsStore(values: ["batterie\(phase.key)\(field)": value])
                    XCTAssertEqual(Settings(store: store), .default, "\(phase.key)\(field) = \(value)")
                }
            }
            for value in ["oui", 12.5, 7, ["tableau"], Date()] as [Any] {
                let store = MemorySettingsStore(values: ["batterie\(phase.key)Pile": value])
                XCTAssertEqual(Settings(store: store), .default, "\(phase.key)Pile = \(value)")
            }
        }
        // Un texte connu, mais sans sens dans cet état.
        XCTAssertEqual(Settings(store: MemorySettingsStore(values: ["batterieRechargeeTexte": "duree"])), .default)
        XCTAssertEqual(Settings(store: MemorySettingsStore(values: ["batterieEnPauseTexte": "duree-pourcentage"])), .default)
        XCTAssertEqual(Settings(store: MemorySettingsStore(values: ["batterieSurBatterieTexte": "pause-pourcentage"])), .default)
    }

    /// Une valeur invalide ne fait pas perdre les autres.
    func testChaqueValeurEstJugeeSeule() {
        let store = MemorySettingsStore(values: [
            "batterieEnChargeTexte": "duree", "batterieEnChargeCouleur": "mauve", "batterieEnChargePile": false,
        ])
        XCTAssertEqual(Settings(store: store).battery[.charging],
                       BatteryAppearance(text: .time, showsCell: false, symbol: .bolt, levelColor: .green))
    }

    func testPreferencesQuiCacheraientTout() {
        for phase in Phase.allCases {
            let store = MemorySettingsStore(values: [
                "batterie\(phase.key)Texte": "aucun", "batterie\(phase.key)Pile": false, "batterie\(phase.key)Symbole": "aucun",
            ])
            let appearance = Settings(store: store).battery[phase]
            XCTAssertFalse(appearance.isEmpty)
            XCTAssertTrue(appearance.showsCell)
        }
    }

    // MARK: - Reprise des anciens réglages

    private func migrated(icon: Bool, percent: Bool, time: Bool) -> BatteryAppearances {
        Settings(store: MemorySettingsStore(values: [
            "batterieIcone": icon, "batteriePourcentage": percent, "batterieTemps": time,
        ])).battery
    }

    func testAnciensReglagesDOrigine() {
        XCTAssertEqual(migrated(icon: true, percent: true, time: true), .standard)
    }

    func testAnciensTextes() {
        let percent = migrated(icon: true, percent: true, time: false)
        XCTAssertEqual(Phase.allCases.map { percent[$0].text }, [.percent, .percent, .percent, .percent])
        let time = migrated(icon: true, percent: false, time: true)
        XCTAssertEqual(Phase.allCases.map { time[$0].text }, [.time, .time, .nothing, .nothing])
        let icon = migrated(icon: true, percent: false, time: false)
        XCTAssertEqual(Phase.allCases.map { icon[$0].text }, [.nothing, .nothing, .nothing, .nothing])
        // L'icône était affichée : pile, symbole et couleur sont ceux d'origine.
        for appearances in [percent, time, icon] {
            for phase in Phase.allCases {
                XCTAssertTrue(appearances[phase].showsCell)
                XCTAssertEqual(appearances[phase].symbol, BatteryAppearance.standard(for: phase).symbol)
                XCTAssertEqual(appearances[phase].levelColor, BatteryAppearance.standard(for: phase).levelColor)
            }
        }
    }

    func testAncienneIconeMasquee() {
        let both = migrated(icon: false, percent: true, time: true)
        for phase in Phase.allCases {
            XCTAssertEqual(both[phase].text, BatteryAppearance.standard(for: phase).text)
            XCTAssertFalse(both[phase].showsCell)
            XCTAssertEqual(both[phase].symbol, .nothing)
        }
        // Temps seul : l'ancienne version montrait la pile quand il n'y avait aucune durée.
        let time = migrated(icon: false, percent: false, time: true)
        XCTAssertEqual(Phase.allCases.map { time[$0].showsCell }, [false, false, true, true])
        XCTAssertEqual(time[.charged].symbol, .plug)
        // Tout masqué : l'ancienne version rétablissait l'icône.
        XCTAssertTrue(migrated(icon: false, percent: false, time: false)[.discharging].showsCell)
    }

    func testLaRepriseSeFaitUneSeuleFois() {
        let store = MemorySettingsStore(values: ["intervalle": 5, "batterieIcone": true, "batteriePourcentage": true, "batterieTemps": false])
        let settings = Settings.migrating(store)
        XCTAssertEqual(settings.interval, 5, "les autres réglages sont gardés")
        XCTAssertEqual(settings.battery[.charging].text, .percent)
        XCTAssertNil(store.values["batterieTemps"], "les anciennes clés sont retirées")
        XCTAssertNil(store.values["batterieIcone"])
        XCTAssertNil(store.values["batteriePourcentage"])
        XCTAssertEqual(Settings.migrating(store), settings)
        // Rétablir l'apparence d'origine tient : les anciens réglages ne reviennent pas.
        var reset = settings
        XCTAssertTrue(reset.apply(.resetBatteryAppearance))
        reset.save(to: store)
        XCTAssertEqual(Settings.migrating(store).battery, .standard)
    }

    func testRienNEstEcritSansAnciensReglages() {
        let store = MemorySettingsStore()
        XCTAssertEqual(Settings.migrating(store), .default)
        XCTAssertTrue(store.values.isEmpty)
    }

    func testAnciennesValeursInvalides() {
        let store = MemorySettingsStore(values: ["batterieIcone": ["tableau"], "batteriePourcentage": "non", "batterieTemps": 12.5])
        XCTAssertEqual(Settings.migrating(store), .default)
        XCTAssertNil(store.values["batterieIcone"])
    }

    /// Une valeur actuelle l'emporte sur l'ancienne ; une valeur actuelle invalide, non.
    func testMelangeDAnciennesEtDeNouvellesValeurs() {
        let store = MemorySettingsStore(values: [
            "batterieTemps": false, "batterieEnChargeTexte": "duree", "batterieSurBatterieTexte": "n'importe quoi",
        ])
        let battery = Settings(store: store).battery
        XCTAssertEqual(battery[.charging].text, .time)
        XCTAssertEqual(battery[.discharging].text, .percent)
    }

    func testAvecDeVraiesPreferences() throws {
        let name = "local.pouls.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: "batterieTemps")
        let settings = Settings.migrating(defaults)
        XCTAssertEqual(settings.battery[.discharging].text, .percent)
        XCTAssertNil(defaults.object(forKey: "batterieTemps"))
        XCTAssertEqual(Settings(store: defaults), settings)
    }
}
