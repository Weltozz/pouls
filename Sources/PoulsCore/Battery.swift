import Foundation
import IOKit
import IOKit.ps

/// Noms des clés lues. Ils reprennent les constantes publiques d'IOKit
/// (`IOPSKeys.h` et `IOPM.h`) ; un test vérifie qu'ils leur sont égaux.
public enum BatteryKeys {
    // Description d'une source d'alimentation (IOPowerSources).
    public static let type = "Type"
    public static let internalBatteryType = "InternalBattery"
    public static let isPresent = "Is Present"
    public static let currentCapacity = "Current Capacity"
    public static let maxCapacity = "Max Capacity"
    public static let isCharging = "Is Charging"
    public static let isCharged = "Is Charged"
    public static let powerSourceState = "Power Source State"
    public static let acPowerValue = "AC Power"
    public static let timeToEmpty = "Time to Empty"
    public static let timeToFullCharge = "Time to Full Charge"
    public static let adapterWatts = "Watts"

    // Propriétés de la batterie dans le registre d'E/S (classe IOPMPowerSource).
    public static let registryCycleCount = "CycleCount"
    public static let registryDesignCapacity = "DesignCapacity"
    public static let registryMaxCapacity = "MaxCapacity"
    /// Dans `registryBatteryData` du bloc de cellules, enfant du service de la batterie.
    /// Le nom est public, son unité (centième de degré Celsius) ne l'est pas.
    public static let registryTemperature = "Temperature"
    // Les noms qui suivent ne figurent dans aucun en-tête public : ils sont lus par une
    // fonction publique, et leur absence donne « Indisponible ». Voir « Limites » du README.
    /// Dictionnaire imbriqué, sur macOS 26 et 27.
    public static let registryBatteryData = "BatteryData"
    public static let registryNominalChargeCapacity = "NominalChargeCapacity"
    public static let registryFullChargeCapacity = "FullChargeCapacity"
    /// Ancien nom, au premier niveau, sur les versions précédentes de macOS.
    public static let registryRawMaxCapacity = "AppleRawMaxCapacity"
}

/// État de la batterie tel que le rapporte le système.
public struct BatteryState: Equatable, Sendable {
    /// Dans l'ordre des menus.
    public enum Phase: CaseIterable, Equatable, Sendable {
        case charging
        case discharging
        /// Sur secteur sans charger : charge optimisée en pause, ou adaptateur trop faible.
        case pluggedNotCharging
        case charged
    }

    /// Niveau de 0 à 100.
    public var percent: Int
    public var isOnACPower: Bool
    public var isCharging: Bool
    public var isCharged: Bool
    /// `nil` si inconnu ou en cours de calcul.
    public var minutesToEmpty: Int?
    public var minutesToFull: Int?

    public init(percent: Int, isOnACPower: Bool, isCharging: Bool, isCharged: Bool,
                minutesToEmpty: Int?, minutesToFull: Int?) {
        self.percent = min(100, max(0, percent))
        self.isOnACPower = isOnACPower
        self.isCharging = isCharging
        self.isCharged = isCharged
        self.minutesToEmpty = minutesToEmpty
        self.minutesToFull = minutesToFull
    }

    /// Lit la description d'une source d'alimentation. Renvoie `nil` si ce n'est pas
    /// une batterie interne présente, ou si le niveau manque.
    public init?(powerSourceDescription description: [String: Any]) {
        guard description[BatteryKeys.type] as? String == BatteryKeys.internalBatteryType else { return nil }
        if let present = description[BatteryKeys.isPresent] as? Bool, !present { return nil }
        guard let current = description[BatteryKeys.currentCapacity] as? Int,
              let maximum = description[BatteryKeys.maxCapacity] as? Int,
              maximum > 0, current >= 0
        else { return nil }
        // Borné avant la conversion : `Int(_:)` arrête le programme sur un nombre trop grand.
        let percent = Int(min(100, Double(current) / Double(maximum) * 100).rounded())
        let onAC = description[BatteryKeys.powerSourceState] as? String == BatteryKeys.acPowerValue
        self.init(
            percent: percent,
            isOnACPower: onAC,
            isCharging: description[BatteryKeys.isCharging] as? Bool ?? false,
            isCharged: description[BatteryKeys.isCharged] as? Bool ?? false,
            minutesToEmpty: Self.minutes(description[BatteryKeys.timeToEmpty], zeroIsPlausible: percent <= 5),
            minutesToFull: Self.minutes(description[BatteryKeys.timeToFullCharge], zeroIsPlausible: percent >= 95)
        )
    }

    /// Le système donne -1 pendant le calcul. Il donne 0 pour une durée sans objet, mais aussi
    /// en toute fin de charge ou de décharge : 0 n'est donc cru que près du but.
    private static func minutes(_ value: Any?, zeroIsPlausible: Bool) -> Int? {
        guard let minutes = value as? Int, minutes >= (zeroIsPlausible ? 0 : 1), minutes < 100 * 60 else { return nil }
        return minutes
    }

    public var phase: Phase {
        if !isOnACPower { return .discharging }
        if isCharging { return .charging }
        if isCharged || percent >= 100 { return .charged }
        return .pluggedNotCharging
    }

    /// Durée pertinente pour la phase en cours : jusqu'à vide sur batterie, jusqu'à
    /// pleine charge en charge, rien sinon.
    public var minutesRemaining: Int? {
        switch phase {
        case .discharging: return minutesToEmpty
        case .charging: return minutesToFull
        case .charged, .pluggedNotCharging: return nil
        }
    }
}

/// Informations lues seulement à l'ouverture du menu.
public struct BatteryDetails: Equatable, Sendable {
    public var cycleCount: Int?
    /// Capacité d'origine, en mAh.
    public var designCapacity: Int?
    /// Capacité actuelle à pleine charge, en mAh.
    public var maximumCapacity: Int?
    /// En degrés Celsius.
    public var temperature: Double?
    public var adapterWatts: Int?

    public static let empty = BatteryDetails(
        cycleCount: nil, designCapacity: nil, maximumCapacity: nil, temperature: nil, adapterWatts: nil
    )

    /// Propriétés demandées au registre, une par une.
    public static let registryKeys = [
        BatteryKeys.registryCycleCount,
        BatteryKeys.registryDesignCapacity,
        BatteryKeys.registryMaxCapacity,
        BatteryKeys.registryBatteryData,
        BatteryKeys.registryNominalChargeCapacity,
        BatteryKeys.registryRawMaxCapacity,
    ]

    public init(cycleCount: Int?, designCapacity: Int?, maximumCapacity: Int?, temperature: Double?, adapterWatts: Int?) {
        self.cycleCount = cycleCount
        self.designCapacity = designCapacity
        self.maximumCapacity = maximumCapacity
        self.temperature = temperature
        self.adapterWatts = adapterWatts
    }

    /// `registry` : propriétés de la batterie. `pack` : données du bloc de cellules.
    /// `adapter` : détails de l'adaptateur, ou `nil`.
    public init(registry: [String: Any], pack: [String: Any]?, adapter: [String: Any]?) {
        let nested = registry[BatteryKeys.registryBatteryData] as? [String: Any] ?? [:]
        func positive(_ value: Any?) -> Int? {
            guard let number = value as? Int, number > 0 else { return nil }
            return number
        }
        cycleCount = (registry[BatteryKeys.registryCycleCount] as? Int).flatMap { $0 >= 0 ? $0 : nil }
        designCapacity = positive(registry[BatteryKeys.registryDesignCapacity])
            ?? positive(nested[BatteryKeys.registryDesignCapacity])
        // Sur Apple Silicon, « MaxCapacity » vaut 100 (un pourcentage) : la capacité en mAh
        // est ailleurs. Sur Intel, « MaxCapacity » était directement en mAh.
        let legacyMaximum = positive(registry[BatteryKeys.registryMaxCapacity]).flatMap { $0 > 100 ? $0 : nil }
        maximumCapacity = positive(nested[BatteryKeys.registryNominalChargeCapacity])
            ?? positive(registry[BatteryKeys.registryNominalChargeCapacity])
            ?? positive(registry[BatteryKeys.registryRawMaxCapacity])
            ?? positive(nested[BatteryKeys.registryFullChargeCapacity])
            ?? legacyMaximum
        // Hors de cette plage, ce n'est pas une température de batterie en centièmes de degré.
        temperature = (pack?[BatteryKeys.registryTemperature] as? Int).flatMap {
            (-2_000...10_000).contains($0) ? Double($0) / 100 : nil
        }
        adapterWatts = positive(adapter?[BatteryKeys.adapterWatts])
    }

    /// Capacité actuelle rapportée à la capacité d'origine. Valeur brute : elle peut
    /// différer de celle des Réglages Système, qui vient d'un service privé.
    public var maximumCapacityPercent: Int? {
        guard let design = designCapacity, let maximum = maximumCapacity else { return nil }
        let percent = (Double(maximum) / Double(design) * 100).rounded()
        return (1...150).contains(percent) ? Int(percent) : nil
    }
}

/// Source de l'état de la batterie. L'essai accéléré en fournit une synthétique.
public protocol BatterySource: AnyObject {
    func readState() -> BatteryState?
    func readDetails() -> BatteryDetails
}

/// Lecture par IOKit : IOPowerSources pour l'état, registre d'E/S pour les détails.
public final class SystemBatterySource: BatterySource {
    public init() {}

    public func readState() -> BatteryState? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef]
        else { return nil }
        for source in sources {
            guard let description = IOPSGetPowerSourceDescription(blob, source)?
                .takeUnretainedValue() as? [String: Any]
            else { continue }
            if let state = BatteryState(powerSourceDescription: description) {
                return state
            }
        }
        return nil
    }

    public func readDetails() -> BatteryDetails {
        var registry: [String: Any] = [:]
        var pack: [String: Any]?
        // « IOPMPowerSource » est la classe générique dont dérive le pilote de la batterie.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMPowerSource"))
        if service != 0 {
            defer { IOObjectRelease(service) }
            for key in BatteryDetails.registryKeys {
                if let value = IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() {
                    registry[key] = value
                }
            }
            pack = Self.readPack(of: service)
        }
        let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any]
        return BatteryDetails(registry: registry, pack: pack, adapter: adapter)
    }

    /// Données du bloc de cellules : le premier enfant du service qui publie une température.
    private static func readPack(of service: io_service_t) -> [String: Any]? {
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(service, kIOServicePlane, &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        while case let child = IOIteratorNext(iterator), child != 0 {
            defer { IOObjectRelease(child) }
            if let data = IORegistryEntryCreateCFProperty(
                child, BatteryKeys.registryBatteryData as CFString, kCFAllocatorDefault, 0
            )?.takeRetainedValue() as? [String: Any], data[BatteryKeys.registryTemperature] != nil {
                return data
            }
        }
        return nil
    }
}
