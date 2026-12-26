import XCTest
@testable import PoulsCore

final class ExponentialSmootherTests: XCTestCase {
    func testPoidsDeduitDeLIntervalle() {
        XCTAssertEqual(ExponentialSmoother.alpha(interval: 2, timeConstant: 2), 1 - exp(-1), accuracy: 1e-12)
        XCTAssertEqual(ExponentialSmoother.alpha(interval: 10, timeConstant: 2), 1 - exp(-5), accuracy: 1e-12)
        // Valeurs dépourvues de sens : pas de lissage.
        XCTAssertEqual(ExponentialSmoother.alpha(interval: 0, timeConstant: 2), 1)
        XCTAssertEqual(ExponentialSmoother.alpha(interval: 2, timeConstant: 0), 1)
    }

    func testLePremierReleveEstPrisTelQuel() {
        var smoother = ExponentialSmoother(alpha: 0.5)
        XCTAssertNil(smoother.value)
        XCTAssertEqual(smoother.add(0.8), 0.8)
        XCTAssertEqual(smoother.add(0.4), 0.6, accuracy: 1e-12)
        XCTAssertEqual(smoother.add(0.4), 0.5, accuracy: 1e-12)
        XCTAssertEqual(smoother.value ?? -1, 0.5, accuracy: 1e-12)
    }

    func testConvergeVersUneValeurStable() {
        var smoother = ExponentialSmoother(interval: 2, timeConstant: 2)
        smoother.add(0)
        for _ in 0..<60 {
            smoother.add(0.37)
        }
        XCTAssertEqual(smoother.value ?? -1, 0.37, accuracy: 1e-9)
    }

    func testReglageSansPerdreLaValeur() {
        var smoother = ExponentialSmoother(interval: 2, timeConstant: 2)
        smoother.add(0.5)
        smoother.retune(interval: 10, timeConstant: 2)
        XCTAssertEqual(smoother.value, 0.5)
        XCTAssertEqual(smoother.alpha, 1 - exp(-5), accuracy: 1e-12)
        smoother.reset()
        XCTAssertNil(smoother.value)
        XCTAssertEqual(smoother.add(0.2), 0.2)
    }

    func testPoidsBorne() {
        XCTAssertEqual(ExponentialSmoother(alpha: 7).alpha, 1)
        XCTAssertEqual(ExponentialSmoother(alpha: -1).alpha, 0.001)
    }
}

final class SteppedIntegerTests: XCTestCase {
    func testArrondiInitial() {
        var stepped = SteppedInteger()
        XCTAssertNil(stepped.shown)
        XCTAssertEqual(stepped.update(12.4), 12)
        XCTAssertEqual(stepped.shown, 12)
    }

    func testUneValeurQuiHesiteNeChangeRien() {
        var stepped = SteppedInteger()
        stepped.update(12.4)
        var changes = 0
        var last = stepped.shown
        for index in 0..<1_000 {
            let value = index.isMultiple(of: 2) ? 12.6 : 12.4
            let shown = stepped.update(value)
            if shown != last {
                changes += 1
                last = shown
            }
        }
        // Un simple arrondi aurait alterné entre 12 et 13 à chaque relevé : 1 000 redessins.
        XCTAssertEqual(changes, 0)
    }

    func testChangeQuandLaValeurSortFranchement() {
        var stepped = SteppedInteger()
        stepped.update(12)
        XCTAssertEqual(stepped.update(12.75), 12)
        XCTAssertEqual(stepped.update(12.76), 13)
        XCTAssertEqual(stepped.update(12.3), 13)
        XCTAssertEqual(stepped.update(12.2), 12)
        XCTAssertEqual(stepped.update(40), 40)
    }

    func testBornesEtValeursNonFinies() {
        var stepped = SteppedInteger()
        XCTAssertEqual(stepped.update(250), 100)
        XCTAssertEqual(stepped.update(-30), 0)
        XCTAssertEqual(stepped.update(.nan), 0)
        XCTAssertEqual(stepped.update(.infinity), 0)
        stepped.reset()
        XCTAssertNil(stepped.shown)
    }

    func testSansMargeCEstUnArrondi() {
        var stepped = SteppedInteger(margin: 0)
        XCTAssertEqual(stepped.update(12.4), 12)
        XCTAssertEqual(stepped.update(12.6), 13)
    }
}

final class QuantizeTests: XCTestCase {
    func testNiveaux() {
        XCTAssertEqual(quantize(0, levels: 14), 0)
        XCTAssertEqual(quantize(0.5, levels: 14), 7)
        XCTAssertEqual(quantize(1, levels: 14), 14)
        XCTAssertEqual(quantize(0.58, levels: 18), 10)
    }

    func testUneFaibleActiviteResteVisible() {
        XCTAssertEqual(quantize(0.001, levels: 14), 1)
        XCTAssertEqual(quantize(0.03, levels: 14), 1)
    }

    func testValeursHorsLimites() {
        XCTAssertEqual(quantize(3, levels: 14), 14)
        XCTAssertEqual(quantize(-0.5, levels: 14), 0)
        XCTAssertEqual(quantize(.nan, levels: 14), 0)
        XCTAssertEqual(quantize(.infinity, levels: 14), 0)
        XCTAssertEqual(quantize(0.5, levels: 0), 0)
    }
}

/// Hystérésis des hauteurs : une charge qui hésite autour d'un seuil ne fait pas osciller l'affichage.
final class SteppedLevelTests: XCTestCase {
    func testUneChargeQuiHesiteGardeSaHauteur() {
        // Seuil entre 1 et 2 points sur 14 : 10,7 %.
        var level = quantize(0.09, levels: 14, keeping: 0)
        XCTAssertEqual(level, 1)
        for value in [0.12, 0.10, 0.12, 0.09, 0.115] {
            level = quantize(value, levels: 14, keeping: level)
            XCTAssertEqual(level, 1, "à \(value)")
        }
        XCTAssertEqual(quantize(0.13, levels: 14, keeping: level), 2)
    }

    func testSansHauteurPrecedenteLaConversionEstSimple() {
        for value in stride(from: 0.0, through: 1.0, by: 0.01) {
            XCTAssertEqual(quantize(value, levels: 14, keeping: 0), quantize(value, levels: 14))
        }
    }

    func testLesExtremesRestentAtteints() {
        XCTAssertEqual(quantize(1, levels: 14, keeping: 13), 14)
        XCTAssertEqual(quantize(0, levels: 14, keeping: 1), 0)
        XCTAssertEqual(quantize(0.001, levels: 14, keeping: 2), 1)
        XCTAssertEqual(quantize(.nan, levels: 14, keeping: 3), 0)
        // Une hauteur précédente impossible est ignorée.
        XCTAssertEqual(quantize(1, levels: 14, keeping: 15), 14)
    }
}

final class HistoryTests: XCTestCase {
    func testColonnesDuGraphique() {
        var history = History(capacity: 5)
        var columns: [UInt8] = []
        history.copyColumns(into: &columns)
        XCTAssertEqual(columns, [0, 0, 0, 0, 0])
        XCTAssertEqual(history.last, 0)
        for level in [2, 10, 5] as [UInt8] {
            history.append(level)
        }
        history.copyColumns(into: &columns)
        // La plus récente à droite ; à gauche, les colonnes sans mesure.
        XCTAssertEqual(columns, [0, 0, 2, 10, 5])
        XCTAssertEqual(history.last, 5)
        for level in [1, 3, 7] as [UInt8] {
            history.append(level)
        }
        history.copyColumns(into: &columns)
        XCTAssertEqual(columns, [10, 5, 1, 3, 7])
    }

    func testLeTamponNeGrandiJamais() {
        var history = History(capacity: 4)
        for index in 1...1_000 {
            history.append(UInt8(index % 100))
        }
        var columns: [UInt8] = []
        history.copyColumns(into: &columns)
        XCTAssertEqual(columns, [97, 98, 99, 0])
        XCTAssertEqual(history.capacity, 4)
    }

    func testLesRelevesManquantsLaissentUnTrou() {
        var history = History(capacity: 4)
        var columns: [UInt8] = []
        history.append(7)
        history.append(8)
        history.skip(1)
        history.append(9)
        history.copyColumns(into: &columns)
        XCTAssertEqual(columns, [7, 8, 0, 9])
        history.skip(-3)
        history.copyColumns(into: &columns)
        XCTAssertEqual(columns, [7, 8, 0, 9])
        history.skip(.max)
        history.copyColumns(into: &columns)
        XCTAssertEqual(columns, [0, 0, 0, 0])
    }

    func testCapaciteMinimale() {
        var history = History(capacity: 0)
        XCTAssertEqual(history.capacity, 1)
        history.append(9)
        XCTAssertEqual(history.last, 9)
    }
}
