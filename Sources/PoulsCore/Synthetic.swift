/// Sources synthétiques de l'essai accéléré.
///
/// Elles appellent les vraies interfaces du système (pour exercer leurs allocations et
/// leurs libérations), puis rendent des valeurs qui changent à chaque appel : chaque
/// passage produit ainsi un état affiché différent, donc un vrai redessin. Sans cela,
/// deux relevés pris à quelques microsecondes d'écart seraient identiques et l'essai
/// ne dessinerait presque rien.

/// Générateur pseudo-aléatoire déterministe : deux essais suivent la même séquence.
public struct SplitMix64: Sendable {
    private var state: UInt64

    public init(seed: UInt64) {
        state = seed
    }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

public final class SyntheticCPUSource: CPUTickSource {
    private let real: CPUTickSource
    private var generator = SplitMix64(seed: 0x706F_756C_73)
    private var total: CPUTicks
    private var cores: [CPUTicks] = []
    private var scratch: [CPUTicks] = []
    /// Le vrai total n'est lu qu'une fois par période, comme en production à l'intervalle
    /// le plus court. Le noyau plafonne en effet `host_statistics` pour l'ensemble des
    /// applications tierces (quelques réponses fraîches par seconde, puis une copie en
    /// cache) : l'appeler à chaque passage priverait les autres moniteurs de valeurs
    /// fraîches pendant toute la durée de l'essai. Zéro : à chaque appel (tests).
    public let realTotalInterval: Double
    private var lastRealTotal = -Double.infinity
    /// Vrais appels Mach réussis.
    public private(set) var realTotalReads = 0
    public private(set) var realCoreReads = 0

    public init(wrapping real: CPUTickSource = HostCPUReader(), realTotalInterval: Double = 1) {
        self.real = real
        self.realTotalInterval = realTotalInterval
        // Compteurs proches du maximum : le bouclage sur 32 bits est traversé dès les
        // premiers passages, comme il le sera en production au bout de 41 jours.
        total = CPUTicks(user: .max - 5_000, system: .max - 3_000, idle: .max - 20_000, nice: 0)
    }

    public func readTotal() -> CPUTicks? {
        let now = SystemInfo.monotonicSeconds()
        if now - lastRealTotal >= realTotalInterval {
            lastRealTotal = now
            if real.readTotal() != nil {
                realTotalReads += 1
            }
        }
        advance(&total, by: 2_400)
        return total
    }

    public func readPerCore(into ticks: inout [CPUTicks]) -> Bool {
        guard real.readPerCore(into: &scratch) else { return false }
        realCoreReads += 1
        if cores.count != scratch.count {
            cores = scratch
        }
        for index in cores.indices {
            advance(&cores[index], by: 200)
        }
        ticks = cores
        return true
    }

    /// Avance les compteurs de `count` tops, avec une part occupée tirée au hasard.
    private func advance(_ ticks: inout CPUTicks, by count: UInt32) {
        let busy = UInt32(generator.next() % UInt64(count + 1))
        let system = busy / 3
        ticks.user &+= busy - system
        ticks.system &+= system
        ticks.idle &+= count - busy
    }
}

public final class SyntheticBatterySource: BatterySource {
    private let real: BatterySource
    private var generator = SplitMix64(seed: 0x6261_7474)
    private var calls = 0
    /// Le vrai état n'est lu qu'un appel sur `realReadPeriod` : chaque lecture est un
    /// échange avec le démon d'alimentation du système, qu'il n'y a pas lieu de saturer.
    public let realReadPeriod: Int
    public private(set) var realStateReads = 0

    public init(wrapping real: BatterySource = SystemBatterySource(), realReadPeriod: Int = 8) {
        self.real = real
        self.realReadPeriod = max(1, realReadPeriod)
    }

    public func readState() -> BatteryState? {
        calls += 1
        if calls % realReadPeriod == 0 {
            _ = real.readState()
            realStateReads += 1
        }
        let random = generator.next()
        let percent = Int(random % 101)
        let minutes = Int((random >> 16) % 900) + 1
        switch (random >> 8) % 5 {
        case 0:
            return BatteryState(percent: percent, isOnACPower: false, isCharging: false, isCharged: false,
                                minutesToEmpty: minutes, minutesToFull: nil)
        case 1:
            return BatteryState(percent: percent, isOnACPower: true, isCharging: true, isCharged: false,
                                minutesToEmpty: nil, minutesToFull: minutes)
        case 2:
            return BatteryState(percent: percent, isOnACPower: true, isCharging: false, isCharged: false,
                                minutesToEmpty: nil, minutesToFull: nil)
        case 3:
            return BatteryState(percent: 100 - percent % 3, isOnACPower: true, isCharging: false, isCharged: true,
                                minutesToEmpty: nil, minutesToFull: nil)
        default:
            return BatteryState(percent: percent, isOnACPower: false, isCharging: false, isCharged: false,
                                minutesToEmpty: nil, minutesToFull: nil)
        }
    }

    public func readDetails() -> BatteryDetails {
        real.readDetails()
    }
}
