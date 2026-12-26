import AppKit
import PoulsCore
import ServiceManagement

extension AppController {
    /// Version du paquet, numéro de compilation, révision Git et identifiant.
    static var versionText: String {
        func value(_ key: String) -> String {
            Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "?"
        }
        guard let identifier = Bundle.main.bundleIdentifier else { return "hors paquet" }
        return "\(value("CFBundleShortVersionString")) (\(value("CFBundleVersion")), \(value("PoulsRevision"))), \(identifier)"
    }

    /// Compteurs internes : ils permettent de vérifier la sobriété sans outil externe.
    /// Affichés dans le sous-menu « Diagnostic », et écrits dans le journal sur SIGUSR1.
    func diagnosticLines() -> [String] {
        let uptime = Int(SystemInfo.monotonicSeconds() - launchTime)
        var lines = [
            "Pouls \(Self.versionText)",
            "Bac à sable : \(SystemInfo.isSandboxed ? "actif" : "inactif")",
            "Lancé depuis \(Format.duration(seconds: uptime))",
            "Réglages : intervalle \(settings.interval)\(Format.space)s, style \(settings.cpuStyle.rawValue)",
            "Relevés du processeur : \(Format.integer(counters.ticks))",
            "Redessins du processeur : \(Format.integer(cpuView.redrawsRequested)) (évités : \(Format.integer(cpuView.redrawsAvoided)))",
            "Mises à jour directes : \(Format.integer(cpuView.directUpdates)), passages complets : \(Format.integer(cpuView.completeUpdates))",
            "Élément batterie : \(batteryDescription)",
            "Notifications de la batterie : \(Format.integer(counters.batteryEvents))",
            "Redessins de la batterie : \(Format.integer(batteryView.redrawsRequested)) (évités : \(Format.integer(batteryView.redrawsAvoided)))",
            "Redessins dus à l\u{2019}apparence, à l\u{2019}échelle ou à la taille : \(Format.integer(cpuView.supportUpdates + batteryView.supportUpdates))",
            "Exécutions du dessin, répliques du système comprises : \(Format.integer(cpuView.drawCount + batteryView.drawCount))",
            "Suspensions : \(Format.integer(counters.suspensions))",
            "Plus long écart entre deux relevés : \(Format.decimal(counters.longestTickGap, decimals: 2))\(Format.space)s",
        ]
        let memory = MemoryReading.now()
        lines.append("Mémoire : \(Format.megabytes(bytes: memory.footprint)), \(Format.integer(Int(memory.heapBlocks))) blocs, \(Format.integer(memory.ports)) ports")
        return lines
    }

    /// Masqué, l'élément n'est plus suivi : son dernier état ne dirait plus rien de vrai.
    var batteryDescription: String {
        guard batteryPresent else { return "aucune batterie" }
        guard batteryElement.isVisible else { return "masqué" }
        return Self.describe(batteryDisplayState(), phase: batteryState?.phase)
    }

    /// Ce que l'élément batterie montre : « En pause : symbole pause, 80%, pile, niveau 27
    /// sur 34 (automatique), prise ».
    static func describe(_ display: BatteryDisplayState, phase: BatteryState.Phase?) -> String {
        var parts: [String] = []
        switch display.lead {
        case .time(let minutes): parts.append(Format.clock(minutes: minutes))
        case .pause: parts.append("symbole pause")
        case nil: break
        }
        if let percent = display.percent { parts.append(Format.tightPercent(percent)) }
        if display.showsCell {
            parts.append("pile, niveau \(display.fillLevel) sur \(GlyphMetrics.batteryFillLevels) (\(display.levelColor.rawValue))")
        }
        if display.symbol != .nothing { parts.append(display.symbol.title.lowercased()) }
        return "\(phase?.title ?? "État inconnu") : \(parts.joined(separator: ", "))"
    }

    func logDiagnostics() {
        let state = "actif=\(gate.isActive) veille=\(gate.screensAsleep) session_inactive=\(gate.sessionInactive) "
            + "verrou=\(gate.screenLocked) "
            + "processeur_vu=\(cpuElement.visibility.hasBeenVisible) processeur_cache=\(cpuElement.visibility.isHidden) "
            + "batterie_vue=\(batteryElement.visibility.hasBeenVisible) batterie_cachee=\(batteryElement.visibility.isHidden) "
            + "minuterie=\(timer != nil) notifications=\(powerNotifier.isEnabled) "
            + "processeur_x=\(Int(cpuElement.window?.frame.minX ?? -1)) batterie_x=\(Int(batteryElement.window?.frame.minX ?? -1))"
        let text = (diagnosticLines() + [state]).joined(separator: " | ")
        logger.notice("\(text, privacy: .public)")
    }

    // MARK: - Option --diagnostic

    /// Laisse à l'application le temps de créer ses éléments et de prendre deux relevés,
    /// puis écrit le rapport et quitte.
    func scheduleDiagnosticReport() {
        setlinebuf(stdout)
        let timer = Timer(timeInterval: 2.6, target: self, selector: #selector(writeDiagnosticReport(_:)), userInfo: nil, repeats: false)
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func writeDiagnosticReport(_ timer: Timer) {
        var lines: [String] = []
        lines.append("Pouls \(Self.versionText) : diagnostic")
        lines.append("bac à sable : \(SystemInfo.isSandboxed ? "actif" : "inactif")")

        // Processeur.
        if let usage = lastUsage {
            lines.append("processeur : occupé \(Format.percent(fraction: usage.busy)), utilisateur \(Format.percent(fraction: usage.user)), "
                + "système \(Format.percent(fraction: usage.system)), inactif \(Format.percent(fraction: usage.idle))")
        } else {
            lines.append("processeur : aucune mesure (host_statistics a échoué)")
        }
        var perCore: [CPUTicks] = []
        let coresOK = cpuSource.readPerCore(into: &perCore)
        lines.append("détail par cœur : \(coresOK ? "\(perCore.count) cœurs" : "échec de host_processor_info")")
        let resolved = CoreTopology.readFromSystem(coreCount: perCore.count)
        if resolved.groups.isEmpty {
            lines.append("topologie : inconnue (barres sans distinction)")
        } else {
            lines.append("topologie : " + resolved.groups.map { "\($0.cores.count) \($0.name) \($0.cores)" }.joined(separator: ", "))
        }
        if let load = SystemInfo.loadAverages() {
            lines.append("charge moyenne : \(Format.loadAverages(load.one, load.five, load.fifteen))")
        }
        lines.append("allumé depuis : \(Format.duration(seconds: SystemInfo.uptimeSeconds()))")

        // Batterie.
        if let state = batterySource.readState() {
            lines.append("batterie : \(Format.percent(state.percent)), phase \(state.phase), "
                + "temps restant \(state.minutesRemaining.map { Format.hoursMinutes(minutes: $0) } ?? "inconnu")")
            lines.append("affichage, \(Self.describe(batteryDisplayState(), phase: batteryState?.phase))")
        } else {
            lines.append("batterie : aucune batterie lue")
        }
        let details = batterySource.readDetails()
        lines.append("détails : cycles \(details.cycleCount.map(String.init) ?? "indisponible"), "
            + "capacité d'origine \(details.designCapacity.map(String.init) ?? "indisponible") mAh, "
            + "capacité actuelle \(details.maximumCapacity.map(String.init) ?? "indisponible") mAh "
            + "(\(details.maximumCapacityPercent.map { "\($0) %" } ?? "indisponible")), "
            + "température \(details.temperature.map { "\(Format.decimal($0, decimals: 1)) °C" } ?? "indisponible"), "
            + "adaptateur \(details.adapterWatts.map { "\($0) W" } ?? "non branché ou inconnu")")
        lines.append("notifications d'alimentation : \(powerNotifier.isEnabled ? "source installée" : "source absente")"
            + ", reçues : \(counters.batteryEvents)")

        // Lancement à l'ouverture de session : lecture seule.
        let status: String
        switch SMAppService.mainApp.status {
        case .enabled: status = "activé"
        case .notRegistered: status = "désactivé"
        case .requiresApproval: status = "en attente d'approbation"
        case .notFound: status = "désactivé (jamais enregistré)"
        @unknown default: status = "inconnu"
        }
        lines.append("lancement à l'ouverture de session : \(status)")

        // Éléments de la barre.
        lines.append("suspendu : \(gate.isActive ? "non" : "oui"), session verrouillée : \(SystemInfo.sessionIsLocked() ? "oui" : "non")")
        for (name, element) in [("processeur", cpuElement), ("batterie", batteryElement)] {
            guard element.isVisible, let item = element.item, let button = item.button else {
                lines.append("élément \(name) : masqué")
                continue
            }
            let window = button.window
            let frame = window?.frame ?? .zero
            let screen = window?.screen
            let dark = button.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            lines.append("élément \(name) : longueur \(Format.decimal(item.length, decimals: 1)) pt, "
                + "bouton \(Int(button.bounds.width))x\(Int(button.bounds.height)) pt, "
                + "fenêtre x=\(Int(frame.minX)) y=\(Int(frame.minY)) l=\(Int(frame.width)) h=\(Int(frame.height)), "
                + "écran \(screen.map { "\(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "aucun"), "
                + "fenêtre visible \(window?.occlusionState.contains(.visible) == true ? "oui" : "non"), "
                + "apparence \(dark ? "sombre" : "claire"), échelle \(element.view.pixelScale), "
                + "dessins \(element.view.drawCount)")
            if let screen, let area = screen.auxiliaryTopRightArea {
                lines.append("  zone libre à droite de l'encoche : x de \(Int(area.minX)) à \(Int(area.maxX))")
            }
        }
        lines.append("relevés \(counters.ticks), redessins du processeur demandés \(cpuView.redrawsRequested), évités \(cpuView.redrawsAvoided)")
        if let footprint = SystemInfo.physicalFootprint() {
            lines.append("mémoire : \(Format.megabytes(bytes: footprint))")
        }
        print(lines.joined(separator: "\n"))
        NSApp.terminate(nil)
    }
}
