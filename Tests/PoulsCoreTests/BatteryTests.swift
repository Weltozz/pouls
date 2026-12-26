import IOKit.ps
import IOKit.pwr_mgt
import XCTest
@testable import PoulsCore

final class BatteryKeysTests: XCTestCase {
    /// Les noms écrits en clair dans `BatteryKeys` sont ceux des en-têtes publics d'IOKit.
    func testLesClesSontCellesDIOKit() {
        XCTAssertEqual(BatteryKeys.type, kIOPSTypeKey)
        XCTAssertEqual(BatteryKeys.internalBatteryType, kIOPSInternalBatteryType)
        XCTAssertEqual(BatteryKeys.isPresent, kIOPSIsPresentKey)
        XCTAssertEqual(BatteryKeys.currentCapacity, kIOPSCurrentCapacityKey)
        XCTAssertEqual(BatteryKeys.maxCapacity, kIOPSMaxCapacityKey)
        XCTAssertEqual(BatteryKeys.isCharging, kIOPSIsChargingKey)
        XCTAssertEqual(BatteryKeys.isCharged, kIOPSIsChargedKey)
        XCTAssertEqual(BatteryKeys.powerSourceState, kIOPSPowerSourceStateKey)
        XCTAssertEqual(BatteryKeys.acPowerValue, kIOPSACPowerValue)
        XCTAssertEqual(BatteryKeys.timeToEmpty, kIOPSTimeToEmptyKey)
        XCTAssertEqual(BatteryKeys.timeToFullCharge, kIOPSTimeToFullChargeKey)
        XCTAssertEqual(BatteryKeys.adapterWatts, kIOPSPowerAdapterWattsKey)
        XCTAssertEqual(BatteryKeys.registryCycleCount, kIOPMPSCycleCountKey)
        XCTAssertEqual(BatteryKeys.registryDesignCapacity, kIOPMPSDesignCapacityKey)
        XCTAssertEqual(BatteryKeys.registryMaxCapacity, kIOPMPSMaxCapacityKey)
    }
}

final class BatteryStateTests: XCTestCase {
    private func description(_ overrides: [String: Any] = [:]) -> [String: Any] {
        var base: [String: Any] = [
            "Type": "InternalBattery",
            "Is Present": true,
            "Current Capacity": 58,
            "Max Capacity": 100,
            "Is Charging": false,
            "Power Source State": "Battery Power",
            "Time to Empty": 205,
            "Time to Full Charge": 0,
        ]
        for (key, value) in overrides {
            base[key] = value
        }
        return base
    }

    func testSurBatterie() throws {
        let state = try XCTUnwrap(BatteryState(powerSourceDescription: description()))
        XCTAssertEqual(state.percent, 58)
        XCTAssertFalse(state.isOnACPower)
        XCTAssertFalse(state.isCharging)
        XCTAssertEqual(state.phase, .discharging)
        XCTAssertEqual(state.minutesToEmpty, 205)
        XCTAssertNil(state.minutesToFull)
        XCTAssertEqual(state.minutesRemaining, 205)
    }

    func testEnCharge() throws {
        let state = try XCTUnwrap(BatteryState(powerSourceDescription: description([
            "Power Source State": "AC Power", "Is Charging": true, "Time to Empty": 0, "Time to Full Charge": 75,
        ])))
        XCTAssertTrue(state.isOnACPower)
        XCTAssertEqual(state.phase, .charging)
        XCTAssertEqual(state.minutesRemaining, 75)
    }

    func testChargeeOuEnPause() throws {
        let charged = try XCTUnwrap(BatteryState(powerSourceDescription: description([
            "Power Source State": "AC Power", "Is Charged": true, "Current Capacity": 100,
        ])))
        XCTAssertEqual(charged.phase, .charged)
        XCTAssertNil(charged.minutesRemaining)
        // 100 % sur secteur sans le drapeau « chargée » : même affichage.
        XCTAssertEqual(BatteryState(percent: 100, isOnACPower: true, isCharging: false, isCharged: false,
                                    minutesToEmpty: nil, minutesToFull: nil).phase, .charged)
        let paused = try XCTUnwrap(BatteryState(powerSourceDescription: description([
            "Power Source State": "AC Power", "Current Capacity": 80,
        ])))
        XCTAssertEqual(paused.phase, .pluggedNotCharging)
        XCTAssertNil(paused.minutesRemaining)
    }

    func testDureeInconnue() throws {
        // -1 : calcul en cours. 0 : sans objet, loin de la fin. Une durée absurde est écartée.
        for value in [-1, 0, 100 * 60, 99_999] {
            let state = try XCTUnwrap(BatteryState(powerSourceDescription: description(["Time to Empty": value])))
            XCTAssertNil(state.minutesToEmpty, "\(value)")
        }
        let missing = try XCTUnwrap(BatteryState(powerSourceDescription: description(["Time to Empty": "bientôt"])))
        XCTAssertNil(missing.minutesToEmpty)
    }

    /// En fin de charge ou de décharge, « 0 minute » est une vraie durée, pas un calcul en cours.
    func testDureeNulle() throws {
        func state(_ percent: Int, ac: Bool) throws -> BatteryState {
            try XCTUnwrap(BatteryState(powerSourceDescription: description([
                "Current Capacity": percent, "Max Capacity": 100, "Is Charging": ac,
                "Power Source State": ac ? "AC Power" : "Battery Power", "Time to Empty": 0, "Time to Full Charge": 0,
            ])))
        }
        XCTAssertEqual(try state(100, ac: true).minutesRemaining, 0)
        XCTAssertEqual(try state(95, ac: true).minutesRemaining, 0)
        XCTAssertNil(try state(94, ac: true).minutesRemaining)
        XCTAssertEqual(try state(1, ac: false).minutesRemaining, 0)
        XCTAssertNil(try state(6, ac: false).minutesRemaining)
    }

    func testNiveauRapporteALaCapacite() throws {
        let state = try XCTUnwrap(BatteryState(powerSourceDescription: description([
            "Current Capacity": 3_000, "Max Capacity": 6_010,
        ])))
        XCTAssertEqual(state.percent, 50)
        XCTAssertEqual(BatteryState(percent: 140, isOnACPower: false, isCharging: false, isCharged: false,
                                    minutesToEmpty: nil, minutesToFull: nil).percent, 100)
        XCTAssertEqual(BatteryState(percent: -3, isOnACPower: false, isCharging: false, isCharged: false,
                                    minutesToEmpty: nil, minutesToFull: nil).percent, 0)
    }

    /// Une valeur aberrante du pilote ne doit pas arrêter l'application.
    func testValeursGigantesques() throws {
        let state = try XCTUnwrap(BatteryState(powerSourceDescription: description([
            "Current Capacity": Int.max, "Max Capacity": 1,
        ])))
        XCTAssertEqual(state.percent, 100)
        let details = BatteryDetails(cycleCount: .max, designCapacity: 1, maximumCapacity: .max, temperature: nil, adapterWatts: .max)
        XCTAssertNil(details.maximumCapacityPercent)
    }

    func testDescriptionsRefusees() {
        XCTAssertNil(BatteryState(powerSourceDescription: [:]))
        XCTAssertNil(BatteryState(powerSourceDescription: description(["Type": "UPS"])))
        XCTAssertNil(BatteryState(powerSourceDescription: description(["Is Present": false])))
        XCTAssertNil(BatteryState(powerSourceDescription: description(["Max Capacity": 0])))
        XCTAssertNil(BatteryState(powerSourceDescription: description(["Current Capacity": -1])))
        XCTAssertNil(BatteryState(powerSourceDescription: description(["Current Capacity": "58"])))
        var incomplete = description()
        incomplete.removeValue(forKey: "Max Capacity")
        XCTAssertNil(BatteryState(powerSourceDescription: incomplete))
    }
}

final class BatteryDetailsTests: XCTestCase {
    func testRegistreDeMacOS27() {
        // Structure du registre sous macOS 27, avec valeurs fictives.
        let details = BatteryDetails(registry: [
            "CycleCount": 240,
            "MaxCapacity": 100,
            "BatteryData": ["DesignCapacity": 8_000, "NominalChargeCapacity": 6_160, "FullChargeCapacity": 6_000],
        ], pack: nil, adapter: nil)
        XCTAssertEqual(details.cycleCount, 240)
        XCTAssertEqual(details.designCapacity, 8_000)
        XCTAssertEqual(details.maximumCapacity, 6_160)
        XCTAssertEqual(details.maximumCapacityPercent, 77)
        XCTAssertNil(details.adapterWatts)
    }

    func testFormesPlusAnciennes() {
        let appleSilicon = BatteryDetails(registry: [
            "CycleCount": 12, "DesignCapacity": 8_000, "MaxCapacity": 100, "AppleRawMaxCapacity": 7_840,
        ], pack: nil, adapter: ["Watts": 96])
        XCTAssertEqual(appleSilicon.maximumCapacity, 7_840)
        XCTAssertEqual(appleSilicon.maximumCapacityPercent, 98)
        XCTAssertEqual(appleSilicon.adapterWatts, 96)

        // Sur Intel, « MaxCapacity » était en mAh.
        let intel = BatteryDetails(registry: ["CycleCount": 300, "DesignCapacity": 5_200, "MaxCapacity": 4_680], pack: nil, adapter: nil)
        XCTAssertEqual(intel.maximumCapacity, 4_680)
        XCTAssertEqual(intel.maximumCapacityPercent, 90)
    }

    func testTemperatureDuBlocDeCellules() {
        func temperature(_ value: Any?) -> Double? {
            BatteryDetails(registry: [:], pack: value.map { ["Temperature": $0] }, adapter: nil).temperature
        }
        XCTAssertEqual(temperature(3_350), 33.5)
        XCTAssertEqual(temperature(-500), -5)
        XCTAssertNil(temperature(nil))
        XCTAssertNil(temperature("chaud"))
        // Hors de toute plage plausible : une autre unité, donc rien d'affiché.
        XCTAssertNil(temperature(30_650))
        XCTAssertNil(temperature(Int.min))
    }

    func testRepliSurLaChargeComplete() {
        let details = BatteryDetails(registry: [
            "BatteryData": ["DesignCapacity": 8_000, "FullChargeCapacity": 6_000],
        ], pack: nil, adapter: nil)
        XCTAssertEqual(details.maximumCapacity, 6_000)
        XCTAssertEqual(details.maximumCapacityPercent, 75)
        XCTAssertNil(details.cycleCount)
    }

    func testValeursAbsentesOuAbsurdes() {
        let empty = BatteryDetails(registry: [:], pack: nil, adapter: nil)
        XCTAssertEqual(empty, .empty)
        XCTAssertNil(empty.maximumCapacityPercent)

        let odd = BatteryDetails(registry: [
            "CycleCount": -4, "DesignCapacity": 0, "MaxCapacity": 100, "BatteryData": "pas un dictionnaire",
        ], pack: nil, adapter: ["Watts": 0])
        XCTAssertNil(odd.cycleCount)
        XCTAssertNil(odd.designCapacity)
        XCTAssertNil(odd.maximumCapacity)
        XCTAssertNil(odd.adapterWatts)

        // Un rapport invraisemblable n'est pas affiché.
        let absurd = BatteryDetails(cycleCount: 1, designCapacity: 100, maximumCapacity: 9_000, temperature: nil, adapterWatts: nil)
        XCTAssertNil(absurd.maximumCapacityPercent)
    }

    func testClesDemandeesAuRegistre() {
        XCTAssertEqual(Set(BatteryDetails.registryKeys).count, BatteryDetails.registryKeys.count)
        XCTAssertTrue(BatteryDetails.registryKeys.contains("CycleCount"))
        XCTAssertTrue(BatteryDetails.registryKeys.contains("BatteryData"))
    }
}

/// Lectures réelles : elles vérifient qu'IOKit répond sur cette machine.
final class SystemBatterySourceTests: XCTestCase {
    func testLectureDeLEtat() throws {
        guard let state = SystemBatterySource().readState() else {
            throw XCTSkip("pas de batterie interne sur cette machine")
        }
        XCTAssertTrue((0...100).contains(state.percent))
        if let minutes = state.minutesRemaining {
            XCTAssertTrue((0..<6_000).contains(minutes))
        }
    }

    func testLectureDesDetails() throws {
        let source = SystemBatterySource()
        guard source.readState() != nil else {
            throw XCTSkip("pas de batterie interne sur cette machine")
        }
        let details = source.readDetails()
        XCTAssertNotNil(details.cycleCount)
        XCTAssertNotNil(details.designCapacity)
        XCTAssertNotNil(details.maximumCapacity)
    }

    func testLecturesRepeteesSansCroissanceDuTas() {
        let source = SystemBatterySource()
        for _ in 0..<50 {
            _ = source.readState()
            _ = source.readDetails()
        }
        let growth = HeapGrowth {
            for _ in 0..<2_000 {
                autoreleasepool {
                    _ = source.readState()
                    _ = source.readDetails()
                }
            }
        }
        XCTAssertLessThan(growth.median, 200, "Blocs par série : \(growth.samples)")
    }
}
