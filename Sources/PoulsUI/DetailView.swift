import AppKit
import PoulsCore

/// Une ligne du bloc d'informations en tête de menu.
public enum DetailRow: Equatable, Sendable {
    /// Titre en gras et valeur principale.
    case header(title: String, value: String)
    /// Libellé à gauche, valeur à droite.
    case pair(label: String, value: String)
    /// Petit libellé seul.
    case caption(String)
    /// Une barre par cœur. `values` est vide tant qu'aucune mesure n'est disponible.
    case cores(values: [Double], count: Int, groups: [CoreTopology.Group])
    case space(CGFloat)
}

/// Construction des lignes à partir des mesures. Fonctions pures : c'est ici que se
/// décide tout le texte des menus.
public enum DetailRows {
    public static func cpu(usage: CPUUsage?, cores: [Double], coreCount: Int, topology: CoreTopology,
                           load: (one: Double, five: Double, fifteen: Double)?, uptimeSeconds: Int) -> [DetailRow] {
        func part(_ fraction: Double?) -> String {
            fraction.map { Format.percent(fraction: $0) } ?? Format.missing
        }
        return [
            .header(title: "Processeur", value: usage.map { Format.percent(Int(($0.busy * 100).rounded())) } ?? Format.missing),
            .pair(label: "Utilisateur", value: part(usage?.user)),
            .pair(label: "Système", value: part(usage?.system)),
            .pair(label: "Inactif", value: part(usage?.idle)),
            .space(6),
            .caption("Utilisation par cœur"),
            .cores(values: cores, count: coreCount, groups: topology.groups),
            .space(6),
            .pair(label: "Charge moyenne", value: load.map { Format.loadAverages($0.one, $0.five, $0.fifteen) } ?? Format.missing),
            .pair(label: "Allumé depuis", value: Format.duration(seconds: uptimeSeconds)),
        ]
    }

    /// Phrase lue par les aides techniques pour l'élément de la barre.
    static func spoken(_ state: BatteryState) -> String {
        let time = state.minutesRemaining.map { $0 == 0 ? "moins d\u{2019}une minute" : Format.hoursMinutes(minutes: $0) }
        let unknown = ", durée en cours de calcul"
        let detail = switch state.phase {
        case .charging: "en charge" + (time.map { ", charge complète dans \($0)" } ?? unknown)
        case .discharging: "sur batterie" + (time.map { ", temps restant \($0)" } ?? unknown)
        case .pluggedNotCharging: "charge en pause"
        case .charged: "rechargée"
        }
        return "\(Format.percent(state.percent)), \(detail)"
    }

    private static func remaining(_ minutes: Int?) -> String {
        guard let minutes else { return "Calcul en cours" }
        return minutes == 0 ? "<\(Format.space)1\(Format.space)min" : Format.hoursMinutes(minutes: minutes)
    }

    public static func battery(state: BatteryState?, details: BatteryDetails) -> [DetailRow] {
        guard let state else {
            return [.header(title: "Batterie", value: Format.missing), .pair(label: "État", value: "Aucune batterie")]
        }
        let source = state.isOnACPower ? "Adaptateur secteur" : "Batterie"
        let phase: String
        let timeLabel: String
        let timeValue: String
        switch state.phase {
        case .discharging:
            phase = "En décharge"
            timeLabel = "Temps restant"
            timeValue = remaining(state.minutesToEmpty)
        case .charging:
            phase = "En charge"
            timeLabel = "Charge complète dans"
            timeValue = remaining(state.minutesToFull)
        case .charged:
            phase = "Rechargée"
            timeLabel = "Temps restant"
            timeValue = Format.missing
        case .pluggedNotCharging:
            phase = "Branchée, charge en pause"
            timeLabel = "Temps restant"
            timeValue = Format.missing
        }
        let capacity: String
        if let percent = details.maximumCapacityPercent, let maximum = details.maximumCapacity {
            capacity = "\(Format.percent(percent)) (\(Format.integer(maximum))\(Format.space)mAh)"
        } else {
            capacity = "Indisponible"
        }
        let adapter: String
        if let watts = details.adapterWatts {
            adapter = "\(watts)\(Format.space)W"
        } else {
            adapter = state.isOnACPower ? "Puissance inconnue" : "Non branché"
        }
        return [
            .header(title: "Batterie", value: Format.percent(state.percent)),
            .pair(label: "Alimentation", value: source),
            .pair(label: "État", value: phase),
            .pair(label: timeLabel, value: timeValue),
            .space(6),
            .pair(label: "Cycles", value: details.cycleCount.map { Format.integer($0) } ?? "Indisponible"),
            .pair(label: "Capacité maximale", value: capacity),
            .pair(label: "Température", value: details.temperature.map {
                "\(Format.decimal($0, decimals: 1))\(Format.space)°C"
            } ?? "Indisponible"),
            .pair(label: "Adaptateur", value: adapter),
        ]
    }

    /// Texte lu par les aides techniques.
    public static func spokenText(_ rows: [DetailRow]) -> String {
        rows.compactMap { row -> String? in
            switch row {
            case .header(let title, let value): return "\(title) : \(value)"
            case .pair(let label, let value): return "\(label) : \(value)"
            case .caption(let text): return text
            case .cores(let values, _, _):
                guard !values.isEmpty else { return nil }
                return values.enumerated()
                    .map { "cœur \($0.offset + 1) : \(Format.percent(Int(($0.element * 100).rounded())))" }
                    .joined(separator: ", ")
            case .space: return nil
            }
        }.joined(separator: ". ")
    }
}

/// Disposition des barres par cœur. Calcul pur, testé.
public struct CoreBarLayout: Equatable, Sendable {
    public struct Caption: Equatable, Sendable {
        public var text: String
        public var x: CGFloat
    }

    /// Rectangle de chaque barre, dans l'ordre d'affichage.
    public var bars: [CGRect]
    /// Numéro du cœur dessiné à chaque position.
    public var order: [Int]
    public var captions: [Caption]

    public static let barHeight: CGFloat = 30
    public static let barSpacing: CGFloat = 3
    public static let groupSpacing: CGFloat = 12
    public static let maximumBarWidth: CGFloat = 12

    public init(count: Int, groups: [CoreTopology.Group], origin: CGPoint, availableWidth: CGFloat) {
        // Sans topologie fiable : une seule série, sans libellé.
        let grouped = groups.flatMap(\.cores)
        let usable = !groups.isEmpty && grouped.sorted() == Array(0..<count)
        let series: [(name: String?, cores: [Int])] = usable
            ? groups.map { ($0.name, $0.cores) }
            : [(nil, Array(0..<max(0, count)))]
        let total = series.reduce(0) { $0 + $1.cores.count }
        guard total > 0 else {
            bars = []
            order = []
            captions = []
            return
        }
        // Largeur d'une barre pour un espacement donné, arrondie au point inférieur.
        func fitting(_ spacing: CGFloat, _ groupGap: CGFloat) -> CGFloat {
            let fixed = CGFloat(series.count - 1) * groupGap + CGFloat(total - series.count) * spacing
            return ((availableWidth - fixed) / CGFloat(total)).rounded(.down)
        }
        var spacing = Self.barSpacing
        var groupGap = Self.groupSpacing
        var barWidth = fitting(spacing, groupGap)
        // Beaucoup de cœurs (Mac Pro) : on resserre les espaces avant de renoncer à la lisibilité.
        if barWidth < 3 {
            spacing = 1
            groupGap = 6
            barWidth = fitting(spacing, groupGap)
        }
        if barWidth < 1 {
            spacing = 0
            groupGap = series.count > 1 ? 2 : 0
            barWidth = fitting(spacing, groupGap)
        }
        barWidth = min(Self.maximumBarWidth, max(1, barWidth))
        var frames: [CGRect] = []
        var indices: [Int] = []
        var labels: [Caption] = []
        var x = origin.x
        for (position, entry) in series.enumerated() {
            if position > 0 {
                x += groupGap - spacing
            }
            if let name = entry.name {
                labels.append(Caption(text: name, x: x))
            }
            for core in entry.cores {
                frames.append(CGRect(x: x, y: origin.y, width: barWidth, height: Self.barHeight))
                indices.append(core)
                x += barWidth + spacing
            }
        }
        bars = frames
        order = indices
        captions = labels
    }
}

/// Bloc d'informations en tête de menu, dessiné à la main. Il n'existe à l'écran que
/// pendant que le menu est ouvert, et ne se redessine que si ses lignes changent.
@MainActor
public final class DetailView: NSView {
    public static let width: CGFloat = 264
    static let inset: CGFloat = 14
    static let verticalPadding: CGFloat = 5

    public private(set) var drawCount = 0

    public var rows: [DetailRow] = [] {
        didSet {
            guard rows != oldValue else { return }
            let height = Self.height(of: rows)
            if height != frame.height {
                setFrameSize(NSSize(width: frame.width, height: height))
            }
            setAccessibilityLabel(DetailRows.spokenText(rows))
            needsDisplay = true
        }
    }

    public init() {
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 10))
        autoresizingMask = [.width]
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        nil
    }

    public override var isFlipped: Bool { true }

    static let labelFont = NSFont.menuFont(ofSize: 0)
    static let valueFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .regular)
    static let headerFont = NSFont.systemFont(ofSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .semibold)
    static let headerValueFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuFont(ofSize: 0).pointSize, weight: .semibold)
    static let captionFont = NSFont.systemFont(ofSize: 10)

    static func height(of row: DetailRow) -> CGFloat {
        switch row {
        case .header: return 22
        case .pair: return 19
        case .caption: return 16
        case .cores(_, _, let groups): return CoreBarLayout.barHeight + (groups.isEmpty ? 4 : 18)
        case .space(let height): return height
        }
    }

    public static func height(of rows: [DetailRow]) -> CGFloat {
        rows.reduce(verticalPadding * 2) { $0 + height(of: $1) }
    }

    public override func draw(_ dirtyRect: NSRect) {
        drawCount &+= 1
        let left = Self.inset
        let right = bounds.width - Self.inset
        var y = Self.verticalPadding
        for row in rows {
            switch row {
            case .header(let title, let value):
                draw(title, font: Self.headerFont, color: .labelColor, left: left, top: y + 2)
                draw(value, font: Self.headerValueFont, color: .labelColor, right: right, top: y + 2)
            case .pair(let label, let value):
                draw(label, font: Self.labelFont, color: .secondaryLabelColor, left: left, top: y + 1)
                draw(value, font: Self.valueFont, color: .labelColor, right: right, top: y + 1)
            case .caption(let text):
                draw(text, font: Self.labelFont, color: .secondaryLabelColor, left: left, top: y)
            case .cores(let values, let count, let groups):
                drawCores(values: values, count: count, groups: groups, top: y + 2, left: left, width: right - left)
            case .space:
                break
            }
            y += Self.height(of: row)
        }
    }

    private func draw(_ text: String, font: NSFont, color: NSColor, left: CGFloat, top: CGFloat) {
        (text as NSString).draw(at: NSPoint(x: left, y: top), withAttributes: [.font: font, .foregroundColor: color])
    }

    private func draw(_ text: String, font: NSFont, color: NSColor, right: CGFloat, top: CGFloat) {
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let width = ceil((text as NSString).size(withAttributes: attributes).width)
        (text as NSString).draw(at: NSPoint(x: right - width, y: top), withAttributes: attributes)
    }

    private func drawCores(values: [Double], count: Int, groups: [CoreTopology.Group], top: CGFloat, left: CGFloat, width: CGFloat) {
        let layout = CoreBarLayout(count: count, groups: groups, origin: CGPoint(x: left, y: top), availableWidth: width)
        let track = NSColor.labelColor.withAlphaComponent(0.12)
        let fill = NSColor.controlAccentColor
        for (position, frame) in layout.bars.enumerated() {
            let radius = min(2, frame.width / 2)
            let outline = NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius)
            track.setFill()
            outline.fill()
            let core = layout.order[position]
            guard core < values.count else { continue }
            let height = (frame.height * CGFloat(min(1, max(0, values[core])))).rounded()
            guard height > 0 else { continue }
            NSGraphicsContext.saveGraphicsState()
            outline.addClip()
            fill.setFill()
            // Vue retournée : le bas de la barre est à `maxY`.
            NSRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height).fill()
            NSGraphicsContext.restoreGraphicsState()
        }
        for caption in layout.captions {
            draw(caption.text, font: Self.captionFont, color: .secondaryLabelColor,
                 left: caption.x, top: top + CoreBarLayout.barHeight + 2)
        }
    }
}
