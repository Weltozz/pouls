import AppKit
import PoulsCore
import ServiceManagement

extension AppController {
    static let diagnosticMenuIdentifier = NSUserInterfaceItemIdentifier("diagnostic")

    // MARK: - Construction

    /// Les deux menus sont construits une fois, au lancement. Seul leur contenu change,
    /// et seulement pendant qu'ils sont ouverts.
    func buildMenus() {
        cpuMenu = makeMenu(detail: cpuDetail)
        batteryMenu = makeMenu(detail: batteryDetail)
        refreshPreviews()
        cpuElement.menu = cpuMenu
        batteryElement.menu = batteryMenu
    }

    private func makeMenu(detail: DetailView) -> NSMenu {
        let menu = NSMenu()
        menu.delegate = self
        menu.minimumWidth = DetailView.width

        let detailItem = NSMenuItem()
        detailItem.view = detail
        menu.addItem(detailItem)
        menu.addItem(.separator())

        menu.addItem(submenu("Intervalle de mesure", items: [
            commandItem("1 seconde", .interval(1)),
            commandItem("2 secondes", .interval(2)),
            commandItem("5 secondes", .interval(5)),
            commandItem("10 secondes", .interval(10)),
        ]))
        menu.addItem(submenu("Affichage du processeur", items: [
            commandItem("Texte", .cpuStyle(.text)),
            commandItem("Barre", .cpuStyle(.bar)),
            commandItem("Graphique", .cpuStyle(.graph)),
            .separator(),
            commandItem("Pourcentage à côté", .cpuPercent),
        ]))
        menu.addItem(appearanceItem())
        menu.addItem(submenu("Éléments de la barre", items: [
            commandItem("Processeur", .showCPU),
            commandItem("Batterie", .showBattery),
        ]))
        menu.addItem(commandItem("Lancer à l\u{2019}ouverture de session", .launchAtLogin))
        menu.addItem(.separator())

        let diagnostic = NSMenu()
        diagnostic.identifier = Self.diagnosticMenuIdentifier
        diagnostic.delegate = self
        let diagnosticItem = NSMenuItem(title: "Diagnostic", action: nil, keyEquivalent: "")
        diagnosticItem.submenu = diagnostic
        menu.addItem(diagnosticItem)
        menu.addItem(.separator())

        menu.addItem(commandItem("Quitter Pouls", .quit, keyEquivalent: "q"))
        return menu
    }

    private func submenu(_ title: String, items: [NSMenuItem]) -> NSMenuItem {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    func commandItem(_ title: String, _ command: MenuCommand, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(commandChosen(_:)), keyEquivalent: keyEquivalent)
        item.target = self
        item.identifier = NSUserInterfaceItemIdentifier(command.identifier)
        return item
    }

    // MARK: - Commandes

    /// Appelé par AppKit juste avant d'afficher chaque article : coche et activation
    /// sont déduites des réglages à ce moment-là, jamais mémorisées dans le menu.
    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let identifier = menuItem.identifier?.rawValue,
              let command = MenuCommand(identifier: identifier)
        else { return true }
        switch command {
        case .quit:
            return true
        case .launchAtLogin:
            let status = SMAppService.mainApp.status
            menuItem.state = status == .enabled ? .on : (status == .requiresApproval ? .mixed : .off)
            // « notFound » est aussi la réponse du système pour une application qui n'a encore
            // jamais été enregistrée : l'article doit rester utilisable. Il n'est désactivé
            // que hors d'un paquet d'application, où le service n'a pas de sens.
            return Bundle.main.bundleURL.pathExtension == "app"
        default:
            guard let state = settings.state(of: command, batteryPresent: batteryPresent) else { return true }
            menuItem.state = state.isOn ? .on : .off
            return state.isEnabled
        }
    }

    @objc func commandChosen(_ sender: NSMenuItem) {
        guard let identifier = sender.identifier?.rawValue,
              let command = MenuCommand(identifier: identifier)
        else { return }
        switch command {
        case .quit:
            NSApp.terminate(nil)
        case .launchAtLogin:
            toggleLaunchAtLogin()
        default:
            if settings.apply(command, batteryPresent: batteryPresent) {
                settings.save(to: store)
                applySettings()
            }
        }
    }

    /// Le système est la seule source de vérité : on lui demande l'état, on ne le copie pas.
    private func toggleLaunchAtLogin() {
        let service = SMAppService.mainApp
        do {
            switch service.status {
            case .enabled, .requiresApproval:
                try service.unregister()
            default:
                try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Le lancement à l\u{2019}ouverture de session n\u{2019}a pas pu être modifié."
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
    }

    // MARK: - Ouverture et fermeture

    public func menuWillOpen(_ menu: NSMenu) {
        guard menu === cpuMenu || menu === batteryMenu else { return }
        // L'utilisateur est devant l'écran : aucune raison de rester suspendu.
        (menu === cpuMenu ? cpuElement : batteryElement).visibility.wasClicked()
        updateGate { $0.userIsPresent() }
        openMenu = menu
        if !batteryPresent, settings.showCPU {
            // Sans batterie détectée, l'article « Batterie » est inactif : on la recherche ici,
            // car aucune notification n'arrive quand l'élément est masqué. Si le processeur
            // n'est affiché qu'en secours, la trouver masquerait l'élément cliqué : on attend
            // alors la notification, qui est écoutée dans ce cas.
            refreshBattery()
        }
        if menu === cpuMenu {
            if topology == nil {
                topology = CoreTopology.readFromSystem(coreCount: SystemInfo.logicalCoreCount)
            }
            // Relevé de référence par cœur, puis une première mesure après une demi-seconde.
            coreMeter.reset()
            sampleCores()
            refreshCPUDetail()
            quickTimer?.invalidate()
            let quick = Timer(timeInterval: 0.5, target: self, selector: #selector(quickSample(_:)), userInfo: nil, repeats: false)
            quick.tolerance = 0.1
            RunLoop.main.add(quick, forMode: .common)
            quickTimer = quick
        } else {
            // Cycles, capacité et adaptateur : lus ici, et seulement ici.
            batteryDetails = batterySource.readDetails()
            refreshBattery()
            refreshBatteryDetail()
        }
    }

    public func menuDidClose(_ menu: NSMenu) {
        guard menu === openMenu else { return }
        openMenu = nil
        quickTimer?.invalidate()
        quickTimer = nil
        coreMeter.reset()
    }

    @objc private func quickSample(_ timer: Timer) {
        quickTimer = nil
        guard openMenu === cpuMenu else { return }
        sampleCores()
        refreshCPUDetail()
    }

    /// Les sous-menus d'apparence et de diagnostic ne sont remplis que lorsqu'on les déroule.
    public func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu.identifier == Self.diagnosticMenuIdentifier else {
            fillAppearanceMenu(menu)
            return
        }
        let lines = diagnosticLines()
        while menu.items.count > lines.count {
            menu.removeItem(at: menu.items.count - 1)
        }
        while menu.items.count < lines.count {
            menu.addItem(NSMenuItem(title: "", action: nil, keyEquivalent: ""))
        }
        for (item, line) in zip(menu.items, lines) {
            item.title = line
        }
    }

    // MARK: - Contenu

    func refreshCPUDetail() {
        cpuDetail.rows = DetailRows.cpu(
            usage: lastUsage,
            cores: coreMeter.usages.map(\.busy),
            coreCount: max(coreTicks.count, coreMeter.usages.count),
            topology: topology ?? .unknown,
            load: SystemInfo.loadAverages(),
            uptimeSeconds: SystemInfo.uptimeSeconds()
        )
    }

    func refreshBatteryDetail() {
        batteryDetail.rows = DetailRows.battery(state: batteryState, details: batteryDetails)
    }
}
