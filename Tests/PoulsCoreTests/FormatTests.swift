import XCTest
@testable import PoulsCore

final class FormatTests: XCTestCase {
    private let fine = "\u{202F}"
    private let space = "\u{00A0}"

    func testPourcentageDeLaBarre() {
        XCTAssertEqual(Format.barPercent(0), "0\(fine)%")
        XCTAssertEqual(Format.barPercent(12), "12\(fine)%")
        XCTAssertEqual(Format.barPercent(100), "100\(fine)%")
        XCTAssertEqual(Format.barPercent(nil), "\u{2013}\(fine)%")
        // Hors limites : jamais d'accès hors de la table.
        XCTAssertEqual(Format.barPercent(-5), "0\(fine)%")
        XCTAssertEqual(Format.barPercent(250), "100\(fine)%")
    }

    func testPourcentageDesMenus() {
        XCTAssertEqual(Format.percent(12), "12\(space)%")
        XCTAssertEqual(Format.percent(fraction: 0.082), "8,2\(space)%")
        XCTAssertEqual(Format.percent(fraction: 1), "100,0\(space)%")
        XCTAssertEqual(Format.percent(fraction: 0.5, decimals: 0), "50\(space)%")
    }

    func testNombreDecimal() {
        XCTAssertEqual(Format.decimal(2.944, decimals: 2), "2,94")
        XCTAssertEqual(Format.decimal(2.946, decimals: 2), "2,95")
        XCTAssertEqual(Format.decimal(0.05, decimals: 2), "0,05")
        XCTAssertEqual(Format.decimal(12, decimals: 1), "12,0")
        XCTAssertEqual(Format.decimal(3.6, decimals: 0), "4")
        XCTAssertEqual(Format.decimal(-1.5, decimals: 1), "-1,5")
        // Pas de « -0,00 ».
        XCTAssertEqual(Format.decimal(-0.001, decimals: 2), "0,00")
        XCTAssertEqual(Format.decimal(.nan, decimals: 2), "\u{2013}")
        XCTAssertEqual(Format.decimal(.infinity, decimals: 2), "\u{2013}")
        XCTAssertEqual(Format.decimal(1e20, decimals: 2), "\u{2013}")
        XCTAssertEqual(Format.decimal(1.5, decimals: -3), "2")
    }

    func testNombresGigantesques() {
        // Aucune de ces valeurs ne doit arrêter l'application.
        XCTAssertEqual(Format.decimal(1e14, decimals: 6), Format.missing)
        XCTAssertEqual(Format.decimal(.greatestFiniteMagnitude, decimals: 0), Format.missing)
        XCTAssertEqual(Format.decimal(-1e300, decimals: 2), Format.missing)
        XCTAssertTrue(Format.integer(.min).hasPrefix("-9"))
    }

    func testEntierAvecSeparateur() {
        XCTAssertEqual(Format.integer(0), "0")
        XCTAssertEqual(Format.integer(240), "240")
        XCTAssertEqual(Format.integer(1_234), "1\(fine)234")
        XCTAssertEqual(Format.integer(1_234_567), "1\(fine)234\(fine)567")
        XCTAssertEqual(Format.integer(-12_345), "-12\(fine)345")
    }

    func testDuree() {
        XCTAssertEqual(Format.duration(seconds: 12 * 86_400 + 4 * 3_600 + 12 * 60 + 59), "12\(space)j 4\(space)h 12\(space)min")
        XCTAssertEqual(Format.duration(seconds: 4 * 3_600 + 12 * 60), "4\(space)h 12\(space)min")
        XCTAssertEqual(Format.duration(seconds: 12 * 60), "12\(space)min")
        XCTAssertEqual(Format.duration(seconds: 86_400), "1\(space)j 0\(space)h 0\(space)min")
        XCTAssertEqual(Format.duration(seconds: 59), "moins d\u{2019}une minute")
        XCTAssertEqual(Format.duration(seconds: -5), "moins d\u{2019}une minute")
    }

    func testTempsRestant() {
        XCTAssertEqual(Format.clock(minutes: 165), "2:45")
        XCTAssertEqual(Format.clock(minutes: 5), "0:05")
        XCTAssertEqual(Format.clock(minutes: 600), "10:00")
        XCTAssertEqual(Format.clock(minutes: -3), "0:00")
        XCTAssertEqual(Format.clock(minutes: nil), "-:--")
    }

    func testPourcentageSansEspace() {
        XCTAssertEqual(Format.tightPercent(76), "76%")
        XCTAssertEqual(Format.tightPercent(0), "0%")
        XCTAssertEqual(Format.tightPercent(250), "100%")
        XCTAssertEqual(Format.tightPercent(-1), "0%")
        XCTAssertEqual(Format.hoursMinutes(minutes: 165), "2\(space)h 45\(space)min")
        XCTAssertEqual(Format.hoursMinutes(minutes: 125), "2\(space)h 05\(space)min")
        XCTAssertEqual(Format.hoursMinutes(minutes: 45), "45\(space)min")
        XCTAssertEqual(Format.hoursMinutes(minutes: 0), "0\(space)min")
    }

    func testTailleEtCharge() {
        XCTAssertEqual(Format.megabytes(bytes: 14_889_779), "14,2\(space)Mo")
        XCTAssertEqual(Format.megabytes(bytes: 0), "0,0\(space)Mo")
        XCTAssertEqual(Format.loadAverages(1.25, 1.50, 1.75), "1,25  1,50  1,75")
    }
}
