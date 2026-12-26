import PoulsCore
@testable import PoulsUI
import XCTest

@MainActor
final class LifecycleTests: XCTestCase {
    func testArrondiAuNombreEntierDePeriodes() {
        XCTAssertEqual(LifecycleRun.roundUp(2_000, toMultipleOf: 13), 2_002)
        XCTAssertEqual(LifecycleRun.roundUp(200, toMultipleOf: 13), 208)
        XCTAssertEqual(LifecycleRun.roundUp(26, toMultipleOf: 13), 26)
        XCTAssertEqual(LifecycleRun.roundUp(11, toMultipleOf: 2), 12)
        XCTAssertEqual(LifecycleRun.roundUp(7, toMultipleOf: 1), 7)
    }

    func testUneLectureRateeNEstPasUneCroissanceNulle() {
        let good = MemoryReading(footprint: 1_000, heapBytes: 500, heapBlocks: 20, ports: 200)
        let failed = MemoryReading(footprint: 1_000, heapBytes: 500, heapBlocks: 20, ports: 0)
        XCTAssertEqual(good.growth(since: good), "ports=0 tas_blocs=0 tas_octets=0 empreinte_octets=0")
        XCTAssertTrue(failed.growth(since: failed).hasPrefix("ports=indisponible "))
        XCTAssertTrue(good.growth(since: failed).hasPrefix("ports=indisponible "))
    }

    /// Les deux relevés de mémoire ne sont comparables que si une période complète de
    /// réglages ramène l'affichage exactement à son point de départ.
    func testUnePeriodeDeReglagesRevientAuDepart() {
        var settings = Settings.default
        for command in LifecycleRun.commands {
            _ = settings.apply(command, batteryPresent: true)
        }
        XCTAssertEqual(settings, .default)
    }
}
