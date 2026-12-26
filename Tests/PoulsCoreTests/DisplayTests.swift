import XCTest
@testable import PoulsCore

/// La décision de redessiner : c'est le cœur de la sobriété de l'application.
final class DisplayLatchTests: XCTestCase {
    func testNAcceptQueLesChangements() {
        var latch = DisplayLatch<Int>()
        XCTAssertNil(latch.displayed)
        XCTAssertTrue(latch.offer(3))
        XCTAssertFalse(latch.offer(3))
        XCTAssertFalse(latch.offer(3))
        XCTAssertTrue(latch.offer(4))
        XCTAssertEqual(latch.displayed, 4)
        XCTAssertEqual(latch.accepted, 2)
        XCTAssertEqual(latch.skipped, 2)
    }
}

/// Choix entre la mise à jour directe du calque et le passage complet par AppKit.
final class RedrawPlannerTests: XCTestCase {
    func testSansChangementRienNEstFait() {
        var planner = RedrawPlanner()
        XCTAssertEqual(planner.plan(changed: false, directAllowed: true, now: 0), .none)
        XCTAssertEqual(planner.plan(changed: false, directAllowed: false, now: 1_000), .none)
        XCTAssertFalse(planner.replicasAreStale)
    }

    func testPlusieursEcransToujoursComplet() {
        var planner = RedrawPlanner()
        for tick in 0..<20 {
            XCTAssertEqual(planner.plan(changed: true, directAllowed: false, now: Double(tick)), .complete)
        }
        XCTAssertFalse(planner.replicasAreStale)
    }

    func testUnSeulEcranUnPassageCompletToutesLesDixSecondes() {
        var planner = RedrawPlanner()
        var paths: [RedrawPath] = []
        for tick in 0..<30 {
            paths.append(planner.plan(changed: true, directAllowed: true, now: Double(tick * 2)))
        }
        // Le premier affichage est complet, puis un sur cinq à deux secondes d'intervalle.
        XCTAssertEqual(paths.filter { $0 == .complete }.count, 6)
        XCTAssertEqual(paths.filter { $0 == .direct }.count, 24)
        XCTAssertEqual(Array(paths.prefix(6)), [.complete, .direct, .direct, .direct, .direct, .complete])
    }

    func testLesRepliquesFinissentParEtreAJour() {
        var planner = RedrawPlanner()
        XCTAssertEqual(planner.plan(changed: true, directAllowed: true, now: 0), .complete)
        XCTAssertEqual(planner.plan(changed: true, directAllowed: true, now: 2), .direct)
        XCTAssertTrue(planner.replicasAreStale)
        // Plus rien ne change : un seul passage complet de rattrapage, puis le silence.
        XCTAssertEqual(planner.plan(changed: false, directAllowed: true, now: 4), .none)
        XCTAssertEqual(planner.plan(changed: false, directAllowed: true, now: 10), .complete)
        XCTAssertFalse(planner.replicasAreStale)
        for tick in 6..<500 {
            XCTAssertEqual(planner.plan(changed: false, directAllowed: true, now: Double(tick * 2)), .none)
        }
    }

    func testUnSecondEcranApparait() {
        var planner = RedrawPlanner()
        _ = planner.plan(changed: true, directAllowed: true, now: 0)
        XCTAssertEqual(planner.plan(changed: true, directAllowed: true, now: 1), .direct)
        // Les répliques en retard sont rattrapées dès le relevé suivant, même sans changement.
        XCTAssertEqual(planner.plan(changed: false, directAllowed: false, now: 2), .complete)
    }
}

final class CPUDisplayModelTests: XCTestCase {
    private func usage(_ busy: Double) -> CPUUsage {
        CPUUsage(user: busy * 0.75, system: busy * 0.25, idle: 1 - busy)
    }

    private func model(_ style: CPUStyle, percent: Bool = false, interval: Int = 2) -> CPUDisplayModel {
        CPUDisplayModel(configuration: .init(style: style, showsPercent: percent, interval: interval))
    }

    /// Nombre de redessins que demanderait la vue pour une suite de relevés.
    private func redraws(_ model: inout CPUDisplayModel, _ latch: inout DisplayLatch<CPUDisplayState>,
                         loads: [Double]) -> Int {
        var count = 0
        for load in loads where latch.offer(model.ingest(usage(load))) {
            count += 1
        }
        return count
    }

    func testEtatInitialSansMesure() {
        let text = model(.text).state
        XCTAssertEqual(text, CPUDisplayState(style: .text, showsText: true, percent: nil, barLevel: 0, columns: []))
        let graph = model(.graph).state
        XCTAssertEqual(graph.columns, [UInt8](repeating: 0, count: GlyphMetrics.graphColumns))
        XCTAssertFalse(graph.showsText)
        XCTAssertNil(graph.percent)
    }

    func testChargeStableAucunRedessin() {
        for style in CPUStyle.allCases {
            for percent in [false, true] {
                var model = model(style, percent: percent)
                var latch = DisplayLatch<CPUDisplayState>()
                // Le graphique se remplit colonne par colonne, puis plus rien ne bouge.
                _ = redraws(&model, &latch, loads: [Double](repeating: 0.30, count: 40))
                let later = redraws(&model, &latch, loads: [Double](repeating: 0.30, count: 500))
                XCTAssertEqual(later, 0, "style \(style), pourcentage \(percent)")
            }
        }
    }

    func testPetitesVariationsAucunRedessin() {
        // Une charge qui oscille de moins d'un demi-point ne change aucun pixel.
        let jitter = (0..<500).map { $0.isMultiple(of: 2) ? 0.300 : 0.304 }
        for style in CPUStyle.allCases {
            for percent in [false, true] {
                var model = model(style, percent: percent)
                var latch = DisplayLatch<CPUDisplayState>()
                _ = redraws(&model, &latch, loads: [Double](repeating: 0.302, count: 40))
                XCTAssertEqual(redraws(&model, &latch, loads: jitter), 0, "style \(style), pourcentage \(percent)")
            }
        }
    }

    func testMachineAuReposAucunRedessin() {
        // Au repos, l'usage flotte entre 1 et 3 % : une seule hauteur de colonne, un seul chiffre.
        let idle = (0..<600).map { 0.02 + 0.01 * sin(Double($0)) }
        for style in [CPUStyle.graph, .bar] {
            var model = model(style)
            var latch = DisplayLatch<CPUDisplayState>()
            _ = redraws(&model, &latch, loads: Array(idle.prefix(40)))
            XCTAssertEqual(redraws(&model, &latch, loads: Array(idle.dropFirst(40))), 0, "style \(style)")
        }
    }

    func testChargeQuiHesiteAutourDUnSeuil() {
        // 10,7 % est la limite entre une et deux hauteurs de colonne : sans hystérésis,
        // cette charge redessinerait le graphique et la jauge à presque chaque relevé.
        let hesitant = (0..<600).map { 0.107 + 0.012 * sin(Double($0)) }
        for style in [CPUStyle.graph, .bar] {
            var model = model(style)
            var latch = DisplayLatch<CPUDisplayState>()
            _ = redraws(&model, &latch, loads: Array(hesitant.prefix(40)))
            XCTAssertEqual(redraws(&model, &latch, loads: Array(hesitant.dropFirst(40))), 0, "style \(style)")
        }
    }

    func testUneRepriseNeGardeRienDeLaChargeDAvant() {
        for style in [CPUStyle.text, .bar] {
            var model = model(style)
            for _ in 0..<20 { model.ingest(usage(0.9)) }
            model.resume(after: 3_600)
            XCTAssertNil(model.state.percent)
            XCTAssertEqual(model.state.barLevel, 0)
            let state = model.ingest(usage(0.1))
            if style == .text {
                XCTAssertEqual(state.percent, 10)
            } else {
                XCTAssertEqual(state.barLevel, 1)
            }
        }
    }

    func testUneRepriseLaisseUnTrouDansLeGraphique() {
        func columns(after gap: Double) -> [UInt8] {
            var model = model(.graph)
            for _ in 0..<GlyphMetrics.graphColumns { model.ingest(usage(1)) }
            model.resume(after: gap)
            return Array(model.ingest(usage(0.5)).columns)
        }
        let full = UInt8(GlyphMetrics.glyphHeight), half = full / 2
        // Reprise immédiate : aucun relevé n'a manqué.
        XCTAssertEqual(columns(after: 1).suffix(3), [full, full, half])
        XCTAssertEqual(columns(after: 3.9).suffix(3), [full, full, half])
        // Dix secondes sans relevé, à un relevé toutes les deux secondes : quatre colonnes vides.
        XCTAssertEqual(columns(after: 10).suffix(6), [full, 0, 0, 0, 0, half])
        // Une nuit, ou une durée absurde : il ne reste que le relevé présent.
        for gap in [30_000, 1e300, .infinity, .nan] {
            XCTAssertEqual(columns(after: gap).filter { $0 > 0 }, [half], "\(gap)")
        }
        XCTAssertEqual(columns(after: -5).suffix(2), [full, half])
    }

    func testUnChangementVisibleRedessine() {
        var model = model(.graph)
        var latch = DisplayLatch<CPUDisplayState>()
        _ = redraws(&model, &latch, loads: [Double](repeating: 0.10, count: 40))
        XCTAssertEqual(redraws(&model, &latch, loads: [0.90]), 1)
        XCTAssertEqual(latch.displayed?.columns.last, UInt8(quantize(0.90, levels: CPUDisplayModel.levels)))
    }

    func testLeGraphiqueMontreLesRelevesBruts() {
        var model = model(.graph)
        for load in [0.0, 0.5, 1.0, 0.25] {
            model.ingest(usage(load))
        }
        let columns = model.state.columns
        XCTAssertEqual(columns.count, 32)
        XCTAssertEqual(Array(columns.suffix(4)), [0, 7, 14, 4])
        XCTAssertEqual(Array(columns.prefix(28)), [UInt8](repeating: 0, count: 28))
    }

    func testLesChampsInutilesAuStyleRestentConstants() {
        // Jauge sans pourcentage : le chiffre lissé bouge, pas la hauteur. Aucun redessin.
        var bar = model(.bar)
        var latch = DisplayLatch<CPUDisplayState>()
        _ = redraws(&bar, &latch, loads: [Double](repeating: 0.30, count: 30))
        XCTAssertEqual(redraws(&bar, &latch, loads: [Double](repeating: 0.32, count: 30)), 0)
        XCTAssertNil(bar.state.percent)
        XCTAssertEqual(bar.state.columns, [])
        XCTAssertEqual(bar.state.barLevel, 4)

        // La même suite avec le pourcentage affiché : le chiffre passe de 30 à 32.
        var withPercent = model(.bar, percent: true)
        var second = DisplayLatch<CPUDisplayState>()
        _ = redraws(&withPercent, &second, loads: [Double](repeating: 0.30, count: 30))
        XCTAssertGreaterThan(redraws(&withPercent, &second, loads: [Double](repeating: 0.32, count: 30)), 0)
        XCTAssertEqual(withPercent.state.percent, 32)

        let text = model(.text)
        XCTAssertEqual(text.state.barLevel, 0)
        XCTAssertEqual(text.state.columns, [])
    }

    func testLissageDuChiffre() {
        var model = model(.text, interval: 2)
        model.ingest(usage(0))
        XCTAssertEqual(model.state.percent, 0)
        // Un pic isolé n'est pas affiché tel quel : 1 - e^-1 = 63 %.
        model.ingest(usage(1))
        XCTAssertEqual(model.state.percent, 63)
        model.ingest(usage(0))
        XCTAssertEqual(model.state.percent, 23)
    }

    func testChangerDeStyleGardeLHistorique() {
        var model = model(.bar)
        for load in [0.5, 1.0] {
            model.ingest(usage(load))
        }
        model.configure(.init(style: .graph, showsPercent: true, interval: 2))
        let state = model.state
        XCTAssertEqual(state.style, .graph)
        XCTAssertEqual(Array(state.columns.suffix(2)), [7, 14])
        XCTAssertNotNil(state.percent)
        XCTAssertEqual(state.barLevel, 0)
        // La même configuration une seconde fois ne change rien.
        model.configure(.init(style: .graph, showsPercent: true, interval: 2))
        XCTAssertEqual(model.state, state)
    }

    func testIntervalleMinimal() {
        XCTAssertEqual(CPUDisplayModel.Configuration(style: .text, showsPercent: false, interval: 0).interval, 1)
    }

    func testChangerLIntervalleRegleLeLissage() {
        var slow = model(.text, interval: 1)
        var fast = model(.text, interval: 10)
        for target in [0.0, 1.0] {
            slow.ingest(usage(target))
            fast.ingest(usage(target))
        }
        // Sur 10 s, un relevé pèse presque tout ; sur 1 s, 39 %.
        XCTAssertEqual(slow.state.percent, 39)
        XCTAssertEqual(fast.state.percent, 99)
        slow.configure(.init(style: .text, showsPercent: false, interval: 10))
        slow.ingest(usage(1))
        XCTAssertEqual(slow.state.percent, 100)
    }
}

final class BatteryDisplayStateTests: XCTestCase {
    private func battery(_ percent: Int, ac: Bool = false, charging: Bool = false, charged: Bool = false,
                         toEmpty: Int? = nil, toFull: Int? = nil) -> BatteryState {
        BatteryState(percent: percent, isOnACPower: ac, isCharging: charging, isCharged: charged,
                     minutesToEmpty: toEmpty, minutesToFull: toFull)
    }

    private func shown(_ state: BatteryState?, _ change: (inout BatteryAppearance) -> Void = { _ in }) -> BatteryDisplayState {
        var appearances = BatteryAppearances()
        for phase in BatteryState.Phase.allCases {
            change(&appearances[phase])
        }
        return BatteryDisplayState(state: state, appearances: appearances)
    }

    /// Le tableau demandé, état par état.
    func testLesQuatreEtatsDOrigine() {
        XCTAssertEqual(
            shown(battery(76, ac: true, charging: true, toFull: 52)),
            BatteryDisplayState(lead: .time(52), percent: 76, reservesHundred: true, showsCell: true,
                                fillLevel: 26, levelColor: .green, symbol: .bolt, plugIsHollow: false))
        XCTAssertEqual(
            shown(battery(44, toEmpty: 142)),
            BatteryDisplayState(lead: .time(142), percent: 44, reservesHundred: true, showsCell: true,
                                fillLevel: 15, levelColor: .automatic, symbol: .nothing, plugIsHollow: false))
        XCTAssertEqual(
            shown(battery(80, ac: true)),
            BatteryDisplayState(lead: .pause, percent: 80, reservesHundred: false, showsCell: true,
                                fillLevel: 27, levelColor: .automatic, symbol: .plug, plugIsHollow: true))
        XCTAssertEqual(
            shown(battery(100, ac: true, charged: true)),
            BatteryDisplayState(lead: nil, percent: 100, reservesHundred: true, showsCell: true,
                                fillLevel: 34, levelColor: .automatic, symbol: .plug, plugIsHollow: false))
    }

    func testDureeInconnue() {
        // Pendant le calcul du système : une durée inconnue, donc « -:-- », pas une ligne absente.
        XCTAssertEqual(shown(battery(44)).lead, .time(nil))
        XCTAssertEqual(shown(battery(44, ac: true, charging: true)).lead, .time(nil))
        XCTAssertEqual(shown(battery(44)) { $0.text = .time }.lead, .time(nil))
        // Une durée qui ne concerne pas l'état en cours n'est jamais montrée.
        XCTAssertEqual(shown(battery(44, toFull: 52)).lead, .time(nil))
        XCTAssertEqual(shown(battery(44, ac: true, charging: true, toEmpty: 142)).lead, .time(nil))
        XCTAssertEqual(shown(battery(80, ac: true, toEmpty: 142, toFull: 52)).lead, .pause)
        XCTAssertNil(shown(battery(100, ac: true, charged: true, toEmpty: 142)).lead)
    }

    /// Débrancher puis rebrancher : chaque lecture suffit à elle seule, rien ne reste de l'état d'avant.
    func testTransitions() {
        let readings = [
            battery(76, ac: true, charging: true, toFull: 52),
            battery(76), battery(76, toEmpty: 300),
            battery(76, ac: true, charging: true), battery(77, ac: true, charging: true, toFull: 50),
            battery(80, ac: true), battery(80, toEmpty: 310), battery(100, ac: true),
        ]
        let states = readings.map { shown($0) }
        XCTAssertEqual(states.map(\.lead), [
            .time(52), .time(nil), .time(300), .time(nil), .time(50), .pause, .time(310), nil,
        ])
        XCTAssertEqual(states.map(\.symbol), [.bolt, .nothing, .nothing, .bolt, .bolt, .plug, .nothing, .plug])
        XCTAssertEqual(states.map(\.levelColor), [
            .green, .automatic, .automatic, .green, .green, .automatic, .automatic, .automatic,
        ])
        // Et chacune se voit : deux états voisins ne donnent jamais la même image.
        for (before, after) in zip(states, states.dropFirst()) {
            XCTAssertNotEqual(before, after)
        }
    }

    func testRougeADixPourCentSurBatterie() {
        XCTAssertEqual(shown(battery(10)).levelColor, .red)
        XCTAssertEqual(shown(battery(11)).levelColor, .automatic)
        XCTAssertEqual(shown(battery(5, ac: true, charging: true)).levelColor, .green)
        XCTAssertEqual(shown(battery(5, ac: true)).levelColor, .automatic)
        // L'alerte passe avant la couleur choisie.
        XCTAssertEqual(shown(battery(10)) { $0.levelColor = .blue }.levelColor, .red)
        XCTAssertEqual(shown(battery(11)) { $0.levelColor = .blue }.levelColor, .blue)
    }

    func testNiveauDeLaPile() {
        XCTAssertEqual(shown(battery(0)).fillLevel, 0)
        XCTAssertEqual(shown(battery(1)).fillLevel, 1, "presque vide : il reste un trait")
        XCTAssertEqual(shown(battery(50)).fillLevel, 17)
        XCTAssertEqual(shown(battery(100)).fillLevel, GlyphMetrics.batteryFillLevels)
        // Pile vide : aucune couleur à l'écran, donc aucune dans l'état.
        XCTAssertEqual(shown(battery(0)).levelColor, .automatic)
    }

    func testApparencesChoisies() {
        let source = battery(44, toEmpty: 142)
        let percent = shown(source) { $0.text = .percent }
        XCTAssertNil(percent.lead)
        XCTAssertEqual(percent.percent, 44)
        let time = shown(source) { $0.text = .time }
        XCTAssertEqual(time.lead, .time(142))
        XCTAssertNil(time.percent)
        let bare = shown(source) { $0.text = .nothing }
        XCTAssertNil(bare.lead)
        XCTAssertNil(bare.percent)
        XCTAssertTrue(bare.showsCell)
        let noCell = shown(source) { $0.showsCell = false; $0.symbol = .bolt; $0.levelColor = .pink }
        XCTAssertFalse(noCell.showsCell)
        XCTAssertEqual(noCell.fillLevel, 0)
        XCTAssertEqual(noCell.levelColor, .automatic)
        XCTAssertEqual(noCell.symbol, .bolt)
        // La prise n'est percée qu'en pause.
        XCTAssertFalse(shown(source) { $0.symbol = .plug }.plugIsHollow)
        XCTAssertFalse(shown(battery(80, ac: true)) { $0.symbol = .bolt }.plugIsHollow)
    }

    func testBatterieIllisible() {
        let state = shown(nil)
        XCTAssertTrue(state.showsCell)
        XCTAssertEqual(state.fillLevel, 0)
        XCTAssertNil(state.percent)
        XCTAssertNil(state.lead)
        XCTAssertEqual(state.symbol, .nothing)
    }

    func testUnChangementInvisibleNeRedessinePas() {
        var latch = DisplayLatch<BatteryDisplayState>()
        let cellOnly = { (state: BatteryState) in self.shown(state) { $0.text = .nothing } }
        XCTAssertTrue(latch.offer(cellOnly(battery(58, toEmpty: 205))))
        // La durée change, elle n'est pas affichée ; 58 et 57 % remplissent presque la même largeur.
        XCTAssertFalse(latch.offer(cellOnly(battery(58, toEmpty: 190))))
        XCTAssertFalse(latch.offer(cellOnly(battery(59, toEmpty: 188))))
        XCTAssertTrue(latch.offer(cellOnly(battery(50, toEmpty: 150))))
        // Avec tout affiché, la minute qui passe se voit.
        var full = DisplayLatch<BatteryDisplayState>()
        XCTAssertTrue(full.offer(shown(battery(58, toEmpty: 205))))
        XCTAssertFalse(full.offer(shown(battery(58, toEmpty: 205))))
        XCTAssertTrue(full.offer(shown(battery(58, toEmpty: 204))))
    }
}
