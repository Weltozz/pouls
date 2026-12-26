import XCTest
@testable import PoulsCore

final class CPUUsageTests: XCTestCase {
    func testPourcentagesEntreDeuxReleves() throws {
        let old = CPUTicks(user: 100, system: 50, idle: 800, nice: 0)
        let new = CPUTicks(user: 150, system: 70, idle: 910, nice: 20)
        let usage = try XCTUnwrap(CPUUsage.between(old, new))
        // 50 tops utilisateur + 20 « nice », 20 système, 110 inactifs : 200 au total.
        XCTAssertEqual(usage.user, 0.35, accuracy: 1e-12)
        XCTAssertEqual(usage.system, 0.10, accuracy: 1e-12)
        XCTAssertEqual(usage.idle, 0.55, accuracy: 1e-12)
        XCTAssertEqual(usage.busy, 0.45, accuracy: 1e-12)
        XCTAssertEqual(usage.user + usage.system + usage.idle, 1, accuracy: 1e-12)
    }

    func testBouclageDesCompteurs32Bits() throws {
        let old = CPUTicks(user: .max - 10, system: .max - 5, idle: .max - 100, nice: .max)
        let new = CPUTicks(user: 20, system: 14, idle: 99, nice: 9)
        let usage = try XCTUnwrap(CPUUsage.between(old, new))
        // Écarts réels malgré le retour à zéro : 31 + 10, 20, 200.
        XCTAssertEqual(usage.user, 41.0 / 261, accuracy: 1e-12)
        XCTAssertEqual(usage.system, 20.0 / 261, accuracy: 1e-12)
        XCTAssertEqual(usage.idle, 200.0 / 261, accuracy: 1e-12)
    }

    func testAucunTopEcoule() {
        let ticks = CPUTicks(user: 7, system: 8, idle: 9, nice: 1)
        XCTAssertNil(CPUUsage.between(ticks, ticks))
    }

    func testEcartInvraisemblableRejete() {
        // Un compteur qui recule (ou un relevé corrompu) donne un écart modulaire énorme.
        let old = CPUTicks(user: 1_000, system: 0, idle: 0, nice: 0)
        let new = CPUTicks(user: 999, system: 0, idle: 10, nice: 0)
        XCTAssertNil(CPUUsage.between(old, new))
        XCTAssertNil(CPUUsage.between(.zero, CPUTicks(user: 0, system: 0, idle: 0x9000_0000, nice: 0)))
    }

    func testPartOccupeeBornee() {
        XCTAssertEqual(CPUUsage(user: 0.9, system: 0.4, idle: 0).busy, 1)
        XCTAssertEqual(CPUUsage(user: -0.2, system: 0.1, idle: 1).busy, 0)
        XCTAssertEqual(CPUUsage.idle.busy, 0)
    }

    func testToutOccupeEtToutInactif() throws {
        let busy = try XCTUnwrap(CPUUsage.between(.zero, CPUTicks(user: 60, system: 40, idle: 0, nice: 0)))
        XCTAssertEqual(busy.busy, 1, accuracy: 1e-12)
        let idle = try XCTUnwrap(CPUUsage.between(.zero, CPUTicks(user: 0, system: 0, idle: 240, nice: 0)))
        XCTAssertEqual(idle.busy, 0)
        XCTAssertEqual(idle.idle, 1)
    }
}

final class CPUMeterTests: XCTestCase {
    func testLePremierReleveSertDeReference() throws {
        var meter = CPUMeter()
        XCTAssertNil(meter.ingest(CPUTicks(user: 10, system: 10, idle: 80, nice: 0)))
        let usage = try XCTUnwrap(meter.ingest(CPUTicks(user: 20, system: 15, idle: 165, nice: 0)))
        XCTAssertEqual(usage.user, 0.10, accuracy: 1e-12)
        XCTAssertEqual(usage.system, 0.05, accuracy: 1e-12)
        // Le relevé suivant se compare au précédent, pas au premier.
        let next = try XCTUnwrap(meter.ingest(CPUTicks(user: 70, system: 15, idle: 215, nice: 0)))
        XCTAssertEqual(next.user, 0.5, accuracy: 1e-12)
    }

    func testRemiseAZeroApresUneSuspension() {
        var meter = CPUMeter()
        _ = meter.ingest(CPUTicks(user: 10, system: 10, idle: 80, nice: 0))
        meter.reset()
        // Sans cela, le relevé suivant donnerait une moyenne sur toute la durée de la veille.
        XCTAssertNil(meter.ingest(CPUTicks(user: 5_000, system: 10, idle: 90_000, nice: 0)))
        XCTAssertNotNil(meter.ingest(CPUTicks(user: 5_010, system: 10, idle: 90_090, nice: 0)))
    }

    func testReleveIdentiqueNeDonneRien() {
        var meter = CPUMeter()
        let ticks = CPUTicks(user: 1, system: 2, idle: 3, nice: 4)
        _ = meter.ingest(ticks)
        XCTAssertNil(meter.ingest(ticks))
    }
}

final class CoreMeterTests: XCTestCase {
    private func ticks(_ busy: [UInt32], idle: UInt32) -> [CPUTicks] {
        busy.map { CPUTicks(user: $0, system: 0, idle: idle, nice: 0) }
    }

    func testUsageParCoeur() {
        var meter = CoreMeter()
        XCTAssertFalse(meter.ingest(ticks([0, 0, 0], idle: 0)))
        XCTAssertTrue(meter.usages.isEmpty)
        XCTAssertTrue(meter.ingest([
            CPUTicks(user: 25, system: 25, idle: 50, nice: 0),
            CPUTicks(user: 0, system: 0, idle: 100, nice: 0),
            CPUTicks(user: 100, system: 0, idle: 0, nice: 0),
        ]))
        XCTAssertEqual(meter.usages.map(\.busy), [0.5, 0, 1])
    }

    func testUnCoeurSansTopGardeSaValeur() {
        var meter = CoreMeter()
        _ = meter.ingest(ticks([0, 0], idle: 0))
        _ = meter.ingest([
            CPUTicks(user: 30, system: 0, idle: 70, nice: 0),
            CPUTicks(user: 80, system: 0, idle: 20, nice: 0),
        ])
        // Le second cœur n'a pas avancé : sa valeur précédente reste affichée.
        XCTAssertTrue(meter.ingest([
            CPUTicks(user: 40, system: 0, idle: 160, nice: 0),
            CPUTicks(user: 80, system: 0, idle: 20, nice: 0),
        ]))
        XCTAssertEqual(meter.usages[0].busy, 0.1, accuracy: 1e-12)
        XCTAssertEqual(meter.usages[1].busy, 0.8, accuracy: 1e-12)
    }

    func testChangementDuNombreDeCoeurs() {
        var meter = CoreMeter()
        _ = meter.ingest(ticks([0, 0], idle: 0))
        XCTAssertTrue(meter.ingest(ticks([10, 10], idle: 10)))
        XCTAssertFalse(meter.ingest(ticks([20, 20, 20], idle: 20)))
        XCTAssertTrue(meter.usages.isEmpty)
        XCTAssertTrue(meter.ingest(ticks([30, 30, 30], idle: 40)))
        XCTAssertEqual(meter.usages.count, 3)
    }

    func testRemiseAZeroEtTableauVide() {
        var meter = CoreMeter()
        _ = meter.ingest(ticks([0], idle: 0))
        _ = meter.ingest(ticks([5], idle: 5))
        meter.reset()
        XCTAssertTrue(meter.usages.isEmpty)
        XCTAssertFalse(meter.ingest(ticks([9], idle: 9)))
        XCTAssertFalse(meter.ingest([]))
    }
}

/// Lectures réelles du noyau : elles vérifient que les appels Mach fonctionnent sur cette machine.
///
/// Le noyau plafonne `host_statistics` pour l'ensemble des applications tierces : passé
/// quelques appels par seconde, il rend une copie en cache vieille d'une seconde au plus.
/// Ces tests lisent donc le total avec parcimonie et tolèrent un relevé périmé.
final class HostCPUReaderTests: XCTestCase {
    func testLectureDuTotal() throws {
        let reader = HostCPUReader()
        let first = try XCTUnwrap(reader.readTotal())
        var usage: CPUUsage?
        // Une copie en cache peut être rendue pendant une seconde : on patiente.
        for _ in 0..<12 where usage == nil {
            usleep(300_000)
            usage = CPUUsage.between(first, try XCTUnwrap(reader.readTotal()))
        }
        let measured = try XCTUnwrap(usage, "aucun top écoulé en 3,6 s")
        XCTAssertEqual(measured.user + measured.system + measured.idle, 1, accuracy: 1e-9)
        XCTAssertTrue((0...1).contains(measured.busy))
    }

    func testLectureParCoeur() {
        let reader = HostCPUReader()
        var ticks: [CPUTicks] = []
        XCTAssertTrue(reader.readPerCore(into: &ticks))
        XCTAssertEqual(ticks.count, SystemInfo.logicalCoreCount)
        usleep(150_000)
        var later: [CPUTicks] = []
        XCTAssertTrue(reader.readPerCore(into: &later))
        var meter = CoreMeter()
        _ = meter.ingest(ticks)
        XCTAssertTrue(meter.ingest(later))
        XCTAssertEqual(meter.usages.count, SystemInfo.logicalCoreCount)
        for usage in meter.usages {
            XCTAssertEqual(usage.user + usage.system + usage.idle, 1, accuracy: 1e-9)
        }
    }

    /// Les deux interfaces Mach comptent la même chose, dans le même ordre d'états : le
    /// total est la somme des cœurs, à son retard près (une seconde au plus s'il vient du cache).
    func testLeTotalConcordeAvecLesCoeurs() throws {
        let reader = HostCPUReader()
        var cores: [CPUTicks] = []
        XCTAssertTrue(reader.readPerCore(into: &cores))
        let total = try XCTUnwrap(reader.readTotal())
        // Deux secondes de tops pour tous les cœurs : large devant le retard possible.
        let allowance = Int64(200 * cores.count)
        let states: [(String, KeyPath<CPUTicks, UInt32>)] = [
            ("utilisateur", \.user), ("système", \.system), ("inactif", \.idle), ("nice", \.nice),
        ]
        for (name, state) in states {
            let sum = cores.reduce(UInt32(0)) { $0 &+ $1[keyPath: state] }
            let lag = Int64(Int32(bitPattern: sum &- total[keyPath: state]))
            XCTAssertTrue((-50...allowance).contains(lag), "\(name) : somme des cœurs - total = \(lag)")
        }
    }

    func testLecturesRepeteesSansCroissanceDuTas() {
        let reader = HostCPUReader()
        var ticks: [CPUTicks] = []
        for _ in 0..<200 {
            _ = reader.readPerCore(into: &ticks)
        }
        _ = reader.readTotal()
        let growth = HeapGrowth {
            for _ in 0..<20_000 {
                _ = reader.readPerCore(into: &ticks)
            }
            _ = reader.readTotal()
        }
        XCTAssertLessThan(growth.median, 200, "Blocs par série : \(growth.samples)")
    }

    /// `host_processor_info` alloue une zone de mémoire virtuelle par appel : si elle
    /// n'était pas rendue, l'empreinte grimperait de 16 Ko par relevé.
    func testLaZoneDuNoyauEstRendue() throws {
        let reader = HostCPUReader()
        var ticks: [CPUTicks] = []
        for _ in 0..<100 {
            _ = reader.readPerCore(into: &ticks)
        }
        let before = try XCTUnwrap(SystemInfo.physicalFootprint())
        for _ in 0..<5_000 {
            _ = reader.readPerCore(into: &ticks)
        }
        let after = try XCTUnwrap(SystemInfo.physicalFootprint())
        XCTAssertLessThan(Int64(after) - Int64(before), 2 << 20)
    }
}
