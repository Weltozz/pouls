import AppKit
import PoulsCore
import XCTest
@testable import PoulsUI

final class DetailRowsTests: XCTestCase {
    private let space = "\u{00A0}"
    private let hybridCPU = CoreTopology(groups: [
        .init(name: "économes", cores: [0, 1, 2, 3]),
        .init(name: "performants", cores: [4, 5, 6, 7, 8, 9, 10, 11]),
    ])

    func testLignesDuProcesseur() {
        let rows = DetailRows.cpu(
            usage: CPUUsage(user: 0.082, system: 0.041, idle: 0.877),
            cores: [Double](repeating: 0.5, count: 12), coreCount: 12, topology: hybridCPU,
            load: (1.25, 1.50, 1.75), uptimeSeconds: 12 * 86_400 + 4 * 3_600 + 12 * 60
        )
        XCTAssertEqual(rows, [
            .header(title: "Processeur", value: "12\(space)%"),
            .pair(label: "Utilisateur", value: "8,2\(space)%"),
            .pair(label: "Système", value: "4,1\(space)%"),
            .pair(label: "Inactif", value: "87,7\(space)%"),
            .space(6),
            .caption("Utilisation par cœur"),
            .cores(values: [Double](repeating: 0.5, count: 12), count: 12, groups: hybridCPU.groups),
            .space(6),
            .pair(label: "Charge moyenne", value: "1,25  1,50  1,75"),
            .pair(label: "Allumé depuis", value: "12\(space)j 4\(space)h 12\(space)min"),
        ])
    }

    func testProcesseurSansMesure() {
        let rows = DetailRows.cpu(usage: nil, cores: [], coreCount: 8, topology: .unknown, load: nil, uptimeSeconds: 30)
        XCTAssertEqual(rows[0], .header(title: "Processeur", value: "\u{2013}"))
        XCTAssertEqual(rows[1], .pair(label: "Utilisateur", value: "\u{2013}"))
        XCTAssertEqual(rows[6], .cores(values: [], count: 8, groups: []))
        XCTAssertEqual(rows[8], .pair(label: "Charge moyenne", value: "\u{2013}"))
        XCTAssertEqual(rows[9], .pair(label: "Allumé depuis", value: "moins d\u{2019}une minute"))
    }

    private func battery(_ percent: Int, ac: Bool = false, charging: Bool = false, charged: Bool = false,
                         toEmpty: Int? = nil, toFull: Int? = nil) -> BatteryState {
        BatteryState(percent: percent, isOnACPower: ac, isCharging: charging, isCharged: charged,
                     minutesToEmpty: toEmpty, minutesToFull: toFull)
    }

    func testLignesDeLaBatterieEnDecharge() {
        let details = BatteryDetails(cycleCount: 240, designCapacity: 8_000, maximumCapacity: 6_160, temperature: 33.5, adapterWatts: nil)
        let rows = DetailRows.battery(state: battery(58, toEmpty: 205), details: details)
        XCTAssertEqual(rows, [
            .header(title: "Batterie", value: "58\(space)%"),
            .pair(label: "Alimentation", value: "Batterie"),
            .pair(label: "État", value: "En décharge"),
            .pair(label: "Temps restant", value: "3\(space)h 25\(space)min"),
            .space(6),
            .pair(label: "Cycles", value: "240"),
            .pair(label: "Capacité maximale", value: "77\(space)% (6\u{202F}160\(space)mAh)"),
            .pair(label: "Température", value: "33,5\(space)°C"),
            .pair(label: "Adaptateur", value: "Non branché"),
        ])
    }

    func testLignesDeLaBatterieSurSecteur() {
        let details = BatteryDetails(cycleCount: 12, designCapacity: 8_000, maximumCapacity: 7_840, temperature: 33.5, adapterWatts: 96)
        let charging = DetailRows.battery(state: battery(40, ac: true, charging: true, toFull: 75), details: details)
        XCTAssertEqual(charging[1], .pair(label: "Alimentation", value: "Adaptateur secteur"))
        XCTAssertEqual(charging[2], .pair(label: "État", value: "En charge"))
        XCTAssertEqual(charging[3], .pair(label: "Charge complète dans", value: "1\(space)h 15\(space)min"))
        XCTAssertEqual(charging[8], .pair(label: "Adaptateur", value: "96\(space)W"))

        let computing = DetailRows.battery(state: battery(40, ac: true, charging: true), details: .empty)
        XCTAssertEqual(computing[3], .pair(label: "Charge complète dans", value: "Calcul en cours"))
        XCTAssertEqual(computing[5], .pair(label: "Cycles", value: "Indisponible"))
        XCTAssertEqual(computing[6], .pair(label: "Capacité maximale", value: "Indisponible"))
        XCTAssertEqual(computing[7], .pair(label: "Température", value: "Indisponible"))
        XCTAssertEqual(computing[8], .pair(label: "Adaptateur", value: "Puissance inconnue"))

        let charged = DetailRows.battery(state: battery(100, ac: true, charged: true), details: details)
        XCTAssertEqual(charged[2], .pair(label: "État", value: "Rechargée"))
        XCTAssertEqual(charged[3], .pair(label: "Temps restant", value: "\u{2013}"))
        let paused = DetailRows.battery(state: battery(80, ac: true), details: details)
        XCTAssertEqual(paused[2], .pair(label: "État", value: "Branchée, charge en pause"))
        let unknown = DetailRows.battery(state: battery(80), details: details)
        XCTAssertEqual(unknown[3], .pair(label: "Temps restant", value: "Calcul en cours"))
    }

    func testSansBatterie() {
        XCTAssertEqual(DetailRows.battery(state: nil, details: .empty), [
            .header(title: "Batterie", value: "\u{2013}"),
            .pair(label: "État", value: "Aucune batterie"),
        ])
    }

    func testTextePourLesAidesTechniques() {
        let text = DetailRows.spokenText([
            .header(title: "Processeur", value: "12 %"),
            .space(6),
            .caption("Utilisation par cœur"),
            .cores(values: [0.25, 1], count: 2, groups: []),
            .cores(values: [], count: 2, groups: []),
            .pair(label: "Charge moyenne", value: "2,94"),
        ])
        XCTAssertEqual(text, "Processeur : 12 %. Utilisation par cœur. cœur 1 : 25\(space)%, cœur 2 : 100\(space)%. Charge moyenne : 2,94")
    }
}

final class CoreBarLayoutTests: XCTestCase {
    private let groups = [
        CoreTopology.Group(name: "économes", cores: [0, 1, 2, 3]),
        CoreTopology.Group(name: "performants", cores: [4, 5, 6, 7, 8, 9, 10, 11]),
    ]

    func testDouzeCoeursEnDeuxGroupes() {
        let layout = CoreBarLayout(count: 12, groups: groups, origin: CGPoint(x: 14, y: 40), availableWidth: 236)
        XCTAssertEqual(layout.order, Array(0..<12))
        XCTAssertEqual(layout.bars.count, 12)
        XCTAssertEqual(layout.bars[0], CGRect(x: 14, y: 40, width: 12, height: 30))
        // Trois points entre deux barres, douze entre deux groupes.
        XCTAssertEqual(layout.bars[1].minX - layout.bars[0].maxX, 3)
        XCTAssertEqual(layout.bars[4].minX - layout.bars[3].maxX, 12)
        XCTAssertEqual(layout.captions, [.init(text: "économes", x: 14), .init(text: "performants", x: layout.bars[4].minX)])
        XCTAssertLessThanOrEqual(layout.bars[11].maxX, 14 + 236)
    }

    func testOrdreDesGroupes() {
        let reversed = [
            CoreTopology.Group(name: "performants", cores: [2, 3]),
            CoreTopology.Group(name: "économes", cores: [0, 1]),
        ]
        let layout = CoreBarLayout(count: 4, groups: reversed, origin: .zero, availableWidth: 236)
        XCTAssertEqual(layout.order, [2, 3, 0, 1])
        XCTAssertEqual(layout.captions.map(\.text), ["performants", "économes"])
    }

    func testSansTopologieFiable() {
        let plain = CoreBarLayout(count: 8, groups: [], origin: .zero, availableWidth: 236)
        XCTAssertEqual(plain.order, Array(0..<8))
        XCTAssertTrue(plain.captions.isEmpty)
        // Des groupes qui ne couvrent pas exactement les cœurs sont ignorés.
        let partial = CoreBarLayout(count: 8, groups: groups, origin: .zero, availableWidth: 236)
        XCTAssertEqual(partial.order, Array(0..<8))
        XCTAssertTrue(partial.captions.isEmpty)
        let duplicated = [CoreTopology.Group(name: "a", cores: [0, 1]), CoreTopology.Group(name: "b", cores: [1, 2])]
        XCTAssertTrue(CoreBarLayout(count: 3, groups: duplicated, origin: .zero, availableWidth: 236).captions.isEmpty)
    }

    func testAucunCoeur() {
        let layout = CoreBarLayout(count: 0, groups: [], origin: .zero, availableWidth: 236)
        XCTAssertTrue(layout.bars.isEmpty)
        XCTAssertTrue(layout.order.isEmpty)
        XCTAssertTrue(CoreBarLayout(count: -3, groups: [], origin: .zero, availableWidth: 236).bars.isEmpty)
    }

    func testBeaucoupDeCoeursTiennentDansLaLargeur() {
        for count in [16, 24, 32, 56, 64, 96, 128, 200] {
            let layout = CoreBarLayout(count: count, groups: [], origin: CGPoint(x: 14, y: 0), availableWidth: 236)
            XCTAssertEqual(layout.bars.count, count)
            XCTAssertLessThanOrEqual(layout.bars[count - 1].maxX, 14 + 236, "\(count) cœurs")
            XCTAssertGreaterThanOrEqual(layout.bars[0].width, 1)
            // Les barres ne se chevauchent pas.
            for index in 1..<count {
                XCTAssertGreaterThanOrEqual(layout.bars[index].minX, layout.bars[index - 1].maxX)
            }
        }
        // Jusqu'à 32 cœurs, l'espacement normal est conservé.
        let wide = CoreBarLayout(count: 32, groups: [], origin: .zero, availableWidth: 236)
        XCTAssertEqual(wide.bars[1].minX - wide.bars[0].maxX, 3)
        XCTAssertEqual(wide.bars[0].width, 4)
    }

    func testPeuDeCoeursLargeurPlafonnee() {
        let layout = CoreBarLayout(count: 2, groups: [], origin: .zero, availableWidth: 236)
        XCTAssertEqual(layout.bars[0].width, CoreBarLayout.maximumBarWidth)
    }
}

@MainActor
final class DetailViewTests: XCTestCase {
    private let groups = [
        CoreTopology.Group(name: "économes", cores: [0, 1, 2, 3]),
        CoreTopology.Group(name: "performants", cores: [4, 5, 6, 7, 8, 9, 10, 11]),
    ]

    func testHauteurSelonLesLignes() {
        XCTAssertEqual(DetailView.height(of: []), 10)
        XCTAssertEqual(DetailView.height(of: [.header(title: "a", value: "b"), .pair(label: "c", value: "d"), .space(6)]), 10 + 22 + 19 + 6)
        XCTAssertEqual(DetailView.height(of: [.cores(values: [], count: 4, groups: [])]), 10 + 34)
        XCTAssertEqual(DetailView.height(of: [.cores(values: [], count: 12, groups: groups)]), 10 + 48)
    }

    func testLaVuePrendLaHauteurDeSesLignes() {
        let view = DetailView()
        XCTAssertEqual(view.frame.width, DetailView.width)
        view.rows = [.header(title: "Batterie", value: "58 %"), .pair(label: "État", value: "En décharge")]
        XCTAssertEqual(view.frame.height, 10 + 22 + 19)
        XCTAssertEqual(view.accessibilityLabel(), "Batterie : 58 %. État : En décharge")
        view.rows.append(.pair(label: "Cycles", value: "240"))
        XCTAssertEqual(view.frame.height, 10 + 22 + 19 + 19)
    }

    func testDessinDesBarresParCoeur() throws {
        let view = DetailView()
        view.appearance = Rendering.appearance(dark: false)
        var values = [Double](repeating: 0, count: 12)
        values[0] = 1
        values[5] = 0.5
        view.rows = [.cores(values: values, count: 12, groups: groups)]
        let image = Rendered(view)
        XCTAssertEqual(view.drawCount, 1)
        let layout = CoreBarLayout(count: 12, groups: groups, origin: CGPoint(x: 14, y: 7), availableWidth: DetailView.width - 28)
        // La vue est retournée : y croît vers le bas. `Rendered` compte depuis le bas.
        func alpha(bar: Int, fromTop offset: CGFloat) -> Int {
            image.alpha(layout.bars[bar].midX, view.bounds.height - (layout.bars[bar].minY + offset))
        }
        // Cœur 0 à 100 % : plein du haut en bas.
        XCTAssertGreaterThan(alpha(bar: 0, fromTop: 3), 200)
        XCTAssertGreaterThan(alpha(bar: 0, fromTop: 27), 200)
        // Cœur 5 à 50 % : moitié basse pleine, moitié haute vide (fond seul).
        XCTAssertGreaterThan(alpha(bar: 5, fromTop: 22), 200)
        XCTAssertLessThan(alpha(bar: 5, fromTop: 8), 80)
        XCTAssertGreaterThan(alpha(bar: 5, fromTop: 8), 5)
        // Cœur 1 à 0 % : fond seul.
        XCTAssertLessThan(alpha(bar: 1, fromTop: 25), 80)
        // Entre deux barres : rien.
        XCTAssertEqual(image.alpha(layout.bars[0].maxX + 1.5, view.bounds.height - (layout.bars[0].minY + 15)), 0)
        // Libellés des groupes sous les barres.
        let below = Int((layout.bars[0].maxY + 3) * 2)
        let captions = try XCTUnwrap(image.inkBounds())
        XCTAssertGreaterThan(captions.maxY, below)
    }

    func testDessinDuTexte() throws {
        let view = DetailView()
        view.appearance = Rendering.appearance(dark: true)
        view.rows = DetailRows.battery(
            state: BatteryState(percent: 58, isOnACPower: false, isCharging: false, isCharged: false,
                                minutesToEmpty: 205, minutesToFull: nil),
            details: BatteryDetails(cycleCount: 240, designCapacity: 8_000, maximumCapacity: 6_160, temperature: 33.5, adapterWatts: nil)
        )
        let image = Rendered(view)
        let ink = try XCTUnwrap(image.inkBounds())
        // Le texte respecte les marges de 14 points, à gauche comme à droite.
        XCTAssertGreaterThanOrEqual(ink.minX, 27)
        XCTAssertLessThanOrEqual(ink.maxX, Int(DetailView.width * 2) - 27)
        XCTAssertLessThan(ink.minX, 40)
        XCTAssertGreaterThan(ink.maxX, Int(DetailView.width * 2) - 40)
    }

    func testVueVide() {
        let view = DetailView()
        XCTAssertNil(Rendered(view).inkBounds())
    }
}

/// Instantanés pour l'inspection visuelle : `build/instantanes/*.png`.
@MainActor
final class SnapshotTests: XCTestCase {
    private func graph(_ percent: Int? = nil) -> CPUDisplayState {
        // Une courbe qui ressemble à une vraie activité : repos, pic, retombée.
        let columns: [UInt8] = (0..<32).map { index in
            let wave = 0.5 + 0.5 * sin(Double(index) / 3.2)
            let burst = (18...23).contains(index) ? 0.85 : 0
            return UInt8(quantize(max(0.04, 0.38 * wave, burst * (1 - Double(abs(index - 20)) / 6)), levels: 14))
        }
        return CPUDisplayState(style: .graph, showsText: percent != nil, percent: percent, barLevel: 0, columns: columns)
    }

    func testPlancheDesElementsDeLaBarre() throws {
        var sheet = ContactSheet()
        sheet.zoom = 2
        sheet.add("Processeur, graphique") { Rendering.cpuView(self.graph(), dark: $0) }
        sheet.add("Processeur, graphique et 37 %") { Rendering.cpuView(self.graph(37), dark: $0) }
        sheet.add("Processeur, graphique au repos") { dark in
            Rendering.cpuView(CPUDisplayState(style: .graph, showsText: false, percent: nil, barLevel: 0,
                                              columns: [UInt8](repeating: 1, count: 32)), dark: dark)
        }
        sheet.add("Processeur, jauge à 36 %") { dark in
            Rendering.cpuView(CPUDisplayState(style: .bar, showsText: false, percent: nil, barLevel: 5, columns: []), dark: dark)
        }
        sheet.add("Processeur, jauge et 100 %") { dark in
            Rendering.cpuView(CPUDisplayState(style: .bar, showsText: true, percent: 100, barLevel: 14, columns: []), dark: dark)
        }
        sheet.add("Processeur, texte 8 %") { dark in
            Rendering.cpuView(CPUDisplayState(style: .text, showsText: true, percent: 8, barLevel: 0, columns: []), dark: dark)
        }
        sheet.add("Processeur, texte sans mesure") { dark in
            Rendering.cpuView(CPUDisplayState(style: .text, showsText: true, percent: nil, barLevel: 0, columns: []), dark: dark)
        }
        try Rendering.write(sheet.pngData(), name: "barre.png")

        // Les mêmes à taille réelle (échelle 2, sans agrandissement), pour juger de la netteté.
        var actual = ContactSheet()
        actual.zoom = 1
        actual.labelWidth = 10
        actual.add("") { Rendering.cpuView(self.graph(37), dark: $0) }
        actual.add("") { Rendering.batteryView(Rendering.battery(58, toEmpty: 205), dark: $0) }
        actual.add("") { Rendering.batteryView(Rendering.battery(76, ac: true, charging: true, toFull: 52), dark: $0) }
        try Rendering.write(actual.pngData(), name: "barre-taille-reelle.png")
    }

    func testPlancheDesMenus() throws {
        let hybridCPU = CoreTopology(groups: [
            .init(name: "économes", cores: [0, 1, 2, 3]),
            .init(name: "performants", cores: [4, 5, 6, 7, 8, 9, 10, 11]),
        ])
        let cores = [0.42, 0.37, 0.31, 0.22, 0.61, 0.18, 0.09, 0.04, 0.02, 0.0, 0.0, 1.0]
        func detail(_ rows: [DetailRow], dark: Bool) -> NSView {
            let view = DetailView()
            view.appearance = Rendering.appearance(dark: dark)
            view.rows = rows
            return view
        }
        var sheet = ContactSheet()
        sheet.zoom = 1
        sheet.labelWidth = 170
        sheet.add("Menu du processeur") { dark in
            detail(DetailRows.cpu(usage: CPUUsage(user: 0.082, system: 0.041, idle: 0.877), cores: cores, coreCount: 12,
                                  topology: hybridCPU, load: (1.25, 1.50, 1.75), uptimeSeconds: 12 * 86_400 + 15_120), dark: dark)
        }
        sheet.add("Sans topologie, 8 cœurs") { dark in
            detail(DetailRows.cpu(usage: nil, cores: Array(cores.prefix(8)), coreCount: 8, topology: .unknown,
                                  load: nil, uptimeSeconds: 40), dark: dark)
        }
        sheet.add("Menu de la batterie") { dark in
            detail(DetailRows.battery(
                state: BatteryState(percent: 58, isOnACPower: false, isCharging: false, isCharged: false,
                                    minutesToEmpty: 205, minutesToFull: nil),
                details: BatteryDetails(cycleCount: 240, designCapacity: 8_000, maximumCapacity: 6_160, temperature: 33.5, adapterWatts: nil)
            ), dark: dark)
        }
        sheet.add("En charge") { dark in
            detail(DetailRows.battery(
                state: BatteryState(percent: 40, isOnACPower: true, isCharging: true, isCharged: false,
                                    minutesToEmpty: nil, minutesToFull: 75),
                details: BatteryDetails(cycleCount: 240, designCapacity: 8_000, maximumCapacity: 6_160, temperature: 33.5, adapterWatts: 96)
            ), dark: dark)
        }
        try Rendering.write(sheet.pngData(), name: "menus.png")
    }
}
