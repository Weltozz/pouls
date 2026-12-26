import XCTest
@testable import PoulsCore

final class CoreTopologyTests: XCTestCase {
    private let levels = [
        CoreTopology.PerformanceLevel(name: "Performance", logicalCPUs: 8),
        CoreTopology.PerformanceLevel(name: "Efficiency", logicalCPUs: 4),
    ]

    private func types(_ efficiency: Range<Int>, _ performance: Range<Int>) -> [Int: String] {
        var result: [Int: String] = [:]
        for core in efficiency { result[core] = "E" }
        for core in performance { result[core] = "P" }
        return result
    }

    func testDeuxGroupesDeCoeurs() {
        let topology = CoreTopology.resolve(coreCount: 12, clusterTypes: types(0..<4, 4..<12), levels: levels)
        XCTAssertEqual(topology.groups, [
            .init(name: "économes", cores: [0, 1, 2, 3]),
            .init(name: "performants", cores: [4, 5, 6, 7, 8, 9, 10, 11]),
        ])
    }

    func testOrdreSelonLePremierCoeur() {
        let topology = CoreTopology.resolve(coreCount: 12, clusterTypes: types(8..<12, 0..<8), levels: levels)
        XCTAssertEqual(topology.groups.map(\.name), ["performants", "économes"])
    }

    func testDesaccordEntreLesDeuxSources() {
        // L'arbre des périphériques annonce 6 + 6, sysctl 8 + 4 : on ne distingue pas.
        XCTAssertEqual(CoreTopology.resolve(coreCount: 12, clusterTypes: types(0..<6, 6..<12), levels: levels), .unknown)
        // Un cœur manque.
        var partial = types(0..<4, 4..<12)
        partial.removeValue(forKey: 7)
        XCTAssertEqual(CoreTopology.resolve(coreCount: 12, clusterTypes: partial, levels: levels), .unknown)
        // Un seul niveau (Mac Intel) : rien à distinguer.
        let single = [CoreTopology.PerformanceLevel(name: "Performance", logicalCPUs: 12)]
        XCTAssertEqual(CoreTopology.resolve(coreCount: 12, clusterTypes: types(0..<0, 0..<12), levels: single), .unknown)
        XCTAssertEqual(CoreTopology.resolve(coreCount: 12, clusterTypes: [:], levels: levels), .unknown)
        XCTAssertEqual(CoreTopology.resolve(coreCount: 0, clusterTypes: [:], levels: levels), .unknown)
        // Les noms ne correspondent pas aux types.
        let renamed = [
            CoreTopology.PerformanceLevel(name: "Rapide", logicalCPUs: 8),
            CoreTopology.PerformanceLevel(name: "Lent", logicalCPUs: 4),
        ]
        XCTAssertEqual(CoreTopology.resolve(coreCount: 12, clusterTypes: types(0..<4, 4..<12), levels: renamed), .unknown)
    }

    func testTypeInconnuNommeParSonNiveau() {
        var clusterTypes = types(0..<4, 4..<8)
        for core in 8..<10 { clusterTypes[core] = "S" }
        let three = [
            CoreTopology.PerformanceLevel(name: "Super", logicalCPUs: 2),
            CoreTopology.PerformanceLevel(name: "Performance", logicalCPUs: 4),
            CoreTopology.PerformanceLevel(name: "Efficiency", logicalCPUs: 4),
        ]
        let topology = CoreTopology.resolve(coreCount: 10, clusterTypes: clusterTypes, levels: three)
        XCTAssertEqual(topology.groups.map(\.name), ["économes", "performants", "super"])
    }

    /// Sur la machine réelle : soit la topologie est inconnue, soit chaque cœur y figure une fois.
    func testLectureDuSysteme() {
        let count = SystemInfo.logicalCoreCount
        let topology = CoreTopology.readFromSystem(coreCount: count)
        if topology != .unknown {
            XCTAssertEqual(topology.groups.flatMap(\.cores).sorted(), Array(0..<count))
            XCTAssertGreaterThanOrEqual(topology.groups.count, 2)
        }
    }

    func testLecturesSysctl() {
        XCTAssertEqual(sysctlInteger("hw.logicalcpu"), SystemInfo.logicalCoreCount)
        XCTAssertNil(sysctlInteger("hw.cette.cle.n.existe.pas"))
        XCTAssertNil(sysctlString("hw.cette.cle.n.existe.pas"))
        XCTAssertFalse((sysctlString("hw.machine") ?? "").isEmpty)
    }
}

final class SystemInfoTests: XCTestCase {
    func testLecturesDuSysteme() throws {
        let load = try XCTUnwrap(SystemInfo.loadAverages())
        XCTAssertGreaterThanOrEqual(load.one, 0)
        XCTAssertGreaterThan(SystemInfo.uptimeSeconds(), 0)
        XCTAssertGreaterThan(SystemInfo.logicalCoreCount, 0)
        let first = SystemInfo.monotonicSeconds()
        XCTAssertGreaterThanOrEqual(SystemInfo.monotonicSeconds(), first)
    }

    func testMemoireDuProcessus() throws {
        let footprint = try XCTUnwrap(SystemInfo.physicalFootprint())
        XCTAssertGreaterThan(footprint, 1_000_000)
        let heap = SystemInfo.heapInUse()
        XCTAssertGreaterThan(heap.bytes, 0)
        XCTAssertGreaterThan(heap.blocks, 0)
        // Le relevé du tas voit une allocation.
        let block = UnsafeMutableRawPointer.allocate(byteCount: 4 << 20, alignment: 16)
        defer { block.deallocate() }
        XCTAssertGreaterThanOrEqual(SystemInfo.heapInUse().bytes, heap.bytes + (3 << 20))
    }

    func testComptageDesPorts() throws {
        let before = try XCTUnwrap(SystemInfo.machPortCount())
        XCTAssertGreaterThan(before, 0)
        // Le comptage voit un port oublié, et ne laisse lui-même rien derrière lui.
        var port: mach_port_t = 0
        XCTAssertEqual(mach_port_allocate(mach_task_self_, MACH_PORT_RIGHT_RECEIVE, &port), KERN_SUCCESS)
        XCTAssertEqual(SystemInfo.machPortCount(), before + 1)
        mach_port_mod_refs(mach_task_self_, port, MACH_PORT_RIGHT_RECEIVE, -1)
        for _ in 0..<100 { _ = SystemInfo.machPortCount() }
        XCTAssertEqual(SystemInfo.machPortCount(), before)
    }

    func testVerrouillageDeLaSession() {
        XCTAssertTrue(SystemInfo.sessionIsLocked(description: ["CGSSessionScreenIsLocked": true]))
        XCTAssertFalse(SystemInfo.sessionIsLocked(description: ["CGSSessionScreenIsLocked": false]))
        // Dans le doute, l'utilisateur est supposé présent.
        XCTAssertFalse(SystemInfo.sessionIsLocked(description: [:]))
        XCTAssertFalse(SystemInfo.sessionIsLocked(description: nil))
        XCTAssertFalse(SystemInfo.sessionIsLocked(description: ["CGSSessionScreenIsLocked": "oui"]))
    }

    func testLesTestsNeTournentPasDansLeBacASable() {
        XCTAssertFalse(SystemInfo.isSandboxed)
    }
}

final class SyntheticSourceTests: XCTestCase {
    private final class FakeCPU: CPUTickSource {
        var cores = 4
        var fails = false
        func readTotal() -> CPUTicks? { fails ? nil : .zero }
        func readPerCore(into ticks: inout [CPUTicks]) -> Bool {
            guard !fails else { return false }
            ticks = [CPUTicks](repeating: .zero, count: cores)
            return true
        }
    }

    private final class FakeBattery: BatterySource {
        var stateReads = 0
        func readState() -> BatteryState? {
            stateReads += 1
            return nil
        }
        func readDetails() -> BatteryDetails {
            BatteryDetails(cycleCount: 42, designCapacity: nil, maximumCapacity: nil, temperature: nil, adapterWatts: nil)
        }
    }

    func testGenerateurDeterministe() {
        var first = SplitMix64(seed: 0)
        var second = SplitMix64(seed: 0)
        // Valeur de référence de l'algorithme SplitMix64 pour la graine 0.
        XCTAssertEqual(first.next(), 0xE220_A839_7B1D_CDAF)
        _ = second.next()
        for _ in 0..<100 {
            XCTAssertEqual(first.next(), second.next())
        }
    }

    func testChaqueReleveDuProcesseurDiffereEtTraverseLeBouclage() throws {
        let source = SyntheticCPUSource(wrapping: FakeCPU(), realTotalInterval: 0)
        var meter = CPUMeter()
        var previous = try XCTUnwrap(source.readTotal())
        _ = meter.ingest(previous)
        var wrapped = false
        var distinct = Set<Int>()
        for _ in 0..<2_000 {
            let next = try XCTUnwrap(source.readTotal())
            if next.idle < previous.idle {
                wrapped = true
            }
            let usage = try XCTUnwrap(meter.ingest(next))
            XCTAssertEqual(usage.user + usage.system + usage.idle, 1, accuracy: 1e-9)
            distinct.insert(Int((usage.busy * 1_000).rounded()))
            previous = next
        }
        XCTAssertTrue(wrapped, "le bouclage sur 32 bits n'a pas été traversé")
        XCTAssertGreaterThan(distinct.count, 500)
        XCTAssertEqual(source.realTotalReads, 2_001)
    }

    func testReleveParCoeur() {
        let fake = FakeCPU()
        let source = SyntheticCPUSource(wrapping: fake)
        var ticks: [CPUTicks] = []
        var meter = CoreMeter()
        XCTAssertTrue(source.readPerCore(into: &ticks))
        XCTAssertEqual(ticks.count, 4)
        _ = meter.ingest(ticks)
        XCTAssertTrue(source.readPerCore(into: &ticks))
        XCTAssertTrue(meter.ingest(ticks))
        XCTAssertEqual(meter.usages.count, 4)
        XCTAssertEqual(source.realCoreReads, 2)
        fake.fails = true
        XCTAssertFalse(source.readPerCore(into: &ticks))
        XCTAssertEqual(source.realCoreReads, 2)
        // Le total synthétique reste disponible : la vraie lecture n'est que comptée.
        XCTAssertNotNil(source.readTotal())
        XCTAssertEqual(source.realTotalReads, 0)
    }

    func testLeVraiTotalNEstLuQuUneFoisParPeriode() {
        // Le noyau plafonne `host_statistics` : l'essai ne l'appelle pas à chaque passage.
        let source = SyntheticCPUSource(wrapping: FakeCPU(), realTotalInterval: 3_600)
        var previous = source.readTotal()
        for _ in 0..<1_000 {
            let next = source.readTotal()
            XCTAssertNotEqual(next, previous)
            previous = next
        }
        XCTAssertEqual(source.realTotalReads, 1)
        XCTAssertEqual(SyntheticCPUSource(wrapping: FakeCPU()).realTotalInterval, 1)
    }

    func testBatterieSynthetique() {
        let fake = FakeBattery()
        let source = SyntheticBatterySource(wrapping: fake, realReadPeriod: 8)
        var phases = Set<String>()
        for _ in 0..<800 {
            guard let state = source.readState() else {
                XCTFail("état manquant")
                return
            }
            XCTAssertTrue((0...100).contains(state.percent))
            phases.insert("\(state.phase)")
        }
        XCTAssertEqual(fake.stateReads, 100)
        XCTAssertEqual(source.realStateReads, 100)
        XCTAssertGreaterThanOrEqual(phases.count, 3)
        XCTAssertEqual(source.readDetails().cycleCount, 42)
    }
}
