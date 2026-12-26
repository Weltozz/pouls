import XCTest
@testable import PoulsCore

final class LaunchOptionsTests: XCTestCase {
    private func mode(_ arguments: String...) -> LaunchOptions.Mode {
        LaunchOptions(arguments: ["Pouls"] + arguments).mode
    }

    func testModeNormalEtArgumentsInconnus() {
        XCTAssertEqual(mode(), .normal)
        XCTAssertEqual(mode("-NSDocumentRevisionsDebugMode", "YES"), .normal)
        XCTAssertEqual(mode("--jalons"), .normal)
        XCTAssertEqual(LaunchOptions(arguments: []).mode, .normal)
    }

    func testEssaiAccelere() {
        XCTAssertEqual(mode("--essai"), .soak(iterations: 500_000, checkpoints: false))
        XCTAssertEqual(mode("--essai", "20000", "--jalons"), .soak(iterations: 20_000, checkpoints: true))
        XCTAssertEqual(mode("--essai", "--jalons"), .soak(iterations: 500_000, checkpoints: true))
        // Nombres hors limites ramenés aux bornes, texte ignoré.
        XCTAssertEqual(mode("--essai", "-5"), .soak(iterations: 1_000, checkpoints: false))
        XCTAssertEqual(mode("--essai", "999999999999"), .soak(iterations: 50_000_000, checkpoints: false))
        XCTAssertEqual(mode("--essai", "beaucoup"), .soak(iterations: 500_000, checkpoints: false))
    }

    func testCyclesDeVie() {
        XCTAssertEqual(mode("--cycles"), .lifecycle(cycles: 2_000))
        XCTAssertEqual(mode("--cycles", "300"), .lifecycle(cycles: 300))
        XCTAssertEqual(mode("--cycles", "0"), .lifecycle(cycles: 100))
    }

    func testAideEtDiagnostic() {
        XCTAssertEqual(mode("--diagnostic"), .diagnostic)
        XCTAssertEqual(mode("--essai", "--aide"), .help)
        for option in ["--essai", "--cycles", "--jalons", "--diagnostic", "--aide"] {
            XCTAssertTrue(LaunchOptions.usage.contains(option), option)
        }
    }
}
