/// Texte de l'élément batterie.
public enum BatteryText: String, CaseIterable, Sendable {
    /// Durée au-dessus, pourcentage en dessous.
    case timeAndPercent = "duree-pourcentage"
    /// Symbole pause au-dessus, pourcentage en dessous.
    case pauseAndPercent = "pause-pourcentage"
    case percent = "pourcentage"
    case time = "duree"
    case nothing = "aucun"

    /// Textes possibles dans un état. La durée n'existe que si la batterie se vide ou se
    /// charge ; le symbole pause, que si la charge est en pause.
    public static func choices(for phase: BatteryState.Phase) -> [BatteryText] {
        switch phase {
        case .charging, .discharging: [.timeAndPercent, .percent, .time, .nothing]
        case .pluggedNotCharging: [.pauseAndPercent, .percent, .nothing]
        case .charged: [.percent, .nothing]
        }
    }
}

/// Symbole posé sur la pile.
public enum BatterySymbol: String, CaseIterable, Sendable {
    case bolt = "eclair"
    case plug = "prise"
    case nothing = "aucun"
}

/// Couleur du niveau de la pile.
public enum BatteryLevelColor: String, CaseIterable, Sendable {
    /// Celle du texte.
    case automatic = "automatique"
    case green = "vert"
    case blue = "bleu"
    case yellow = "jaune"
    case orange = "orange"
    case red = "rouge"
    case pink = "rose"
}

/// Apparence de l'élément batterie dans un état.
public struct BatteryAppearance: Equatable, Sendable {
    public var text: BatteryText
    public var showsCell: Bool
    public var symbol: BatterySymbol
    public var levelColor: BatteryLevelColor

    public init(text: BatteryText, showsCell: Bool, symbol: BatterySymbol, levelColor: BatteryLevelColor) {
        self.text = text
        self.showsCell = showsCell
        self.symbol = symbol
        self.levelColor = levelColor
    }

    /// Apparence par défaut : vert en charge, couleur du texte ailleurs.
    public static func standard(for phase: BatteryState.Phase) -> BatteryAppearance {
        switch phase {
        case .charging: BatteryAppearance(text: .timeAndPercent, showsCell: true, symbol: .bolt, levelColor: .green)
        case .discharging: BatteryAppearance(text: .timeAndPercent, showsCell: true, symbol: .nothing, levelColor: .automatic)
        case .pluggedNotCharging: BatteryAppearance(text: .pauseAndPercent, showsCell: true, symbol: .plug, levelColor: .automatic)
        case .charged: BatteryAppearance(text: .percent, showsCell: true, symbol: .plug, levelColor: .automatic)
        }
    }

    /// Vrai s'il ne resterait rien à l'écran, donc plus de menu où cliquer.
    public var isEmpty: Bool {
        text == .nothing && !showsCell && symbol == .nothing
    }

    /// Même apparence, ramenée à ce qui a un sens dans cet état.
    public func sanitized(for phase: BatteryState.Phase) -> BatteryAppearance {
        var result = self
        if !BatteryText.choices(for: phase).contains(text) {
            result.text = Self.standard(for: phase).text
        }
        if result.isEmpty {
            result.showsCell = true
        }
        return result
    }
}

/// Une apparence par état. Aucune ne peut être vide ni demander un texte qui n'a pas de
/// sens : toute écriture passe par `sanitized(for:)`.
public struct BatteryAppearances: Equatable, Sendable {
    private var charging = BatteryAppearance.standard(for: .charging)
    private var discharging = BatteryAppearance.standard(for: .discharging)
    private var paused = BatteryAppearance.standard(for: .pluggedNotCharging)
    private var charged = BatteryAppearance.standard(for: .charged)

    public init() {}

    public static let standard = BatteryAppearances()

    public subscript(phase: BatteryState.Phase) -> BatteryAppearance {
        get {
            switch phase {
            case .charging: charging
            case .discharging: discharging
            case .pluggedNotCharging: paused
            case .charged: charged
            }
        }
        set {
            let accepted = newValue.sanitized(for: phase)
            switch phase {
            case .charging: charging = accepted
            case .discharging: discharging = accepted
            case .pluggedNotCharging: paused = accepted
            case .charged: charged = accepted
            }
        }
    }
}

// MARK: - Préférences

extension BatteryState.Phase {
    /// Nom de l'état dans les clés de préférences et les identifiants de menu.
    public var key: String {
        switch self {
        case .charging: "EnCharge"
        case .discharging: "SurBatterie"
        case .pluggedNotCharging: "EnPause"
        case .charged: "Rechargee"
        }
    }

    public init?(key: String) {
        guard let match = Self.allCases.first(where: { $0.key == key }) else { return nil }
        self = match
    }
}

extension BatteryAppearances {
    /// Par exemple « batterieEnChargeTexte ».
    enum Field: String, CaseIterable {
        case text = "Texte"
        case cell = "Pile"
        case symbol = "Symbole"
        case levelColor = "Couleur"

        func key(_ phase: BatteryState.Phase) -> String {
            "batterie\(phase.key)\(rawValue)"
        }
    }

    /// Clés de la première version : trois cases à cocher, communes à tous les états.
    enum LegacyKey: String, CaseIterable {
        case icon = "batterieIcone"
        case percent = "batteriePourcentage"
        case time = "batterieTemps"
    }

    /// Lit chaque valeur séparément. Une valeur absente, d'un autre type, inconnue ou sans
    /// sens dans son état est remplacée : par l'équivalent des anciens réglages s'il y en a,
    /// sinon par la valeur d'origine.
    init(store: SettingsStore) {
        self.init()
        let base = Self.migrated(from: store) ?? .standard
        for phase in BatteryState.Phase.allCases {
            let fallback = base[phase]
            func string(_ field: Field) -> String? {
                store.object(forKey: field.key(phase)) as? String
            }
            let storedText = string(.text).flatMap(BatteryText.init(rawValue:))
            self[phase] = BatteryAppearance(
                text: storedText.flatMap { BatteryText.choices(for: phase).contains($0) ? $0 : nil } ?? fallback.text,
                showsCell: store.object(forKey: Field.cell.key(phase)) as? Bool ?? fallback.showsCell,
                symbol: string(.symbol).flatMap(BatterySymbol.init(rawValue:)) ?? fallback.symbol,
                levelColor: string(.levelColor).flatMap(BatteryLevelColor.init(rawValue:)) ?? fallback.levelColor
            )
        }
    }

    /// Écrit tout, et retire les anciennes clés : elles sont désormais traduites.
    func save(to store: SettingsStore) {
        for phase in BatteryState.Phase.allCases {
            let appearance = self[phase]
            store.set(appearance.text.rawValue, forKey: Field.text.key(phase))
            store.set(appearance.showsCell, forKey: Field.cell.key(phase))
            store.set(appearance.symbol.rawValue, forKey: Field.symbol.key(phase))
            store.set(appearance.levelColor.rawValue, forKey: Field.levelColor.key(phase))
        }
        for key in LegacyKey.allCases {
            store.set(nil, forKey: key.rawValue)
        }
    }

    static func hasLegacyValues(in store: SettingsStore) -> Bool {
        LegacyKey.allCases.contains { store.object(forKey: $0.rawValue) != nil }
    }

    /// Traduit les trois anciennes cases. `nil` si aucune n'est enregistrée.
    private static func migrated(from store: SettingsStore) -> BatteryAppearances? {
        guard hasLegacyValues(in: store) else { return nil }
        func flag(_ key: LegacyKey) -> Bool {
            store.object(forKey: key.rawValue) as? Bool ?? true
        }
        let (icon, percent, time) = (flag(.icon), flag(.percent), flag(.time))
        var result = BatteryAppearances()
        for phase in BatteryState.Phase.allCases {
            var appearance = BatteryAppearance.standard(for: phase)
            let hasTime = BatteryText.choices(for: phase).contains(.time)
            switch (percent, time) {
            case (true, true): break
            case (true, false): appearance.text = .percent
            // Sans durée à montrer, l'ancienne version affichait la pile.
            case (false, true): appearance.text = hasTime ? .time : .nothing
            case (false, false): appearance.text = .nothing
            }
            // L'ancienne icône était la pile avec son symbole. Elle reste si rien d'autre ne
            // s'affiche dans cet état.
            if !icon, appearance.text != .nothing {
                appearance.showsCell = false
                appearance.symbol = .nothing
            }
            result[phase] = appearance
        }
        return result
    }
}
