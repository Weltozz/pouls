/// Options de lancement. Sans option, l'application démarre normalement.
public struct LaunchOptions: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        case normal
        /// Essai accéléré : rejoue le chemin de mise à jour et de dessin `iterations` fois.
        /// Avec `checkpoints`, s'arrête au début, au milieu et à la fin jusqu'au signal
        /// SIGUSR2, le temps de mesurer l'empreinte de l'extérieur.
        case soak(iterations: Int, checkpoints: Bool)
        /// Essai des cycles de vie : suspensions, menus, réglages et éléments masqués, répétés.
        case lifecycle(cycles: Int)
        /// Affiche ce que l'application lit du système, puis quitte.
        case diagnostic
        case help
    }

    public static let defaultSoakIterations = 500_000
    public static let soakRange = 1_000...50_000_000
    public static let defaultLifecycles = 2_000
    public static let lifecycleRange = 100...100_000

    public var mode: Mode

    public static let usage = """
        Pouls : moniteur du processeur et de la batterie pour la barre de menus.

          (aucune option)   démarre l'application
          --essai [N]       essai accéléré : N mises à jour et dessins (500000 par défaut)
          --jalons          avec --essai : attend SIGUSR2 au début, au milieu et à la fin
          --cycles [N]      essai des cycles de vie : N suspensions, menus et réglages (2000 par défaut)
          --diagnostic      affiche ce que l'application lit du système, puis quitte
          --aide            affiche cette aide
        """

    public init(mode: Mode = .normal) {
        self.mode = mode
    }

    /// `arguments` comprend le nom du programme en première position.
    /// Les arguments inconnus sont ignorés : le système en ajoute parfois.
    public init(arguments: [String]) {
        var iterations: Int?
        var cycles: Int?
        var checkpoints = false
        var diagnostic = false
        var help = false
        var index = 1
        /// Nombre qui suit l'option en cours, ramené dans les limites ; `nil` s'il n'y en a pas.
        func followingCount(in range: ClosedRange<Int>) -> Int? {
            guard index + 1 < arguments.count, let count = Int(arguments[index + 1]) else { return nil }
            index += 1
            return min(range.upperBound, max(range.lowerBound, count))
        }
        while index < arguments.count {
            switch arguments[index] {
            case "--essai":
                iterations = followingCount(in: Self.soakRange) ?? Self.defaultSoakIterations
            case "--jalons":
                checkpoints = true
            case "--cycles":
                cycles = followingCount(in: Self.lifecycleRange) ?? Self.defaultLifecycles
            case "--diagnostic":
                diagnostic = true
            case "--aide", "--help", "-h":
                help = true
            default:
                break
            }
            index += 1
        }
        if help {
            mode = .help
        } else if let iterations {
            mode = .soak(iterations: iterations, checkpoints: checkpoints)
        } else if let cycles {
            mode = .lifecycle(cycles: cycles)
        } else if diagnostic {
            mode = .diagnostic
        } else {
            mode = .normal
        }
    }
}
