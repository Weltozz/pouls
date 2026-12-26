import Darwin
import Foundation
import IOKit

/// Répartition des cœurs entre performants et économes.
/// Vide quand l'information n'est pas disponible de façon sûre : le menu montre alors
/// les barres sans distinction.
public struct CoreTopology: Equatable, Sendable {
    public struct Group: Equatable, Sendable {
        /// Nom affiché : « économes », « performants ».
        public var name: String
        /// Numéros des cœurs logiques, dans l'ordre de `host_processor_info`.
        public var cores: [Int]

        public init(name: String, cores: [Int]) {
            self.name = name
            self.cores = cores
        }
    }

    public struct PerformanceLevel: Equatable, Sendable {
        /// Nom donné par `hw.perflevelN.name` : « Performance », « Efficiency ».
        public var name: String
        public var logicalCPUs: Int

        public init(name: String, logicalCPUs: Int) {
            self.name = name
            self.logicalCPUs = logicalCPUs
        }
    }

    public var groups: [Group]

    public static let unknown = CoreTopology(groups: [])

    public init(groups: [Group]) {
        self.groups = groups
    }

    /// Croise deux sources et n'accepte le résultat que si elles concordent :
    /// - `clusterTypes` : type de grappe de chaque cœur (« E », « P »), lu dans l'arbre
    ///   des périphériques ;
    /// - `levels` : nombre de cœurs par niveau de performance, donné par `sysctl`.
    /// Au moindre désaccord, la topologie est déclarée inconnue.
    public static func resolve(coreCount: Int, clusterTypes: [Int: String], levels: [PerformanceLevel]) -> CoreTopology {
        guard coreCount > 0, clusterTypes.count == coreCount, levels.count >= 2 else { return .unknown }
        var coresByType: [String: [Int]] = [:]
        for core in 0..<coreCount {
            guard let type = clusterTypes[core], !type.isEmpty else { return .unknown }
            coresByType[type, default: []].append(core)
        }
        guard coresByType.count == levels.count else { return .unknown }
        var remaining = levels
        var groups: [Group] = []
        for (type, cores) in coresByType {
            guard let index = remaining.firstIndex(where: {
                $0.logicalCPUs == cores.count && $0.name.uppercased().hasPrefix(type.uppercased())
            }) else { return .unknown }
            groups.append(Group(name: displayName(type: type, level: remaining[index]), cores: cores))
            remaining.remove(at: index)
        }
        groups.sort { ($0.cores.first ?? 0) < ($1.cores.first ?? 0) }
        return CoreTopology(groups: groups)
    }

    private static func displayName(type: String, level: PerformanceLevel) -> String {
        switch type.uppercased() {
        case "E": return "économes"
        case "P": return "performants"
        default: return level.name.lowercased()
        }
    }

    /// Lit la topologie de la machine. Appelé une fois, à la première ouverture du menu.
    public static func readFromSystem(coreCount: Int) -> CoreTopology {
        resolve(coreCount: coreCount, clusterTypes: readClusterTypes(), levels: readPerformanceLevels())
    }

    static func readPerformanceLevels() -> [PerformanceLevel] {
        guard let count = sysctlInteger("hw.nperflevels"), count > 0, count <= 8 else { return [] }
        var levels: [PerformanceLevel] = []
        for level in 0..<count {
            guard let name = sysctlString("hw.perflevel\(level).name"),
                  let cpus = sysctlInteger("hw.perflevel\(level).logicalcpu")
            else { return [] }
            levels.append(PerformanceLevel(name: name, logicalCPUs: cpus))
        }
        return levels
    }

    /// Parcourt les nœuds `cpuN` de l'arbre des périphériques avec l'API publique d'IOKit.
    /// Les noms de propriétés (« cluster-type », « logical-cpu-id ») ne sont pas
    /// documentés : c'est pourquoi le résultat est recoupé avec `sysctl`.
    static func readClusterTypes() -> [Int: String] {
        let parent = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
        guard parent != 0 else { return [:] }
        defer { IOObjectRelease(parent) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(parent, kIODeviceTreePlane, &iterator) == KERN_SUCCESS else { return [:] }
        defer { IOObjectRelease(iterator) }
        var types: [Int: String] = [:]
        while case let child = IOIteratorNext(iterator), child != 0 {
            defer { IOObjectRelease(child) }
            guard let identifier = IORegistryEntryCreateCFProperty(child, "logical-cpu-id" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Int,
                let data = IORegistryEntryCreateCFProperty(child, "cluster-type" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? Data
            else { continue }
            let type = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
            if !type.isEmpty {
                types[identifier] = type
            }
        }
        return types
    }
}

func sysctlInteger(_ name: String) -> Int? {
    var value: Int64 = 0
    var size = MemoryLayout<Int64>.size
    guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
    // Selon la clé, le noyau écrit 4 ou 8 octets ; la machine est petit-boutiste.
    return size == MemoryLayout<Int32>.size ? Int(Int32(truncatingIfNeeded: value)) : Int(value)
}

func sysctlString(_ name: String) -> String? {
    var size = 0
    guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0, size < 256 else { return nil }
    var buffer = [UInt8](repeating: 0, count: size)
    guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
    return String(decoding: buffer.prefix { $0 != 0 }, as: UTF8.self)
}
