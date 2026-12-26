import Foundation

/// Stockage des réglages. `UserDefaults` en production, un dictionnaire dans les tests
/// et l'essai accéléré (qui ne doivent pas toucher aux réglages de l'utilisateur).
public protocol SettingsStore: AnyObject {
    func object(forKey defaultName: String) -> Any?
    func set(_ value: Any?, forKey defaultName: String)
}

extension UserDefaults: SettingsStore {}

public final class MemorySettingsStore: SettingsStore {
    public private(set) var values: [String: Any]

    public init(values: [String: Any] = [:]) {
        self.values = values
    }

    public func object(forKey defaultName: String) -> Any? {
        values[defaultName]
    }

    public func set(_ value: Any?, forKey defaultName: String) {
        values[defaultName] = value
    }
}

/// Réglages de l'utilisateur. Le lancement à l'ouverture de session n'y figure pas :
/// son état appartient au système (`SMAppService`), qui reste la seule source de vérité.
public struct Settings: Equatable, Sendable {
    public static let allowedIntervals = [1, 2, 5, 10]

    /// Intervalle de mesure du processeur, en secondes.
    public var interval: Int
    public var cpuStyle: CPUStyle
    /// Pourcentage écrit à côté de la barre ou du graphique.
    public var cpuShowsPercent: Bool
    public var showCPU: Bool
    public var showBattery: Bool
    /// Apparence de l'élément batterie dans chacun de ses quatre états.
    public var battery: BatteryAppearances

    public static let `default` = Settings(
        interval: 2,
        cpuStyle: .graph,
        cpuShowsPercent: false,
        showCPU: true,
        showBattery: true
    )

    public init(interval: Int, cpuStyle: CPUStyle, cpuShowsPercent: Bool, showCPU: Bool, showBattery: Bool,
                battery: BatteryAppearances = .standard) {
        self.interval = interval
        self.cpuStyle = cpuStyle
        self.cpuShowsPercent = cpuShowsPercent
        self.showCPU = showCPU
        self.showBattery = showBattery
        self.battery = battery
        sanitize()
    }

    enum Key {
        static let interval = "intervalle"
        static let cpuStyle = "styleProcesseur"
        static let cpuShowsPercent = "pourcentageProcesseur"
        static let showCPU = "afficherProcesseur"
        static let showBattery = "afficherBatterie"
    }

    /// Lit les réglages. Toute valeur absente, d'un autre type ou hors limites est
    /// remplacée par la valeur par défaut : le fichier de préférences n'est jamais cru sur parole.
    public init(store: SettingsStore) {
        let fallback = Settings.default
        let storedInterval = store.object(forKey: Key.interval) as? Int
        let storedStyle = (store.object(forKey: Key.cpuStyle) as? String).flatMap(CPUStyle.init(rawValue:))
        func flag(_ key: String, _ defaultValue: Bool) -> Bool {
            store.object(forKey: key) as? Bool ?? defaultValue
        }
        self.init(
            interval: storedInterval.flatMap { Settings.allowedIntervals.contains($0) ? $0 : nil } ?? fallback.interval,
            cpuStyle: storedStyle ?? fallback.cpuStyle,
            cpuShowsPercent: flag(Key.cpuShowsPercent, fallback.cpuShowsPercent),
            showCPU: flag(Key.showCPU, fallback.showCPU),
            showBattery: flag(Key.showBattery, fallback.showBattery),
            battery: BatteryAppearances(store: store)
        )
    }

    /// Lit les réglages et, s'ils viennent de la première version, les réécrit une fois pour
    /// toutes sous leur forme actuelle.
    public static func migrating(_ store: SettingsStore) -> Settings {
        let settings = Settings(store: store)
        if BatteryAppearances.hasLegacyValues(in: store) {
            settings.save(to: store)
        }
        return settings
    }

    public func save(to store: SettingsStore) {
        store.set(interval, forKey: Key.interval)
        store.set(cpuStyle.rawValue, forKey: Key.cpuStyle)
        store.set(cpuShowsPercent, forKey: Key.cpuShowsPercent)
        store.set(showCPU, forKey: Key.showCPU)
        store.set(showBattery, forKey: Key.showBattery)
        battery.save(to: store)
    }

    /// Garantit qu'il reste toujours quelque chose à l'écran, donc un menu pour revenir en
    /// arrière. `BatteryAppearances` s'en charge pour chaque état de la batterie.
    public mutating func sanitize() {
        if !Settings.allowedIntervals.contains(interval) {
            interval = 2
        }
        if !showCPU && !showBattery {
            showCPU = true
        }
    }

    /// Éléments réellement affichés. Sans batterie (Mac de bureau), l'élément processeur
    /// reste affiché quel que soit le réglage.
    public func visibleItems(batteryPresent: Bool) -> (cpu: Bool, battery: Bool) {
        let battery = showBattery && batteryPresent
        return (cpu: showCPU || !battery, battery: battery)
    }
}

/// Commandes des menus de réglages. Chaque article de menu porte l'identifiant d'une commande.
public enum MenuCommand: Equatable, Sendable {
    case interval(Int)
    case cpuStyle(CPUStyle)
    case cpuPercent
    case batteryText(BatteryState.Phase, BatteryText)
    case batteryCell(BatteryState.Phase)
    case batterySymbol(BatteryState.Phase, BatterySymbol)
    case batteryLevelColor(BatteryState.Phase, BatteryLevelColor)
    case resetBatteryAppearance
    case showCPU
    case showBattery
    case launchAtLogin
    case quit

    public var identifier: String {
        switch self {
        case .interval(let seconds): return "intervalle.\(seconds)"
        case .cpuStyle(let style): return "style.\(style.rawValue)"
        case .cpuPercent: return "processeur.pourcentage"
        case .batteryText(let phase, let text): return "batterie.\(phase.key).texte.\(text.rawValue)"
        case .batteryCell(let phase): return "batterie.\(phase.key).pile"
        case .batterySymbol(let phase, let symbol): return "batterie.\(phase.key).symbole.\(symbol.rawValue)"
        case .batteryLevelColor(let phase, let color): return "batterie.\(phase.key).couleur.\(color.rawValue)"
        case .resetBatteryAppearance: return "batterie.origine"
        case .showCPU: return "afficher.processeur"
        case .showBattery: return "afficher.batterie"
        case .launchAtLogin: return "session"
        case .quit: return "quitter"
        }
    }

    public init?(identifier: String) {
        let fixed: [MenuCommand] = [
            .cpuPercent, .resetBatteryAppearance,
            .showCPU, .showBattery, .launchAtLogin, .quit,
        ]
        if let match = fixed.first(where: { $0.identifier == identifier }) {
            self = match
            return
        }
        let parts = identifier.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        switch (parts.first, parts.count) {
        case ("intervalle", 2):
            guard let seconds = Int(parts[1]), Settings.allowedIntervals.contains(seconds) else { return nil }
            self = .interval(seconds)
        case ("style", 2):
            guard let style = CPUStyle(rawValue: parts[1]) else { return nil }
            self = .cpuStyle(style)
        case ("batterie", 3...4):
            guard let phase = BatteryState.Phase(key: parts[1]),
                  let command = Self.battery(phase, field: parts[2], value: parts.count == 4 ? parts[3] : nil)
            else { return nil }
            self = command
        default:
            return nil
        }
    }

    private static func battery(_ phase: BatteryState.Phase, field: String, value: String?) -> MenuCommand? {
        switch (field, value) {
        case ("pile", nil):
            return .batteryCell(phase)
        case ("texte", let value?):
            guard let text = BatteryText(rawValue: value), BatteryText.choices(for: phase).contains(text) else { return nil }
            return .batteryText(phase, text)
        case ("symbole", let value?):
            return BatterySymbol(rawValue: value).map { .batterySymbol(phase, $0) }
        case ("couleur", let value?):
            return BatteryLevelColor(rawValue: value).map { .batteryLevelColor(phase, $0) }
        default:
            return nil
        }
    }
}

extension Settings {
    /// État d'un article de menu : coché ou non, cliquable ou non.
    public struct ItemState: Equatable, Sendable {
        public var isOn: Bool
        public var isEnabled: Bool

        public init(isOn: Bool, isEnabled: Bool) {
            self.isOn = isOn
            self.isEnabled = isEnabled
        }
    }

    /// `nil` pour les commandes qui ne dépendent pas des réglages (session, quitter).
    /// Un article qui retirerait le dernier élément visible est désactivé.
    public func state(of command: MenuCommand, batteryPresent: Bool = true) -> ItemState? {
        let visible = visibleItems(batteryPresent: batteryPresent)
        switch command {
        case .interval(let seconds):
            return ItemState(isOn: interval == seconds, isEnabled: true)
        case .cpuStyle(let style):
            return ItemState(isOn: cpuStyle == style, isEnabled: true)
        case .cpuPercent:
            // En style texte le pourcentage est déjà l'affichage : l'option n'a pas de sens.
            return ItemState(isOn: cpuStyle == .text || cpuShowsPercent, isEnabled: cpuStyle != .text)
        case .batteryText(let phase, let text):
            var next = battery[phase]
            next.text = text
            return ItemState(isOn: battery[phase].text == text,
                             isEnabled: !next.isEmpty && BatteryText.choices(for: phase).contains(text))
        case .batteryCell(let phase):
            var next = battery[phase]
            next.showsCell.toggle()
            return ItemState(isOn: battery[phase].showsCell, isEnabled: !next.isEmpty)
        case .batterySymbol(let phase, let symbol):
            var next = battery[phase]
            next.symbol = symbol
            return ItemState(isOn: battery[phase].symbol == symbol, isEnabled: !next.isEmpty)
        case .batteryLevelColor(let phase, let color):
            // Sans pile, il n'y a pas de niveau à colorer.
            return ItemState(isOn: battery[phase].levelColor == color, isEnabled: battery[phase].showsCell)
        case .resetBatteryAppearance:
            return ItemState(isOn: false, isEnabled: battery != .standard)
        case .showCPU:
            return ItemState(isOn: visible.cpu, isEnabled: !(visible.cpu && !visible.battery))
        case .showBattery:
            return ItemState(isOn: visible.battery, isEnabled: batteryPresent && !(visible.battery && !visible.cpu))
        case .launchAtLogin, .quit:
            return nil
        }
    }

    /// Applique une commande. Renvoie vrai si les réglages ont changé.
    /// Une commande désactivée est ignorée, même si elle arrive quand même.
    @discardableResult
    public mutating func apply(_ command: MenuCommand, batteryPresent: Bool = true) -> Bool {
        guard let state = state(of: command, batteryPresent: batteryPresent), state.isEnabled else { return false }
        let before = self
        switch command {
        case .interval(let seconds): interval = seconds
        case .cpuStyle(let style): cpuStyle = style
        case .cpuPercent: cpuShowsPercent.toggle()
        case .batteryText(let phase, let text): battery[phase].text = text
        case .batteryCell(let phase): battery[phase].showsCell.toggle()
        case .batterySymbol(let phase, let symbol): battery[phase].symbol = symbol
        case .batteryLevelColor(let phase, let color): battery[phase].levelColor = color
        case .resetBatteryAppearance: battery = .standard
        case .showCPU: showCPU = !state.isOn
        case .showBattery: showBattery = !state.isOn
        case .launchAtLogin, .quit: break
        }
        sanitize()
        return self != before
    }
}

/// Raisons de suspendre toutes les mises à jour. Tant qu'une seule est vraie, la minuterie
/// n'existe pas et la source de notifications de la batterie est retirée.
public struct ActivityGate: Equatable, Sendable {
    public var screensAsleep = false
    /// Autre session au premier plan (permutation rapide d'utilisateur).
    public var sessionInactive = false
    public var screenLocked = false

    public init() {}

    public var isActive: Bool {
        !(screensAsleep || sessionInactive || screenLocked)
    }

    /// L'utilisateur vient d'ouvrir un menu : il est forcément devant l'écran. On efface
    /// les raisons qui auraient pu rester bloquées si une notification de retour s'était perdue.
    public mutating func userIsPresent() {
        self = ActivityGate()
    }
}

/// Visibilité d'un élément de la barre, d'après l'occlusion de sa fenêtre. Suivie élément
/// par élément : quand la place manque, le système peut en cacher un et laisser l'autre.
public struct ItemVisibility: Equatable, Sendable {
    /// L'occlusion ne compte qu'après avoir vu la fenêtre visible au moins une fois. Une
    /// fenêtre neuve ne l'est pas encore, et si le système ne la signalait jamais comme
    /// visible, l'élément resterait figé pour toujours.
    public private(set) var hasBeenVisible = false
    public private(set) var isHidden = false

    public init() {}

    /// `singleScreen` : avec plusieurs écrans, une réplique de l'élément peut rester visible
    /// sur l'un alors que sa fenêtre est cachée sur l'autre. On ne suspend alors pas.
    public mutating func observe(windowVisible: Bool, singleScreen: Bool) {
        if windowVisible {
            hasBeenVisible = true
        }
        isHidden = !windowVisible && hasBeenVisible && singleScreen
    }

    /// L'utilisateur vient de cliquer sur l'élément.
    public mutating func wasClicked() {
        isHidden = false
    }
}
