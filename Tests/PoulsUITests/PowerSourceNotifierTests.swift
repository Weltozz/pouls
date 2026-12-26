import PoulsCore
@testable import PoulsUI
import XCTest

@MainActor
final class PowerSourceNotifierTests: XCTestCase {
    /// Suspendre puis reprendre se produit plusieurs fois par jour pendant des mois : ni
    /// port Mach ni bloc de mémoire ne doit rester derrière.
    func testActiverEtDesactiverNeLaisseRien() throws {
        let notifier = PowerSourceNotifier()
        // Premier cycle à part : le système crée ses propres structures une fois pour toutes.
        notifier.setEnabled(true)
        notifier.setEnabled(false)

        let ports = try XCTUnwrap(SystemInfo.machPortCount())
        let blocks = SystemInfo.heapInUse().blocks
        for _ in 0..<2_000 {
            autoreleasepool {
                notifier.setEnabled(true)
                XCTAssertTrue(notifier.isEnabled)
                notifier.setEnabled(false)
                XCTAssertFalse(notifier.isEnabled)
            }
        }
        let portGrowth = try XCTUnwrap(SystemInfo.machPortCount()) - ports
        let blockGrowth = Int(SystemInfo.heapInUse().blocks) - Int(blocks)
        print("2 000 cycles : \(portGrowth) ports, \(blockGrowth) blocs")
        XCTAssertLessThan(abs(portGrowth), 20)
        XCTAssertLessThan(blockGrowth, 200)
    }
}
