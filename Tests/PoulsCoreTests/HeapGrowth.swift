import PoulsCore

/// Le tas appartient au processus entier. Une initialisation ponctuelle de macOS
/// ou de XCTest peut ajouter des centaines de blocs pendant une seule série.
/// Une fuite par lecture, elle, se répète. Garder la médiane de cinq séries
/// identiques et afficher les cinq écarts en cas d'échec.
struct HeapGrowth {
    let samples: [Int]

    init(measure: () -> Void) {
        var deltas: [Int] = []
        deltas.reserveCapacity(5)
        // Amorcer les caches des frameworks avant de compter les blocs.
        for _ in 0..<3 { measure() }
        for _ in 0..<5 {
            let before = SystemInfo.heapInUse().blocks
            measure()
            let after = SystemInfo.heapInUse().blocks
            deltas.append(Int(after) - Int(before))
        }
        samples = deltas
    }

    var median: Int { samples.sorted()[samples.count / 2] }
}
