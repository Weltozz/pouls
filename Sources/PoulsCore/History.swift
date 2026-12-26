/// Tampon circulaire de taille fixe : l'historique du graphique, une hauteur par relevé.
/// Alloué une fois, jamais agrandi.
public struct History: Sendable {
    public let capacity: Int
    private var storage: [UInt8]
    /// Indice de la prochaine écriture.
    private var head = 0

    public init(capacity: Int) {
        self.capacity = max(1, capacity)
        storage = [UInt8](repeating: 0, count: max(1, capacity))
    }

    /// Ajoute la hauteur d'un relevé. 0 veut dire « pas de mesure ».
    public mutating func append(_ level: UInt8) {
        storage[head] = level
        head = (head + 1) % capacity
    }

    /// Hauteur la plus récente, 0 si le dernier relevé manque.
    public var last: UInt8 {
        storage[(head + capacity - 1) % capacity]
    }

    /// Laisse `count` colonnes vides : les relevés qui n'ont pas eu lieu.
    public mutating func skip(_ count: Int) {
        for _ in 0..<min(capacity, max(0, count)) {
            append(0)
        }
    }

    /// Écrit les hauteurs dans `columns`, la plus ancienne d'abord et la plus récente à
    /// droite. Le tableau précédent étant encore à l'écran, Swift en alloue un nouveau de
    /// même taille et libère l'ancien : rien ne s'accumule.
    public func copyColumns(into columns: inout [UInt8]) {
        if columns.count != capacity {
            columns = [UInt8](repeating: 0, count: capacity)
        }
        for column in 0..<capacity {
            columns[column] = storage[(head + column) % capacity]
        }
    }
}
