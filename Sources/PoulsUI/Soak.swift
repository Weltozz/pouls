import AppKit
import PoulsCore

extension AppController {
    func startSoak(iterations: Int, checkpoints: Bool) {
        let run = SoakRun(controller: self, total: iterations, checkpoints: checkpoints)
        soak = run
        run.start()
    }
}

/// Essai accéléré : rejoue le chemin de mise à jour et de dessin de la production, sur
/// les vrais éléments de la barre de menus, aussi vite que le système dessine.
///
/// Les passages appellent les mêmes fonctions que la production :
/// - à chaque passage, `sampleCPU()`, appelée d'ordinaire par la minuterie ;
/// - tous les 4 passages, `refreshBattery()`, appelée d'ordinaire par la notification
///   d'IOKit (en production la batterie change bien plus rarement que le processeur) ;
/// - tous les 50 passages, la lecture par cœur, la lecture du registre de la batterie
///   et le dessin des deux blocs de menu (hors écran, puisque aucun menu n'est ouvert).
///
/// Les sources sont synthétiques (voir `Synthetic.swift`) pour que chaque passage change
/// l'état affiché ; les vraies lectures du système n'ont lieu que de temps en temps. Les
/// suspensions, les vrais menus et le retrait d'éléments sont l'affaire de `LifecycleRun`. Un passage n'est lancé que lorsque le dessin du précédent a vraiment
/// eu lieu : le nombre de dessins compté est donc celui du système, pas une estimation.
@MainActor
final class SoakRun: NSObject {
    private unowned let controller: AppController
    private let total: Int
    private let checkpoints: Bool

    private var done = 0
    private var timer: Timer?
    private var timeout: Timer?
    private var waitingForSignal = false

    private var awaitingDraw = false
    private var expectedCPUDraws = 0
    private var expectedBatteryDraws = 0
    private var waitStart: Double?
    /// Repli : si le système ne dessine pas la vue de lui-même (élément hors de l'écran),
    /// le dessin est forcé. Signalé dans le résultat.
    private var forcedDisplay = false

    private var pending: [(at: Int, name: String)]
    private var readings: [(name: String, memory: MemoryReading)] = []
    private var activeSeconds = 0.0
    private var resumedAt = 0.0
    private var variant = 0
    private let segment: Int
    private var menuPasses = 0
    /// Part de l'heure réelle : le dessin du lancement est déjà daté de l'horloge réelle, et
    /// une horloge qui repartirait de zéro ne la rattraperait jamais.
    private var virtualTime = SystemInfo.monotonicSeconds()
    private var batteryPasses = 0
    private let cpuRenderer = OffscreenRenderer()
    private let batteryRenderer = OffscreenRenderer()

    /// L'essai est découpé en segments égaux, et chaque segment parcourt toutes les
    /// combinaisons de réglages. Les relevés de mémoire tombent à la fin des segments, donc
    /// toujours sur la même combinaison : eux seuls sont comparables entre eux.
    static let segments = 20
    /// Au-delà, un dessin attendu ne viendra plus, même forcé.
    static let drawTimeout = 30.0
    static let batteryPeriod = 4
    static let menuPeriod = 50

    /// Combinaisons de réglages parcourues à tour de rôle : tous les chemins de dessin y passent.
    static let variants: [Settings] = [
        Settings(interval: 2, cpuStyle: .graph, cpuShowsPercent: false, showCPU: true, showBattery: true),
        Settings(interval: 2, cpuStyle: .graph, cpuShowsPercent: true, showCPU: true, showBattery: true,
                 battery: appearances { $0.text = .percent; $0.levelColor = .blue }),
        Settings(interval: 1, cpuStyle: .bar, cpuShowsPercent: false, showCPU: true, showBattery: true,
                 battery: appearances { $0.text = .nothing; $0.symbol = .bolt; $0.levelColor = .orange }),
        Settings(interval: 5, cpuStyle: .bar, cpuShowsPercent: true, showCPU: true, showBattery: true,
                 battery: appearances { $0.showsCell = false; $0.symbol = .plug }),
        Settings(interval: 10, cpuStyle: .text, cpuShowsPercent: false, showCPU: true, showBattery: true,
                 battery: appearances { $0.text = .time; $0.levelColor = .pink }),
    ]

    /// Même changement dans les quatre états ; un texte sans sens dans l'un d'eux y est ignoré.
    private static func appearances(_ change: (inout BatteryAppearance) -> Void) -> BatteryAppearances {
        var result = BatteryAppearances()
        for phase in BatteryState.Phase.allCases {
            change(&result[phase])
        }
        return result
    }

    init(controller: AppController, total: Int, checkpoints: Bool) {
        self.controller = controller
        self.total = total
        self.checkpoints = checkpoints
        segment = max(1, total / Self.segments)
        pending = [
            (segment, "debut"),
            (segment * (Self.segments / 2), "milieu"),
            (segment * Self.segments, "fin"),
        ]
    }

    func start() {
        setlinebuf(stdout)
        print("ESSAI pid=\(ProcessInfo.processInfo.processIdentifier) passages=\(total) "
            + "jalons=\(checkpoints ? "oui" : "non") bac_a_sable=\(SystemInfo.isSandboxed ? "actif" : "inactif") "
            + "version=\(AppController.versionText)")
        if checkpoints {
            controller.handleSignal(SIGUSR2) { [weak self] in self?.resume() }
        }
        // Horloge virtuelle : chaque passage vaut un intervalle de mesure. Les passages
        // complets par AppKit gardent ainsi la même proportion qu'en production.
        controller.clock = { [unowned self] in virtualTime }
        controller.settings = Self.variants[0]
        controller.applySettings()
        report("DEPART")
        schedule()
    }

    private func schedule() {
        resumedAt = SystemInfo.monotonicSeconds()
        // Intervalle minimal : un passage par tour de boucle, donc un cycle d'affichage par passage.
        let created = Timer(timeInterval: 0.0001, target: self, selector: #selector(fire(_:)), userInfo: nil, repeats: true)
        RunLoop.main.add(created, forMode: .common)
        timer = created
    }

    private func suspend() {
        timer?.invalidate()
        timer = nil
        activeSeconds += SystemInfo.monotonicSeconds() - resumedAt
    }

    @objc private func fire(_ timer: Timer) {
        if awaitingDraw {
            let drawn = controller.cpuView.drawCount >= expectedCPUDraws
                && controller.batteryView.drawCount >= expectedBatteryDraws
            if drawn {
                awaitingDraw = false
                waitStart = nil
            } else {
                let now = SystemInfo.monotonicSeconds()
                if waitStart == nil {
                    waitStart = now
                } else if let start = waitStart, now - start > 1, !forcedDisplay {
                    forcedDisplay = true
                    print("ATTENTION le système ne dessine pas la vue de lui-même (élément hors de l'écran ?) : dessin forcé à partir du passage \(done)")
                }
                if forcedDisplay {
                    controller.cpuView.displayIfNeeded()
                    controller.batteryView.displayIfNeeded()
                }
                if let start = waitStart, now - start > Self.drawTimeout {
                    // Même forcé, le dessin n'aboutit pas : l'essai tournerait à vide sans fin.
                    print("ECHEC aucun dessin en \(Int(Self.drawTimeout)) s au passage \(done) : essai abandonné")
                    exit(1)
                }
                return
            }
        }
        if let next = pending.first, done >= next.at {
            pending.removeFirst()
            checkpoint(next.name)
            return
        }
        if done >= segment * Self.segments {
            finish()
            return
        }
        iterate()
    }

    private func iterate() {
        let next = done % segment * Self.variants.count / segment
        if next != variant {
            variant = next
            controller.settings = Self.variants[variant]
            controller.applySettings()
        }
        done += 1
        virtualTime += Double(controller.settings.interval)
        let cpuView = controller.cpuView
        let batteryView = controller.batteryView
        let cpuRequests = cpuView.redrawsRequested
        let batteryRequests = batteryView.redrawsRequested
        let cpuDraws = cpuView.drawCount
        let batteryDraws = batteryView.drawCount

        controller.sampleCPU()
        if done % Self.batteryPeriod == 0 {
            controller.refreshBattery()
            batteryPasses += 1
        }
        if done % Self.menuPeriod == 0 {
            exerciseMenuPath()
        }

        expectedCPUDraws = cpuDraws + (cpuView.redrawsRequested > cpuRequests ? 1 : 0)
        expectedBatteryDraws = batteryDraws + (batteryView.redrawsRequested > batteryRequests ? 1 : 0)
        awaitingDraw = true
        // En production, chaque mise à jour est envoyée seule au serveur de fenêtres. À la
        // cadence de l'essai, le système en regrouperait plusieurs : on envoie donc à chaque passage.
        CATransaction.flush()
        if forcedDisplay {
            cpuView.displayIfNeeded()
            batteryView.displayIfNeeded()
        }
        if done % segment == 0 {
            report("PROGRES")
        }
    }

    /// Ce que fait l'ouverture d'un menu, sans l'ouvrir.
    private func exerciseMenuPath() {
        menuPasses += 1
        if controller.topology == nil {
            controller.topology = CoreTopology.readFromSystem(coreCount: SystemInfo.logicalCoreCount)
        }
        controller.sampleCores()
        controller.refreshCPUDetail()
        controller.batteryDetails = controller.batterySource.readDetails()
        controller.refreshBatteryDetail()
        cpuRenderer.draw(controller.cpuDetail)
        batteryRenderer.draw(controller.batteryDetail)
        _ = controller.diagnosticLines()
    }

    private func report(_ label: String) {
        let elapsed = activeSeconds + (timer == nil ? 0 : SystemInfo.monotonicSeconds() - resumedAt)
        let rate = elapsed > 0 ? Int(Double(done) / elapsed) : 0
        print("\(label) passages=\(done) dessins_processeur=\(controller.cpuView.drawCount) "
            + "dessins_batterie=\(controller.batteryView.drawCount) "
            + "\(MemoryReading.now().text) passages_par_seconde=\(rate)")
    }

    private func checkpoint(_ name: String) {
        readings.append((name, MemoryReading.now()))
        report("JALON \(name)")
        guard checkpoints else { return }
        // Pause : le processus ne fait plus rien pendant que l'empreinte est mesurée de l'extérieur.
        suspend()
        waitingForSignal = true
        let limit = Timer(timeInterval: 600, target: self, selector: #selector(timedOut(_:)), userInfo: nil, repeats: false)
        RunLoop.main.add(limit, forMode: .common)
        timeout = limit
    }

    @objc private func timedOut(_ timer: Timer) {
        print("ATTENTION aucun signal SIGUSR2 reçu en 10 minutes : l'essai reprend seul")
        resume()
    }

    func resume() {
        guard waitingForSignal else { return }
        waitingForSignal = false
        timeout?.invalidate()
        timeout = nil
        schedule()
    }

    private func finish() {
        suspend()
        // Avec les intervalles des cinq combinaisons, plus d'un tiers des redessins passent
        // par AppKit. Si ce n'est pas le cas, l'essai ne rejoue pas la production.
        let complete = controller.cpuView.completeUpdates, direct = controller.cpuView.directUpdates
        if complete * 10 < (complete + direct) * 3 {
            print("ATTENTION seulement \(complete) passages complets sur \(complete + direct) redessins : essai non représentatif")
        }
        let cpuSource = controller.cpuSource as? SyntheticCPUSource
        let batterySource = controller.batterySource as? SyntheticBatterySource
        print("RESULTAT passages=\(done) dessins_processeur=\(controller.cpuView.drawCount) "
            + "dessins_batterie=\(controller.batteryView.drawCount) "
            + "redessins_processeur_demandes=\(controller.cpuView.redrawsRequested) "
            + "redessins_batterie_demandes=\(controller.batteryView.redrawsRequested) "
            + "directs_processeur=\(controller.cpuView.directUpdates) "
            + "complets_processeur=\(controller.cpuView.completeUpdates) "
            + "passages_batterie=\(batteryPasses) passages_menu=\(menuPasses) "
            + "lectures_host_statistics=\(cpuSource?.realTotalReads ?? 0) "
            + "lectures_host_processor_info=\(cpuSource?.realCoreReads ?? 0) "
            + "lectures_iops=\(batterySource?.realStateReads ?? 0) "
            + "dessin_force=\(forcedDisplay ? "oui" : "non") duree_s=\(Int(activeSeconds.rounded()))")
        for reading in readings {
            print("MEMOIRE \(reading.name) \(reading.memory.text)")
        }
        NSApp.terminate(nil)
    }
}
