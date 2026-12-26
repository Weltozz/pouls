/// Mise en forme des valeurs, en français. Fonctions pures, sans `NumberFormatter` :
/// rien n'est alloué durablement et le résultat ne dépend pas des réglages régionaux.
public enum Format {
    /// Espace fine insécable, utilisée dans la barre de menus où la place est comptée.
    public static let thinSpace = "\u{202F}"
    /// Espace insécable, utilisée dans les menus.
    public static let space = "\u{00A0}"
    /// Tiret demi-cadratin : valeur absente.
    public static let missing = "\u{2013}"

    /// Chaînes de 0 à 100 %, construites une fois : le chemin de dessin n'en crée pas.
    private static let barPercents: [String] = (0...100).map { "\($0)\(thinSpace)%" }

    /// « 12 % » pour la barre de menus.
    public static func barPercent(_ value: Int?) -> String {
        guard let value else { return "\(missing)\(thinSpace)%" }
        return barPercents[min(100, max(0, value))]
    }

    private static let tightPercents: [String] = (0...100).map { "\($0)%" }

    /// « 12% », sans espace, pour l'élément batterie où la place est comptée.
    public static func tightPercent(_ value: Int) -> String {
        tightPercents[min(100, max(0, value))]
    }

    /// « 12 % » pour les menus.
    public static func percent(_ value: Int) -> String {
        "\(value)\(space)%"
    }

    /// « 8,2 % » à partir d'une fraction de 0 à 1.
    public static func percent(fraction: Double, decimals: Int = 1) -> String {
        "\(decimal(fraction * 100, decimals: decimals))\(space)%"
    }

    /// Nombre décimal avec une virgule : « 2,94 ».
    public static func decimal(_ value: Double, decimals: Int) -> String {
        let places = min(6, max(0, decimals))
        var power = 1
        for _ in 0..<places { power *= 10 }
        // Borné avant la conversion : `Int(_:)` arrête le programme sur un nombre trop grand.
        guard value.isFinite, abs(value) * Double(power) < 1e15 else { return missing }
        let scaled = Int((abs(value) * Double(power)).rounded())
        let whole = scaled / power
        let sign = value < 0 && scaled != 0 ? "-" : ""
        guard places > 0 else { return "\(sign)\(whole)" }
        var fraction = String(scaled % power)
        while fraction.count < places { fraction = "0" + fraction }
        return "\(sign)\(whole),\(fraction)"
    }

    /// Entier avec séparateur de milliers : « 1 234 ».
    public static func integer(_ value: Int) -> String {
        let digits = String(value.magnitude)
        var result = ""
        for (offset, character) in digits.enumerated() {
            if offset > 0, (digits.count - offset) % 3 == 0 {
                result += thinSpace
            }
            result.append(character)
        }
        return value < 0 ? "-" + result : result
    }

    /// Durée lisible : « 12 j 4 h 12 min », « 4 h 12 min », « 12 min ».
    public static func duration(seconds: Int) -> String {
        let minutes = max(0, seconds) / 60
        let days = minutes / (24 * 60)
        let hours = (minutes / 60) % 24
        let rest = minutes % 60
        if days > 0 {
            return "\(days)\(space)j \(hours)\(space)h \(rest)\(space)min"
        }
        if hours > 0 {
            return "\(hours)\(space)h \(rest)\(space)min"
        }
        return rest > 0 ? "\(rest)\(space)min" : "moins d\u{2019}une minute"
    }

    /// Durée que le système calcule encore.
    public static let unknownClock = "-:--"

    /// Temps restant compact pour la barre de menus : « 2:45 », ou « -:-- » s'il est inconnu.
    public static func clock(minutes: Int?) -> String {
        guard let minutes else { return unknownClock }
        let total = max(0, minutes)
        let rest = total % 60
        return "\(total / 60):\(rest < 10 ? "0" : "")\(rest)"
    }

    /// Temps restant en toutes lettres pour le menu : « 2 h 45 min ».
    public static func hoursMinutes(minutes: Int) -> String {
        let total = max(0, minutes)
        let hours = total / 60
        let rest = total % 60
        if hours == 0 {
            return "\(rest)\(space)min"
        }
        return "\(hours)\(space)h \(rest < 10 ? "0" : "")\(rest)\(space)min"
    }

    /// Taille en mégaoctets binaires, comme `footprint` : « 14,2 Mo ».
    public static func megabytes(bytes: UInt64) -> String {
        "\(decimal(Double(bytes) / 1_048_576, decimals: 1))\(space)Mo"
    }

    /// Les trois charges moyennes : « 1,25  1,50  1,75 ».
    public static func loadAverages(_ one: Double, _ five: Double, _ fifteen: Double) -> String {
        [one, five, fifteen].map { decimal($0, decimals: 2) }.joined(separator: "  ")
    }
}
