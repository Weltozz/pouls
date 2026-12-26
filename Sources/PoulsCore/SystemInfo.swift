import CoreGraphics
import Darwin
import Foundation
import Security

/// Petites lectures du système, toutes par des interfaces publiques.
public enum SystemInfo {
    /// Charges moyennes sur 1, 5 et 15 minutes.
    public static func loadAverages() -> (one: Double, five: Double, fifteen: Double)? {
        var values = [Double](repeating: 0, count: 3)
        guard getloadavg(&values, 3) == 3 else { return nil }
        return (values[0], values[1], values[2])
    }

    /// Horloge monotone qui avance aussi pendant la veille, en secondes depuis l'allumage.
    public static func continuousSeconds() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW)) / 1_000_000_000
    }

    /// Secondes écoulées depuis l'allumage, temps de veille compris.
    public static func uptimeSeconds() -> Int {
        Int(continuousSeconds())
    }

    /// Horloge monotone arrêtée pendant la veille, pour mesurer des durées d'activité.
    public static func monotonicSeconds() -> Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1_000_000_000
    }

    /// Empreinte mémoire du processus : la même grandeur que celle de l'outil `footprint`.
    public static func physicalFootprint() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<natural_t>.stride
        )
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : nil
    }

    /// Mémoire réellement occupée dans le tas, toutes zones confondues : octets et nombre de
    /// blocs. Bien plus sensible que l'empreinte pour repérer une fuite : un bloc oublié par
    /// passage s'y voit immédiatement, alors que l'empreinte se compte en pages de 16 Ko.
    public static func heapInUse() -> (bytes: UInt64, blocks: UInt64) {
        var statistics = malloc_statistics_t()
        malloc_zone_statistics(nil, &statistics)
        return (UInt64(statistics.size_in_use), UInt64(statistics.blocks_in_use))
    }

    /// Nombre de noms dans l'espace de ports Mach du processus. Un port oublié n'apparaît ni
    /// dans l'empreinte ni dans `leaks` : c'est la seule façon de le voir.
    public static func machPortCount() -> Int? {
        var names: mach_port_name_array_t?
        var types: mach_port_type_array_t?
        var nameCount: mach_msg_type_number_t = 0
        var typeCount: mach_msg_type_number_t = 0
        guard mach_port_names(mach_task_self_, &names, &nameCount, &types, &typeCount) == KERN_SUCCESS else { return nil }
        if let names {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: names)),
                          vm_size_t(Int(nameCount) * MemoryLayout<mach_port_name_t>.stride))
        }
        if let types {
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: types)),
                          vm_size_t(Int(typeCount) * MemoryLayout<mach_port_type_t>.stride))
        }
        return Int(nameCount)
    }

    /// Vrai si la signature du processus porte l'habilitation du bac à sable applicatif.
    /// Lue dans la signature elle-même : une variable d'environnement se falsifie.
    public static let isSandboxed: Bool = {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.security.app-sandbox" as CFString, nil) as? Bool ?? false
    }()

    /// La session est-elle verrouillée ? Demandé au système par une fonction publique ; le
    /// nom de la clé, lui, est absent des en-têtes d'Apple (voir « Limites » du README).
    public static func sessionIsLocked() -> Bool {
        sessionIsLocked(description: CGSessionCopyCurrentDictionary() as? [String: Any])
    }

    /// La clé n'existe que pendant le verrouillage. Sans elle, on suppose l'utilisateur
    /// présent : mieux vaut une mesure inutile qu'un affichage figé.
    static func sessionIsLocked(description: [String: Any]?) -> Bool {
        description?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    public static var logicalCoreCount: Int {
        ProcessInfo.processInfo.processorCount
    }
}
