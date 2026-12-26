import Darwin

/// Moyenne mobile exponentielle. Elle calme le chiffre affiché, donc réduit les redessins.
public struct ExponentialSmoother: Sendable {
    /// Poids du nouveau relevé, entre 0 (exclu) et 1.
    public private(set) var alpha: Double
    public private(set) var value: Double?

    public init(alpha: Double) {
        self.alpha = min(1, max(0.001, alpha))
    }

    /// Poids déduit de l'intervalle de mesure et d'une constante de temps : le lissage
    /// reste le même en secondes quel que soit l'intervalle choisi.
    public init(interval: Double, timeConstant: Double) {
        self.init(alpha: Self.alpha(interval: interval, timeConstant: timeConstant))
    }

    public static func alpha(interval: Double, timeConstant: Double) -> Double {
        guard interval > 0, timeConstant > 0 else { return 1 }
        return 1 - exp(-interval / timeConstant)
    }

    /// Change l'intervalle sans perdre la valeur lissée en cours.
    public mutating func retune(interval: Double, timeConstant: Double) {
        alpha = min(1, max(0.001, Self.alpha(interval: interval, timeConstant: timeConstant)))
    }

    /// Le premier relevé est pris tel quel.
    @discardableResult
    public mutating func add(_ sample: Double) -> Double {
        let next = value.map { $0 + alpha * (sample - $0) } ?? sample
        value = next
        return next
    }

    public mutating func reset() {
        value = nil
    }
}

/// Entier affiché avec hystérésis : il ne change que si la valeur sort franchement de
/// l'intervalle de l'entier courant. Une valeur qui hésite entre 12,4 et 12,6 n'entraîne
/// donc aucun changement d'affichage.
public struct SteppedInteger: Sendable {
    public let margin: Double
    public let range: ClosedRange<Int>
    public private(set) var shown: Int?

    public init(margin: Double = 0.25, range: ClosedRange<Int> = 0...100) {
        self.margin = max(0, margin)
        self.range = range
    }

    @discardableResult
    public mutating func update(_ value: Double) -> Int {
        if let shown, abs(value - Double(shown)) <= 0.5 + margin {
            return shown
        }
        let rounded = value.isFinite ? Int(value.rounded()) : range.lowerBound
        let next = min(range.upperBound, max(range.lowerBound, rounded))
        shown = next
        return next
    }

    public mutating func reset() {
        shown = nil
    }
}

/// Convertit une fraction (0 à 1) en hauteur entière sur `levels` niveaux (un par point).
/// Une valeur non nulle garde au moins un niveau, pour qu'une faible activité reste visible.
public func quantize(_ fraction: Double, levels: Int) -> Int {
    guard levels > 0, fraction.isFinite, fraction > 0 else { return 0 }
    let scaled = Int((min(1, fraction) * Double(levels)).rounded())
    return min(levels, max(1, scaled))
}

/// Même conversion, avec la même hystérésis que `SteppedInteger` : on garde la hauteur
/// précédente tant que la valeur ne s'en écarte pas franchement. Une charge qui oscille
/// autour d'un seuil donne ainsi des colonnes égales, donc un graphique qui ne change pas.
public func quantize(_ fraction: Double, levels: Int, keeping previous: Int, margin: Double = 0.25) -> Int {
    if previous > 0, previous <= levels, fraction.isFinite, fraction > 0,
       abs(min(1, fraction) * Double(levels) - Double(previous)) <= 0.5 + margin {
        return previous
    }
    return quantize(fraction, levels: levels)
}
