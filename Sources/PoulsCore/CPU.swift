import Darwin

/// Compteurs cumulés du noyau, en tops d'horloge (100 par seconde et par cœur).
/// Ils tiennent sur 32 bits et bouclent : environ tous les 41 jours pour le total
/// de 12 cœurs. On ne les compare donc jamais directement, on en prend la différence.
public struct CPUTicks: Equatable, Sendable {
    public var user: UInt32
    public var system: UInt32
    public var idle: UInt32
    public var nice: UInt32

    public static let zero = CPUTicks(user: 0, system: 0, idle: 0, nice: 0)

    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        self.user = user
        self.system = system
        self.idle = idle
        self.nice = nice
    }
}

/// Répartition du temps processeur entre deux relevés, en fractions de 0 à 1.
public struct CPUUsage: Equatable, Sendable {
    /// Temps utilisateur, priorité basse (« nice ») comprise.
    public var user: Double
    public var system: Double
    public var idle: Double

    public static let idle = CPUUsage(user: 0, system: 0, idle: 1)

    public init(user: Double, system: Double, idle: Double) {
        self.user = user
        self.system = system
        self.idle = idle
    }

    /// Part occupée, bornée entre 0 et 1.
    public var busy: Double { min(1, max(0, user + system)) }

    /// Au-delà de ce nombre de tops entre deux relevés (plus de 20 jours sur 12 cœurs),
    /// la différence ne peut pas être une vraie mesure : on la rejette.
    static let implausibleTickCount: UInt64 = 1 << 31

    /// Usage entre deux relevés. La soustraction est modulaire (`&-`), ce qui donne le
    /// bon résultat même quand un compteur a bouclé entre-temps.
    /// Renvoie `nil` si aucun top ne s'est écoulé ou si l'écart est invraisemblable.
    public static func between(_ old: CPUTicks, _ new: CPUTicks) -> CPUUsage? {
        let user = UInt64(new.user &- old.user) + UInt64(new.nice &- old.nice)
        let system = UInt64(new.system &- old.system)
        let idle = UInt64(new.idle &- old.idle)
        let total = user + system + idle
        guard total > 0, total < implausibleTickCount else { return nil }
        let divisor = Double(total)
        return CPUUsage(
            user: Double(user) / divisor,
            system: Double(system) / divisor,
            idle: Double(idle) / divisor
        )
    }
}

/// Garde le relevé précédent du total et rend l'usage à chaque nouveau relevé.
public struct CPUMeter: Sendable {
    private var previous: CPUTicks?

    public init() {}

    /// Le premier relevé sert de référence et ne rend rien.
    public mutating func ingest(_ ticks: CPUTicks) -> CPUUsage? {
        defer { previous = ticks }
        guard let previous else { return nil }
        return CPUUsage.between(previous, ticks)
    }

    /// À appeler après une suspension : le prochain relevé redevient une référence,
    /// pour ne pas afficher une moyenne étalée sur toute la durée de la veille.
    public mutating func reset() {
        previous = nil
    }
}

/// Même principe que `CPUMeter`, pour un tableau de cœurs.
public struct CoreMeter: Sendable {
    private var previous: [CPUTicks] = []
    public private(set) var usages: [CPUUsage] = []

    public init() {}

    /// Renvoie vrai quand `usages` contient une mesure pour chaque cœur.
    public mutating func ingest(_ ticks: [CPUTicks]) -> Bool {
        defer { previous = ticks }
        guard !ticks.isEmpty, previous.count == ticks.count else {
            usages.removeAll(keepingCapacity: true)
            return false
        }
        if usages.count != ticks.count {
            usages = [CPUUsage](repeating: .idle, count: ticks.count)
        }
        for index in ticks.indices {
            // Un cœur sans aucun top écoulé (intervalle très court) garde sa valeur.
            if let usage = CPUUsage.between(previous[index], ticks[index]) {
                usages[index] = usage
            }
        }
        return true
    }

    public mutating func reset() {
        previous.removeAll(keepingCapacity: true)
        usages.removeAll(keepingCapacity: true)
    }
}

/// Source des compteurs. La production lit le noyau ; l'essai accéléré intercale des
/// valeurs synthétiques pour forcer un redessin à chaque passage.
public protocol CPUTickSource: AnyObject {
    func readTotal() -> CPUTicks?
    /// Remplit `ticks` avec un élément par cœur logique. Renvoie faux en cas d'échec.
    func readPerCore(into ticks: inout [CPUTicks]) -> Bool
}

/// Lecture par les interfaces Mach publiques.
public final class HostCPUReader: CPUTickSource {
    /// `mach_host_self()` ajoute une référence au port à chaque appel : on le prend une fois.
    private let host: mach_port_t

    public init() {
        host = mach_host_self()
    }

    deinit {
        mach_port_deallocate(mach_task_self_, host)
    }

    /// Total de tous les cœurs. La structure est sur la pile : aucune allocation.
    ///
    /// Le noyau plafonne cet appel pour l'ensemble des applications tierces : au-delà de
    /// quelques appels par seconde (tous processus confondus), il rend une copie en cache,
    /// vieille d'une seconde au plus. Un relevé peut donc être identique au précédent :
    /// `CPUUsage.between` rend alors `nil` et le relevé est simplement ignoré.
    public func readTotal() -> CPUTicks? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        // Ordre du noyau : CPU_STATE_USER, CPU_STATE_SYSTEM, CPU_STATE_IDLE, CPU_STATE_NICE.
        return CPUTicks(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }

    /// Détail par cœur. Le noyau alloue une zone mémoire à chaque appel : elle est
    /// rendue par `vm_deallocate` avant de sortir, quel que soit le chemin.
    public func readPerCore(into ticks: inout [CPUTicks]) -> Bool {
        var cpuCount: natural_t = 0
        var info: processor_info_array_t?
        var infoCount: mach_msg_type_number_t = 0
        let result = host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &cpuCount, &info, &infoCount)
        guard result == KERN_SUCCESS, let info else { return false }
        defer {
            vm_deallocate(
                mach_task_self_,
                vm_address_t(bitPattern: info),
                vm_size_t(infoCount) * vm_size_t(MemoryLayout<integer_t>.stride)
            )
        }
        let states = Int(CPU_STATE_MAX)
        let cores = Int(cpuCount)
        guard cores > 0, Int(infoCount) >= cores * states else { return false }
        if ticks.count != cores {
            ticks = [CPUTicks](repeating: .zero, count: cores)
        }
        for core in 0..<cores {
            let base = core * states
            ticks[core] = CPUTicks(
                user: UInt32(bitPattern: info[base + Int(CPU_STATE_USER)]),
                system: UInt32(bitPattern: info[base + Int(CPU_STATE_SYSTEM)]),
                idle: UInt32(bitPattern: info[base + Int(CPU_STATE_IDLE)]),
                nice: UInt32(bitPattern: info[base + Int(CPU_STATE_NICE)])
            )
        }
        return true
    }
}
