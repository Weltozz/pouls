import AppKit
import PoulsCore

/// Ce que le processus occupe à un instant donné.
struct MemoryReading {
    var footprint: UInt64
    var heapBytes: UInt64
    var heapBlocks: UInt64
    var ports: Int

    static func now() -> MemoryReading {
        let heap = SystemInfo.heapInUse()
        return MemoryReading(
            footprint: SystemInfo.physicalFootprint() ?? 0,
            heapBytes: heap.bytes, heapBlocks: heap.blocks,
            ports: SystemInfo.machPortCount() ?? 0
        )
    }

    var text: String {
        "empreinte_octets=\(footprint) tas_octets=\(heapBytes) tas_blocs=\(heapBlocks) ports=\(ports)"
    }

    func growth(since earlier: MemoryReading) -> String {
        /// Une lecture ratée vaut 0 : la différence paraîtrait parfaite sans avoir été mesurée.
        func difference(_ now: Int, _ before: Int) -> String {
            now > 0 && before > 0 ? String(now - before) : "indisponible"
        }
        return "ports=\(difference(ports, earlier.ports)) "
            + "tas_blocs=\(difference(Int(heapBlocks), Int(earlier.heapBlocks))) "
            + "tas_octets=\(difference(Int(heapBytes), Int(earlier.heapBytes))) "
            + "empreinte_octets=\(difference(Int(footprint), Int(earlier.footprint)))"
    }
}

extension AppController {
    func startLifecycles(count: Int) {
        let run = LifecycleRun(controller: self, count: count)
        lifecycles = run
        run.start()
    }
}

/// Essai des cycles de vie : ce que l'essai accéléré ne rejoue pas, parce que cela
/// n'arrive que quelques fois par jour, mais pendant des mois. Chaque série fait
/// d'abord quelques cycles à blanc, puis compare la mémoire avant et après.
///
/// Tout est réel (minuterie, source d'alimentation, éléments de la barre, lectures), sauf
/// l'ouverture des menus : leurs délégués sont appelés comme le fait AppKit, sans qu'aucun
/// menu ne s'affiche à l'écran.
@MainActor
final class LifecycleRun: NSObject {
    private enum Series: String, CaseIterable {
        /// Écran éteint puis rallumé : minuterie et source d'alimentation.
        case suspensions
        /// Ouverture puis fermeture d'un menu, sous-menus et validation des articles compris.
        case menus
        /// Changements d'intervalle, de style et de composants.
        case reglages
        /// Élément masqué puis réaffiché.
        case elements

        /// Nombre de cycles après lequel la série retrouve son état de départ. Les deux
        /// relevés tombent sur un multiple : on compare la mémoire à réglages égaux.
        @MainActor var period: Int {
            switch self {
            case .suspensions: 1
            case .menus, .elements: 2
            case .reglages: LifecycleRun.commands.count
            }
        }
    }

    private unowned let controller: AppController
    private let count: Int
    private var remaining = Series.allCases
    private var warmup = 0
    private var target = 0
    /// Suspensions comptées par le contrôleur au premier relevé de la série.
    private var suspensionsBefore = 0
    private var wasMeasuring = false
    /// Les deux éléments sont suivis : sans cela, une suspension ne retire rien.
    private var isMeasuring: Bool { controller.timer != nil && controller.powerNotifier.isEnabled }
    private var cycle = 0
    private var isSecondHalf = false
    private var reference: MemoryReading?
    private var timer: Timer?

    /// Chaque changement d'apparence touche les états où peut se trouver le Mac pendant
    /// l'essai : l'élément est vraiment redessiné, avec une autre largeur.
    static let commands: [MenuCommand] = [
        .interval(1), .cpuStyle(.bar), .cpuPercent,
        .batteryText(.discharging, .percent), .batteryText(.charging, .percent), .batteryText(.pluggedNotCharging, .percent),
        .interval(5), .cpuStyle(.text),
        .batteryCell(.discharging), .batteryCell(.charging), .batteryCell(.pluggedNotCharging), .batteryCell(.charged),
        .interval(10), .cpuStyle(.graph), .cpuPercent, .resetBatteryAppearance, .interval(2),
    ]

    init(controller: AppController, count: Int) {
        self.controller = controller
        self.count = count
    }

    func start() {
        setlinebuf(stdout)
        print("CYCLES pid=\(ProcessInfo.processInfo.processIdentifier) cycles=\(count) "
            + "bac_a_sable=\(SystemInfo.isSandboxed ? "actif" : "inactif") version=\(AppController.versionText)")
        // Quelques secondes de marche normale : le système finit de s'initialiser.
        after(5, #selector(beginSeries(_:)))
    }

    private func after(_ delay: Double, _ selector: Selector) {
        let created = Timer(timeInterval: delay, target: self, selector: selector, userInfo: nil, repeats: false)
        RunLoop.main.add(created, forMode: .common)
    }

    @objc private func beginSeries(_ timer: Timer) {
        guard let series = remaining.first else {
            print("RESULTAT \(MemoryReading.now().text)")
            NSApp.terminate(nil)
            return
        }
        // Masquer un élément remet en page la barre de menus de l'utilisateur : dix fois moins de cycles.
        target = Self.roundUp(series == .elements ? count / 10 : count, toMultipleOf: series.period)
        warmup = Self.roundUp(max(10, target / 10), toMultipleOf: series.period)
        cycle = 0
        reference = nil
        let created = Timer(
            timeInterval: series == .elements ? 0.01 : 0.001,
            target: self, selector: #selector(step(_:)), userInfo: nil, repeats: true
        )
        RunLoop.main.add(created, forMode: .common)
        self.timer = created
    }

    static func roundUp(_ value: Int, toMultipleOf period: Int) -> Int {
        (value + period - 1) / period * period
    }

    @objc private func step(_ timer: Timer) {
        guard let series = remaining.first else { return }
        if cycle == warmup || cycle == warmup + target, !isSecondHalf {
            // Une demi-seconde de repos avant chaque relevé : le système finit ses travaux différés.
            self.timer?.invalidate()
            self.timer = nil
            after(0.5, #selector(takeReading(_:)))
            return
        }
        perform(series, first: !isSecondHalf)
        if isSecondHalf {
            cycle += 1
        }
        isSecondHalf.toggle()
    }

    @objc private func takeReading(_ timer: Timer) {
        guard let series = remaining.first else { return }
        let now = MemoryReading.now()
        if let reference {
            print("SERIE \(series.rawValue) cycles=\(target) \(now.growth(since: reference))")
            if series == .suspensions {
                // Session verrouillée ou éléments cachés : la minuterie et la source
                // d'alimentation étaient déjà retirées, et la série n'a rien exercé.
                let observed = controller.counters.suspensions - suspensionsBefore
                if observed != target || !wasMeasuring || !isMeasuring {
                    print("ATTENTION série non valable : \(observed) suspensions observées sur \(target), "
                        + "minuterie et source d'alimentation actives aux deux relevés : \(wasMeasuring && isMeasuring ? "oui" : "non")")
                }
            }
            remaining.removeFirst()
            beginSeries(timer)
            return
        }
        reference = now
        suspensionsBefore = controller.counters.suspensions
        wasMeasuring = isMeasuring
        // Sort du palier d'échauffement et reprend la série.
        perform(series, first: true)
        isSecondHalf = true
        let created = Timer(
            timeInterval: series == .elements ? 0.01 : 0.001,
            target: self, selector: #selector(step(_:)), userInfo: nil, repeats: true
        )
        RunLoop.main.add(created, forMode: .common)
        self.timer = created
    }

    private func updateSubmenus(of menu: NSMenu) {
        for submenu in menu.items.compactMap(\.submenu) {
            controller.menuNeedsUpdate(submenu)
            submenu.update()
            updateSubmenus(of: submenu)
        }
    }

    /// Chaque cycle se fait en deux moitiés, séparées par un tour de boucle.
    private func perform(_ series: Series, first: Bool) {
        switch series {
        case .suspensions:
            controller.updateGate { $0.screensAsleep = first }
        case .menus:
            let menu = cycle % 2 == 0 ? controller.cpuMenu : controller.batteryMenu
            if first {
                controller.menuWillOpen(menu)
                menu.update()
                updateSubmenus(of: menu)
            } else {
                controller.menuDidClose(menu)
            }
        case .reglages:
            guard first else { return }
            let sender = NSMenuItem()
            sender.identifier = NSUserInterfaceItemIdentifier(Self.commands[cycle % Self.commands.count].identifier)
            controller.commandChosen(sender)
        case .elements:
            if cycle % 2 == 0 {
                controller.settings.showCPU = !first
            } else {
                controller.settings.showBattery = !first
            }
            controller.applySettings()
        }
    }
}
