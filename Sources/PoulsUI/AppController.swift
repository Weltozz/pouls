import AppKit
import os
import PoulsCore

/// Un élément de la barre de menus : le `NSStatusItem` et la vue qui s'y dessine.
@MainActor
final class StatusElement {
    let autosaveName: String
    let label: String
    let view: StatusElementView
    var menu: NSMenu? {
        didSet { item?.menu = menu }
    }
    private(set) var item: NSStatusItem?
    var visibility = ItemVisibility()
    /// Faux dans les tests : tout fonctionne, mais rien n'est ajouté à la barre de menus.
    var createsItem = true

    init(autosaveName: String, label: String, view: StatusElementView) {
        self.autosaveName = autosaveName
        self.label = label
        self.view = view
    }

    private(set) var isVisible = false
    var window: NSWindow? { isVisible ? item?.button?.window : nil }

    /// Affiche ou masque l'élément. Il n'est créé que s'il doit apparaître, puis masqué
    /// plutôt que retiré : mesuré sur macOS 27, AppKit laisse environ 390 blocs de mémoire
    /// à chaque retrait suivi d'une création, et dix fois moins à chaque masquage.
    func setVisible(_ visible: Bool, width: CGFloat) {
        guard visible != isVisible else {
            if visible {
                setLength(width)
            }
            return
        }
        isVisible = visible
        visibility = ItemVisibility()
        guard visible else {
            item?.isVisible = false
            return
        }
        if let item {
            item.length = width
            item.isVisible = true
        } else if createsItem {
            item = makeItem(width: width)
        }
        // On ne compte pas sur ce qu'AppKit a gardé du dessin précédent.
        view.needsDisplay = true
    }

    private func makeItem(width: CGFloat) -> NSStatusItem {
        let created = NSStatusBar.system.statusItem(withLength: width)
        // Le système mémorise la position choisie par l'utilisateur sous ce nom.
        created.autosaveName = autosaveName
        created.behavior = []
        created.isVisible = true
        created.menu = menu
        if let button = created.button {
            button.title = ""
            button.image = nil
            button.setAccessibilityLabel(label)
            view.frame = button.bounds
            view.autoresizingMask = [.width, .height]
            button.addSubview(view)
        }
        return created
    }

    /// La longueur n'est touchée que si elle change : chaque changement remet la barre en page.
    func setLength(_ width: CGFloat) {
        if let item, item.length != width {
            item.length = width
        }
    }
}

struct Counters {
    /// Déclenchements de la minuterie du processeur.
    var ticks = 0
    /// Notifications d'alimentation reçues.
    var batteryEvents = 0
    /// Arrêts des relevés parce que personne ne peut les voir.
    var suspensions = 0
    /// Plus long écart observé entre deux déclenchements, en secondes.
    var longestTickGap = 0.0
    var lastTickTime: Double?
}

/// Contrôleur de l'application : réglages, minuterie, notifications, éléments et menus.
@MainActor
public final class AppController: NSObject, NSApplicationDelegate, NSMenuDelegate, NSMenuItemValidation {
    let options: LaunchOptions
    let store: SettingsStore
    var settings: Settings
    var gate = ActivityGate()

    let cpuSource: CPUTickSource
    let batterySource: BatterySource
    var cpuMeter = CPUMeter()
    var coreMeter = CoreMeter()
    var coreTicks: [CPUTicks] = []
    var cpuModel: CPUDisplayModel
    var lastUsage: CPUUsage?
    var topology: CoreTopology?

    let cpuView = CPUStatusView(frame: .zero)
    let batteryView = BatteryStatusView(frame: .zero)
    let cpuElement: StatusElement
    let batteryElement: StatusElement
    let cpuDetail = DetailView()
    let batteryDetail = DetailView()
    var cpuMenu = NSMenu()
    var batteryMenu = NSMenu()
    var openMenu: NSMenu?
    /// Articles des menus d'apparence qui montrent un aperçu, et l'apparence qu'ils montrent.
    var previewItems: [(phase: BatteryState.Phase, item: NSMenuItem)] = []
    var previewedAppearances: BatteryAppearances?
    private(set) lazy var swatches = Dictionary(uniqueKeysWithValues: BatteryLevelColor.allCases.map { ($0, BatteryPreview.swatch($0)) })

    var timer: Timer?
    var timerInterval = 0
    var quickTimer: Timer?
    /// Date du dernier relevé du processeur, sur l'horloge qui avance pendant la veille.
    private var lastSampleTime: Double?
    /// Seconde lecture de l'état de la session, une seconde après une notification.
    private var confirmationTimer: Timer?
    /// Relecture espacée tant que la session est verrouillée.
    private var lockTimer: Timer?
    let powerNotifier = PowerSourceNotifier()
    var batteryState: BatteryState?
    var batteryDetails = BatteryDetails.empty
    var batteryPresent = false
    private var lastBatteryReadFailed = false

    var counters = Counters()
    /// Horloge qui cadence les passages complets par AppKit. L'essai accéléré la remplace
    /// par une horloge virtuelle, pour garder la même proportion qu'en production.
    var clock: () -> Double = SystemInfo.monotonicSeconds
    let launchTime = SystemInfo.monotonicSeconds()
    var signalSources: [DispatchSourceSignal] = []
    let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "local.pouls.Pouls", category: "diagnostic")
    var soak: SoakRun?
    var lifecycles: LifecycleRun?

    /// Dans l'essai accéléré, c'est l'essai qui déclenche les mises à jour : ni minuterie
    /// ni notifications.
    var isSelfDriven: Bool {
        if case .soak = options.mode { return false }
        return true
    }

    public convenience init(options: LaunchOptions) {
        self.init(options: options, store: nil, batterySource: nil)
    }

    /// `store` et `batterySource` remplacent ceux du mode de lancement, dans les tests.
    /// `inMenuBar` : faux pour ne créer aucun élément dans la barre.
    init(options: LaunchOptions, store givenStore: SettingsStore?, batterySource givenBattery: BatterySource?, inMenuBar: Bool = true) {
        self.options = options
        switch options.mode {
        case .normal, .help:
            store = givenStore ?? UserDefaults.standard
            cpuSource = HostCPUReader()
            batterySource = givenBattery ?? SystemBatterySource()
            cpuElement = StatusElement(autosaveName: "pouls.processeur", label: "Processeur", view: cpuView)
            batteryElement = StatusElement(autosaveName: "pouls.batterie", label: "Batterie", view: batteryView)
        case .diagnostic, .lifecycle:
            // Réglages par défaut en mémoire : ceux de l'utilisateur ne sont ni lus ni modifiés.
            store = givenStore ?? MemorySettingsStore()
            cpuSource = HostCPUReader()
            batterySource = givenBattery ?? SystemBatterySource()
            cpuElement = StatusElement(autosaveName: "pouls.essai.processeur", label: "Processeur", view: cpuView)
            batteryElement = StatusElement(autosaveName: "pouls.essai.batterie", label: "Batterie", view: batteryView)
        case .soak:
            store = givenStore ?? MemorySettingsStore()
            cpuSource = SyntheticCPUSource()
            batterySource = givenBattery ?? SyntheticBatterySource()
            cpuElement = StatusElement(autosaveName: "pouls.essai.processeur", label: "Processeur", view: cpuView)
            batteryElement = StatusElement(autosaveName: "pouls.essai.batterie", label: "Batterie", view: batteryView)
        }
        // Lecture seule : si une autre instance tourne déjà, celle-ci ne doit rien réécrire.
        settings = Settings(store: store)
        cpuModel = CPUDisplayModel(configuration: .init(
            style: settings.cpuStyle, showsPercent: settings.cpuShowsPercent, interval: settings.interval
        ))
        cpuElement.createsItem = inMenuBar
        batteryElement.createsItem = inMenuBar
        super.init()
        cpuView.spokenValue = { [weak self] in
            self?.lastUsage.map { Format.percent(Int(($0.busy * 100).rounded())) }
        }
        batteryView.spokenValue = { [weak self] in
            self?.batteryState.map(DetailRows.spoken) ?? "état inconnu"
        }
        powerNotifier.onChange = { [weak self] in
            self?.counters.batteryEvents += 1
            self?.refreshBattery()
        }
    }

    // MARK: - Démarrage

    public func applicationDidFinishLaunching(_ notification: Notification) {
        if options.mode == .normal, anotherInstanceIsRunning() {
            logger.notice("Pouls tourne déjà : cette instance s'arrête.")
            NSApp.terminate(nil)
            return
        }
        settings = Settings.migrating(store)
        buildMenus()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        adoptScreens()
        batteryState = batterySource.readState()
        batteryPresent = batteryState != nil
        applySettings()
        installSignalHandlers()

        switch options.mode {
        case .normal, .help:
            observeSystem()
        case .diagnostic:
            observeSystem()
            scheduleDiagnosticReport()
        case .soak(let iterations, let checkpoints):
            startSoak(iterations: iterations, checkpoints: checkpoints)
        case .lifecycle(let cycles):
            observeSystem()
            startLifecycles(count: cycles)
        }
    }

    /// Une seule instance à la fois : deux jeux d'éléments dans la barre n'auraient pas de
    /// sens. Un essai accéléré lancé depuis le même paquet compte aussi.
    private func anotherInstanceIsRunning() -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier else { return false }
        let own = ProcessInfo.processInfo.processIdentifier
        return NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
            .contains { $0.processIdentifier != own && !$0.isTerminated }
    }

    // MARK: - Réglages

    /// Met l'affichage en accord avec les réglages : éléments visibles, style, largeur,
    /// minuterie. Appelé au lancement et après chaque changement de réglage.
    func applySettings() {
        let visible = settings.visibleItems(batteryPresent: batteryPresent)
        cpuElement.setVisible(
            visible.cpu,
            width: CPUStatusView.width(style: settings.cpuStyle, showsPercent: settings.cpuShowsPercent)
        )
        batteryElement.setVisible(visible.battery, width: BatteryStatusView.width(for: batteryDisplayState()))
        if visible.cpu {
            configureCPUModel()
        }
        observeWindows()
        reconcileActivity()
        if cpuElement.isVisible {
            cpuView.show(cpuModel.state, now: clock())
        }
        showBattery()
        refreshPreviews()
    }

    private func configureCPUModel() {
        cpuModel.configure(.init(
            style: settings.cpuStyle,
            showsPercent: settings.cpuShowsPercent,
            interval: settings.interval
        ))
    }

    // MARK: - Activité

    /// Crée ou détruit la minuterie et la source de notifications selon ce qui est
    /// affiché et selon que quelqu'un peut le voir. C'est le seul endroit qui en décide ;
    /// sans changement, l'appel ne fait rien.
    func reconcileActivity() {
        guard isSelfDriven else { return }
        let displayed = settings.visibleItems(batteryPresent: batteryPresent)
        let measures = displayed.cpu && gate.isActive && !cpuElement.visibility.isHidden
        // La source reste active même sans batterie détectée, tant que l'élément est
        // demandé : une lecture ratée au lancement se rattrape à la notification suivante.
        let listens = settings.showBattery && gate.isActive && !batteryElement.visibility.isHidden

        if displayed.cpu ? (timer != nil && !measures) : (powerNotifier.isEnabled && !listens) {
            counters.suspensions += 1
        }

        if measures {
            if timer == nil || timerInterval != settings.interval {
                startTimer()
            }
        } else {
            stopTimer()
        }

        if listens != powerNotifier.isEnabled {
            powerNotifier.setEnabled(listens)
            if listens {
                // Rattrape ce qui a changé pendant la suspension.
                refreshBattery()
            }
        }
        reconcileLockTimer()
    }

    private func startTimer() {
        if timer == nil, let last = lastSampleTime {
            // Retour de suspension : ni le chiffre ni le graphique ne doivent mélanger la
            // charge d'avant avec celle de maintenant.
            let now = SystemInfo.continuousSeconds()
            cpuModel.resume(after: now - last)
            // Le vide est maintenant dans le graphique : si une autre suspension arrive avant
            // le premier relevé, il ne doit pas être compté une seconde fois.
            lastSampleTime = now
        }
        stopTimer()
        // Relevé de référence neuf : la première valeur portera sur le premier intervalle,
        // pas sur toute la durée de la suspension.
        cpuMeter.reset()
        if let ticks = cpuSource.readTotal() {
            _ = cpuMeter.ingest(ticks)
        }
        let interval = TimeInterval(settings.interval)
        // Premier relevé au bout d'une seconde au plus, pour ne pas laisser longtemps
        // une valeur périmée après un retour de veille.
        let created = Timer(
            fireAt: Date(timeIntervalSinceNow: min(interval, 1)),
            interval: interval,
            target: self,
            selector: #selector(timerFired(_:)),
            userInfo: nil,
            repeats: true
        )
        // Tolérance étroite pour ce premier relevé ; `timerFired` l'élargit ensuite.
        created.tolerance = 0.1
        // Mode « common » : la minuterie continue pendant qu'un menu est ouvert.
        RunLoop.main.add(created, forMode: .common)
        timer = created
        timerInterval = settings.interval
        counters.lastTickTime = nil
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        timerInterval = 0
    }

    @objc private func timerFired(_ timer: Timer) {
        counters.ticks += 1
        let now = SystemInfo.monotonicSeconds()
        if let last = counters.lastTickTime {
            counters.longestTickGap = max(counters.longestTickGap, now - last)
        } else {
            // Régime établi : le système peut regrouper ce réveil avec d'autres.
            timer.tolerance = timer.timeInterval * 0.25
        }
        counters.lastTickTime = now
        lastSampleTime = SystemInfo.continuousSeconds()
        sampleCPU()
        if openMenu === cpuMenu {
            sampleCores()
            refreshCPUDetail()
        }
    }

    /// Chemin de mise à jour du processeur : un appel Mach, un calcul, et un redessin
    /// seulement si l'état affiché change.
    func sampleCPU() {
        guard let ticks = cpuSource.readTotal(), let usage = cpuMeter.ingest(ticks) else { return }
        lastUsage = usage
        cpuView.show(cpuModel.ingest(usage), now: clock())
    }

    @discardableResult
    func sampleCores() -> Bool {
        guard cpuSource.readPerCore(into: &coreTicks) else { return false }
        return coreMeter.ingest(coreTicks)
    }

    // MARK: - Écrans

    @objc private func screensChanged(_ notification: Notification) {
        adoptScreens()
        observeWindows()
        reconcileActivity()
    }

    /// Avec plusieurs écrans, chacun peut montrer sa barre de menus, donc une réplique :
    /// tout changement passe alors par AppKit. L'élément batterie, qui change rarement,
    /// y passe toujours.
    private func adoptScreens() {
        cpuView.directUpdatesAllowed = NSScreen.screens.count == 1
    }

    // MARK: - Batterie

    func batteryDisplayState() -> BatteryDisplayState {
        BatteryDisplayState(state: batteryState, appearances: settings.battery)
    }

    func showBattery() {
        let state = batteryDisplayState()
        if batteryElement.isVisible {
            batteryElement.setLength(BatteryStatusView.width(for: state))
        }
        batteryView.show(state, now: clock())
    }

    /// Chemin de mise à jour de la batterie, déclenché par la notification d'IOKit.
    func refreshBattery() {
        let state = batterySource.readState()
        if state == nil, batteryState != nil, !lastBatteryReadFailed {
            // Une lecture ratée isolée ne prouve pas que la batterie a disparu : on garde
            // l'état connu, et on ne l'efface que si la lecture suivante échoue aussi. Sa
            // durée, elle, n'est plus sûre : elle redevient inconnue.
            lastBatteryReadFailed = true
            batteryState?.minutesToEmpty = nil
            batteryState?.minutesToFull = nil
            presentBattery()
            return
        }
        lastBatteryReadFailed = state == nil
        batteryState = state
        if state != nil, !batteryPresent {
            // La batterie vient d'être détectée : l'élément peut apparaître.
            batteryPresent = true
            applySettings()
            return
        }
        presentBattery()
    }

    /// La barre, et le menu s'il est ouvert, montrent toujours le même état.
    private func presentBattery() {
        showBattery()
        if openMenu === batteryMenu {
            refreshBatteryDetail()
        }
    }

    // MARK: - Suspension

    private func observeSystem() {
        let workspace = NSWorkspace.shared.notificationCenter
        for (name, selector) in [
            (NSWorkspace.screensDidSleepNotification, #selector(screensDidSleep(_:))),
            (NSWorkspace.screensDidWakeNotification, #selector(screensDidWake(_:))),
            (NSWorkspace.didWakeNotification, #selector(screensDidWake(_:))),
            (NSWorkspace.sessionDidResignActiveNotification, #selector(sessionDidResign(_:))),
            (NSWorkspace.sessionDidBecomeActiveNotification, #selector(sessionDidBecomeActive(_:))),
        ] {
            workspace.addObserver(self, selector: selector, name: name, object: nil)
        }
        // Verrouillage de la session. Ces deux noms ne sont pas documentés par Apple, et
        // n'importe quel programme peut publier la même notification : elle n'est donc pas
        // crue, elle déclenche seulement une lecture de l'état réel. Livraison immédiate,
        // sinon le système la retient tant que l'application n'est pas au premier plan,
        // ce que Pouls n'est jamais.
        for name in ["com.apple.screenIsLocked", "com.apple.screenIsUnlocked"] {
            DistributedNotificationCenter.default().addObserver(
                self, selector: #selector(sessionLockMayHaveChanged(_:)),
                name: Notification.Name(name), object: nil, suspensionBehavior: .deliverImmediately
            )
        }
        NotificationCenter.default.addObserver(self, selector: #selector(windowOcclusionChanged(_:)),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        observeWindows()
        reviewLock()
    }

    @objc private func screensDidSleep(_ notification: Notification) {
        updateGate { $0.screensAsleep = true }
    }

    @objc private func screensDidWake(_ notification: Notification) {
        updateGate { $0.screensAsleep = false }
        reviewLock()
    }

    @objc private func sessionDidResign(_ notification: Notification) {
        updateGate { $0.sessionInactive = true }
    }

    @objc private func sessionDidBecomeActive(_ notification: Notification) {
        updateGate { $0.sessionInactive = false }
        reviewLock()
    }

    @objc private func sessionLockMayHaveChanged(_ notification: Notification) {
        reviewLock()
    }

    /// Lit l'état réel du verrouillage, tout de suite puis une seconde plus tard : la
    /// notification peut précéder le changement d'état. Une confirmation déjà en attente est
    /// repoussée : elle doit suivre d'une seconde la dernière notification, pas la première.
    private func reviewLock() {
        readLock()
        if let confirmationTimer {
            confirmationTimer.fireDate = Date(timeIntervalSinceNow: 1)
            return
        }
        let created = Timer(timeInterval: 1, target: self, selector: #selector(confirmLock(_:)), userInfo: nil, repeats: false)
        created.tolerance = 0.2
        RunLoop.main.add(created, forMode: .common)
        confirmationTimer = created
    }

    @objc private func confirmLock(_ timer: Timer) {
        confirmationTimer = nil
        readLock()
    }

    private func readLock() {
        let locked = SystemInfo.sessionIsLocked()
        updateGate { $0.screenLocked = locked }
    }

    /// Filet de sécurité : session verrouillée et écran allumé, l'état est relu toutes les
    /// minutes. Une notification de déverrouillage perdue ne fige donc pas l'affichage.
    private func reconcileLockTimer() {
        let needed = gate.screenLocked && !gate.screensAsleep
        guard needed != (lockTimer != nil) else { return }
        lockTimer?.invalidate()
        lockTimer = nil
        if needed {
            let created = Timer(timeInterval: 60, target: self, selector: #selector(recheckLock(_:)), userInfo: nil, repeats: true)
            created.tolerance = 20
            RunLoop.main.add(created, forMode: .common)
            lockTimer = created
        }
    }

    @objc private func recheckLock(_ timer: Timer) {
        readLock()
    }

    /// Élément qu'on ne peut plus voir : écran éteint ou verrouillé, élément caché faute de
    /// place. L'état d'occlusion de l'application entière ne convient pas : mesuré sur
    /// macOS 27, il ne tient pas compte des fenêtres de la barre de menus. On lit donc
    /// celui de la fenêtre de chaque élément.
    @objc private func windowOcclusionChanged(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let element = [cpuElement, batteryElement].first(where: { $0.window === window })
        else { return }
        let wasHidden = element.visibility.isHidden
        observeWindows()
        if wasHidden, !element.visibility.isHidden {
            // Une fenêtre redevenue visible prouve que l'écran est allumé et la session au
            // premier plan : on ne dépend pas d'une notification de retour qui se perdrait.
            updateGate {
                $0.screensAsleep = false
                $0.sessionInactive = false
            }
        } else {
            reconcileActivity()
        }
        reviewLock()
    }

    private func observeWindows() {
        guard isSelfDriven else { return }
        let singleScreen = NSScreen.screens.count == 1
        for element in [cpuElement, batteryElement] {
            guard let window = element.window else { continue }
            element.visibility.observe(windowVisible: window.occlusionState.contains(.visible), singleScreen: singleScreen)
        }
    }

    func updateGate(_ change: (inout ActivityGate) -> Void) {
        change(&gate)
        reconcileActivity()
    }

    // MARK: - Signaux

    private func installSignalHandlers() {
        // SIGUSR1 : écrit les compteurs dans le journal du système, sans rien changer d'autre.
        handleSignal(SIGUSR1) { [weak self] in self?.logDiagnostics() }
        // SIGTERM et SIGINT : arrêt propre, comme « Quitter Pouls ».
        handleSignal(SIGTERM) { NSApp.terminate(nil) }
        handleSignal(SIGINT) { NSApp.terminate(nil) }
    }

    func handleSignal(_ number: Int32, _ action: @escaping @MainActor @Sendable () -> Void) {
        signal(number, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
        source.setEventHandler {
            MainActor.assumeIsolated {
                action()
            }
        }
        source.resume()
        signalSources.append(source)
    }
}
