/// Style de l'élément processeur dans la barre de menus.
public enum CPUStyle: String, CaseIterable, Sendable {
    case text = "texte"
    case bar = "barre"
    case graph = "graphique"
}

/// Dimensions des pictogrammes, en points. Les niveaux du processeur sont comptés en points
/// entiers, pas en pixels physiques : sur un écran Retina on renonce au demi-point de
/// précision, et en échange une charge stable donne exactement le même état d'un relevé
/// à l'autre, donc aucun redessin. Le niveau de la batterie, qui change rarement, garde le
/// demi-point.
public enum GlyphMetrics {
    /// Hauteur commune du graphique et de la jauge.
    public static let glyphHeight = 14
    /// Une colonne d'un point de large par relevé.
    public static let graphColumns = 32
    public static let barWidth = 6
    public static let batteryBodyWidth = 22
    public static let batteryBodyHeight = 12
    /// Niveaux distincts du remplissage de la pile : 17 points utiles, par demi-points.
    public static let batteryFillLevels = 34
}

/// Décision de redessiner. On garde l'état réellement à l'écran ; un nouvel état n'est
/// accepté (et la vue marquée à redessiner) que s'il en diffère.
public struct DisplayLatch<State: Equatable> {
    public private(set) var displayed: State?
    /// Nombre d'états acceptés, donc de redessins demandés.
    public private(set) var accepted = 0
    /// Nombre d'états identiques à l'affichage, donc de redessins évités.
    public private(set) var skipped = 0

    public init() {}

    /// Renvoie vrai s'il faut redessiner.
    public mutating func offer(_ next: State) -> Bool {
        if displayed == next {
            skipped += 1
            return false
        }
        displayed = next
        accepted += 1
        return true
    }
}

/// Façon de mettre l'élément à jour à l'écran.
public enum RedrawPath: Equatable, Sendable {
    /// Rien à faire.
    case none
    /// Remplacer le contenu du calque de l'élément, sans passer par AppKit.
    case direct
    /// Passer par AppKit, qui met aussi à jour ses répliques de l'élément.
    case complete
}

/// Choisit le chemin de redessin.
///
/// Sur macOS 26 et 27, chaque affichage demandé à AppKit dans un élément de barre lui fait
/// reconstruire deux « répliques » de l'élément (des copies destinées aux barres des autres
/// écrans) : environ 6 ms de calcul, contre moins d'une milliseconde pour remplacer le
/// contenu du calque. Avec un seul écran, on remplace donc le contenu directement, et un
/// passage complet au plus toutes les `replicaInterval` secondes garde les répliques à jour.
public struct RedrawPlanner: Sendable {
    /// Retard maximal des répliques, en secondes.
    public static let replicaInterval = 10.0

    /// Vrai si les répliques montrent un état plus ancien que l'élément.
    public private(set) var replicasAreStale = false
    private var lastComplete = -Double.infinity

    public init() {}

    /// `changed` : l'état affiché vient de changer. `directAllowed` : un seul écran.
    /// `now` : horloge monotone, en secondes.
    public mutating func plan(changed: Bool, directAllowed: Bool, now: Double) -> RedrawPath {
        guard changed || replicasAreStale else { return .none }
        if !directAllowed || now - lastComplete >= Self.replicaInterval {
            replicasAreStale = false
            lastComplete = now
            return .complete
        }
        guard changed else { return .none }
        replicasAreStale = true
        return .direct
    }
}

/// Tout ce qui détermine les pixels de l'élément processeur, et rien d'autre.
/// Les champs inutiles au style courant restent constants pour ne pas fausser la comparaison.
public struct CPUDisplayState: Equatable, Sendable {
    public var style: CPUStyle
    /// Vrai si un pourcentage est écrit (style texte, ou option « pourcentage à côté »).
    public var showsText: Bool
    /// Entier affiché. `nil` tant qu'aucune mesure n'est disponible, ou si le texte est masqué.
    public var percent: Int?
    /// Style barre : hauteur remplie, en points.
    public var barLevel: Int
    /// Style graphique : hauteur de chaque colonne en points, la plus ancienne d'abord.
    public var columns: [UInt8]

    public init(style: CPUStyle, showsText: Bool, percent: Int?, barLevel: Int, columns: [UInt8]) {
        self.style = style
        self.showsText = showsText
        self.percent = percent
        self.barLevel = barLevel
        self.columns = columns
    }
}

/// Transforme les relevés en état affiché : historique, lissage, quantification.
public struct CPUDisplayModel: Sendable {
    public struct Configuration: Equatable, Sendable {
        public var style: CPUStyle
        public var showsPercent: Bool
        /// Intervalle de mesure en secondes.
        public var interval: Int

        public init(style: CPUStyle, showsPercent: Bool, interval: Int) {
            self.style = style
            self.showsPercent = showsPercent
            self.interval = max(1, interval)
        }
    }

    /// Constante de temps du lissage du chiffre et de la jauge, en secondes.
    public static let smoothingTimeConstant = 2.0

    public private(set) var configuration: Configuration
    private var history = History(capacity: GlyphMetrics.graphColumns)
    private var smoother: ExponentialSmoother
    private var stepped = SteppedInteger()
    private var barLevel = 0
    private var columns: [UInt8] = []

    public init(configuration: Configuration) {
        self.configuration = configuration
        smoother = ExponentialSmoother(
            interval: Double(configuration.interval),
            timeConstant: Self.smoothingTimeConstant
        )
        refreshColumns()
    }

    /// Un niveau par point de hauteur.
    public static let levels = GlyphMetrics.glyphHeight

    /// Change le style ou l'intervalle en gardant l'historique.
    public mutating func configure(_ next: Configuration) {
        guard next != configuration else { return }
        if next.interval != configuration.interval {
            smoother.retune(interval: Double(next.interval), timeConstant: Self.smoothingTimeConstant)
        }
        configuration = next
        refreshColumns()
    }

    /// Intègre un relevé et rend l'état à afficher.
    @discardableResult
    public mutating func ingest(_ usage: CPUUsage) -> CPUDisplayState {
        let busy = usage.busy
        // Le graphique montre chaque relevé brut : chaque colonne est déjà une moyenne
        // sur l'intervalle. Le chiffre et la jauge sont lissés.
        history.append(UInt8(quantize(busy, levels: Self.levels, keeping: Int(history.last))))
        let smoothed = smoother.add(busy)
        stepped.update(smoothed * 100)
        barLevel = quantize(smoothed, levels: Self.levels, keeping: barLevel)
        refreshColumns()
        return state
    }

    /// Les relevés reprennent après une interruption de `gap` secondes (écran éteint,
    /// session verrouillée, élément masqué). Le chiffre et la jauge repartent de zéro :
    /// ils ne doivent rien garder de la charge d'avant. Le graphique laisse vides les
    /// colonnes des relevés qui n'ont pas eu lieu.
    public mutating func resume(after gap: Double) {
        smoother.reset()
        stepped.reset()
        barLevel = 0
        if gap.isFinite {
            let missed = (gap / Double(configuration.interval)).rounded(.down) - 1
            history.skip(Int(min(Double(history.capacity), max(0, missed))))
        } else {
            history.skip(history.capacity)
        }
        refreshColumns()
    }

    private mutating func refreshColumns() {
        if configuration.style == .graph {
            history.copyColumns(into: &columns)
        }
    }

    public var state: CPUDisplayState {
        let style = configuration.style
        let showsText = style == .text || configuration.showsPercent
        return CPUDisplayState(
            style: style,
            showsText: showsText,
            percent: showsText ? stepped.shown : nil,
            barLevel: style == .bar ? barLevel : 0,
            columns: style == .graph ? columns : []
        )
    }
}

/// Tout ce qui détermine les pixels de l'élément batterie, et sa largeur.
public struct BatteryDisplayState: Equatable, Sendable {
    /// Première ligne du texte.
    public enum Lead: Equatable, Sendable {
        /// Durée en minutes ; `nil` pendant que le système calcule (« -:-- »).
        case time(Int?)
        case pause
    }

    /// `nil` si rien n'est écrit au-dessus du pourcentage.
    public var lead: Lead?
    /// `nil` si le pourcentage n'est pas affiché.
    public var percent: Int?
    /// Vrai si l'état peut atteindre 100 % : la place des trois chiffres est alors réservée,
    /// pour que la largeur ne dépende pas de la valeur.
    public var reservesHundred: Bool
    public var showsCell: Bool
    /// Largeur remplie de la pile, en demi-points (un pixel sur un écran Retina).
    public var fillLevel: Int
    /// Couleur réellement employée : rouge quand la batterie est presque vide.
    public var levelColor: BatteryLevelColor
    public var symbol: BatterySymbol
    /// Charge en pause : la prise est percée d'un point.
    public var plugIsHollow: Bool

    /// Niveau, en pour cent, jusqu'auquel une batterie qui se vide est montrée en rouge.
    public static let lowThreshold = 10

    public init(state: BatteryState?, appearances: BatteryAppearances) {
        guard let state else {
            // Batterie illisible : une pile vide, sans chiffre inventé.
            self.init(lead: nil, percent: nil, reservesHundred: false, showsCell: true,
                      fillLevel: 0, levelColor: .automatic, symbol: .nothing, plugIsHollow: false)
            return
        }
        let phase = state.phase
        let appearance = appearances[phase]
        let lead: Lead? = switch appearance.text {
        case .timeAndPercent, .time: .time(state.minutesRemaining)
        case .pauseAndPercent: .pause
        case .percent, .nothing: nil
        }
        let showsPercent = switch appearance.text {
        case .timeAndPercent, .pauseAndPercent, .percent: true
        case .time, .nothing: false
        }
        let level = appearance.showsCell ? quantize(Double(state.percent) / 100, levels: GlyphMetrics.batteryFillLevels) : 0
        let isLow = phase == .discharging && state.percent <= Self.lowThreshold
        self.init(
            lead: lead,
            percent: showsPercent ? state.percent : nil,
            // En pause sous-entend moins de 100 % : au-delà, la batterie est rechargée.
            reservesHundred: showsPercent && phase != .pluggedNotCharging,
            showsCell: appearance.showsCell,
            fillLevel: level,
            // Sans niveau dessiné, la couleur ne change aucun pixel.
            levelColor: level == 0 ? .automatic : (isLow ? .red : appearance.levelColor),
            symbol: appearance.symbol,
            plugIsHollow: appearance.symbol == .plug && phase == .pluggedNotCharging
        )
    }

    public init(lead: Lead?, percent: Int?, reservesHundred: Bool, showsCell: Bool, fillLevel: Int,
                levelColor: BatteryLevelColor, symbol: BatterySymbol, plugIsHollow: Bool) {
        self.lead = lead
        self.percent = percent
        self.reservesHundred = reservesHundred
        self.showsCell = showsCell
        self.fillLevel = fillLevel
        self.levelColor = levelColor
        self.symbol = symbol
        self.plugIsHollow = plugIsHollow
    }
}
