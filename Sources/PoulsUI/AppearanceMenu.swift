import AppKit
import PoulsCore

extension BatteryState.Phase {
    var title: String {
        switch self {
        case .charging: "En charge"
        case .discharging: "Sur batterie"
        case .pluggedNotCharging: "En pause"
        case .charged: "Rechargée"
        }
    }

    /// Valeurs montrées par les aperçus du menu.
    var sample: BatteryState {
        switch self {
        case .charging: BatteryState(percent: 76, isOnACPower: true, isCharging: true, isCharged: false, minutesToEmpty: nil, minutesToFull: 52)
        case .discharging: BatteryState(percent: 44, isOnACPower: false, isCharging: false, isCharged: false, minutesToEmpty: 142, minutesToFull: nil)
        case .pluggedNotCharging: BatteryState(percent: 80, isOnACPower: true, isCharging: false, isCharged: false, minutesToEmpty: nil, minutesToFull: nil)
        case .charged: BatteryState(percent: 100, isOnACPower: true, isCharging: false, isCharged: true, minutesToEmpty: nil, minutesToFull: nil)
        }
    }
}

extension BatteryText {
    var title: String {
        switch self {
        case .timeAndPercent: "Durée et pourcentage"
        case .pauseAndPercent: "Symbole pause et pourcentage"
        case .percent: "Pourcentage seul"
        case .time: "Durée seule"
        case .nothing: "Aucun"
        }
    }
}

extension BatterySymbol {
    var title: String {
        switch self {
        case .bolt: "Éclair"
        case .plug: "Prise"
        case .nothing: "Aucun"
        }
    }
}

extension BatteryLevelColor {
    var title: String {
        switch self {
        case .automatic: "Automatique (celle du texte)"
        case .green: "Vert"
        case .blue: "Bleu"
        case .yellow: "Jaune"
        case .orange: "Orange"
        case .red: "Rouge"
        case .pink: "Rose"
        }
    }
}

/// Images des menus d'apparence. Dessinées à la demande, dans l'apparence claire ou sombre
/// du menu, sans copie gardée en mémoire. AppKit peut appeler ce dessin hors du fil
/// principal : rien ici n'en dépend.
enum BatteryPreview {
    static let height: CGFloat = 22

    /// L'élément tel qu'il apparaîtrait dans cet état. Les quatre aperçus ont la même largeur,
    /// pile à droite, pour que les titres du menu restent alignés.
    static func image(for phase: BatteryState.Phase, appearances: BatteryAppearances) -> NSImage {
        let states = BatteryState.Phase.allCases.map { BatteryDisplayState(state: $0.sample, appearances: appearances) }
        let width = states.map(BatteryArtwork.width(for:)).max() ?? 0
        let state = BatteryDisplayState(state: phase.sample, appearances: appearances)
        return image(size: NSSize(width: width, height: height)) { context, scale, palette in
            context.translateBy(x: width - BatteryArtwork.width(for: state), y: 0)
            BatteryArtwork().draw(state, in: context, height: height, scale: scale, palette: palette)
        }
    }

    /// Pastille de la couleur, à côté de son nom.
    static func swatch(_ color: BatteryLevelColor) -> NSImage {
        image(size: NSSize(width: 12, height: 12)) { context, _, palette in
            context.setFillColor(palette.level(color))
            context.fillEllipse(in: CGRect(x: 1, y: 1, width: 10, height: 10))
        }
    }

    private static func image(size: NSSize, _ draw: @escaping @Sendable (CGContext, CGFloat, BatteryPalette) -> Void) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let scale = max(1, abs(context.userSpaceToDeviceSpaceTransform.a).rounded())
            // Calque à part : le détourage du symbole efface l'aperçu, pas le fond du menu.
            context.saveGState()
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            draw(context, scale, dark ? .dark : .light)
            context.endTransparencyLayer()
            context.restoreGState()
            return true
        }
        image.cacheMode = .never
        return image
    }
}

extension AppController {
    /// « Apparence de la batterie » : un sous-menu par état, avec son aperçu.
    func appearanceItem() -> NSMenuItem {
        let menu = NSMenu(title: "Apparence de la batterie")
        for phase in BatteryState.Phase.allCases {
            let item = NSMenuItem(title: phase.title, action: nil, keyEquivalent: "")
            // Vide pour l'instant : `fillAppearanceMenu` le remplit à sa première ouverture.
            let submenu = NSMenu(title: phase.title)
            submenu.identifier = NSUserInterfaceItemIdentifier(Self.appearanceMenuPrefix + phase.key)
            submenu.delegate = self
            item.submenu = submenu
            menu.addItem(item)
            previewItems.append((phase, item))
        }
        menu.addItem(.separator())
        menu.addItem(commandItem("Rétablir l\u{2019}apparence par défaut", .resetBatteryAppearance))
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static let appearanceMenuPrefix = "apparence."

    /// Remplit le sous-menu d'un état quand on le déroule pour la première fois. Les créer
    /// tous au lancement, dans les deux menus, coûterait près d'un mégaoctet en permanence.
    func fillAppearanceMenu(_ menu: NSMenu) {
        guard menu.items.isEmpty, let identifier = menu.identifier?.rawValue,
              identifier.hasPrefix(Self.appearanceMenuPrefix),
              let phase = BatteryState.Phase(key: String(identifier.dropFirst(Self.appearanceMenuPrefix.count)))
        else { return }
        menu.addItem(.sectionHeader(title: "Texte"))
        for text in BatteryText.choices(for: phase) {
            menu.addItem(commandItem(text.title, .batteryText(phase, text)))
        }
        menu.addItem(.sectionHeader(title: "Pile"))
        menu.addItem(commandItem("Afficher la pile", .batteryCell(phase)))
        menu.addItem(.sectionHeader(title: "Symbole"))
        for symbol in BatterySymbol.allCases {
            menu.addItem(commandItem(symbol.title, .batterySymbol(phase, symbol)))
        }
        menu.addItem(.sectionHeader(title: "Couleur du niveau"))
        for color in BatteryLevelColor.allCases {
            let item = commandItem(color.title, .batteryLevelColor(phase, color))
            item.image = swatches[color]
            menu.addItem(item)
        }
        if phase == .discharging {
            // Simple rappel, non cliquable.
            menu.addItem(NSMenuItem(title: "Toujours rouge à \(Format.percent(BatteryDisplayState.lowThreshold)) et moins",
                                    action: nil, keyEquivalent: ""))
        }
    }

    /// Accorde les aperçus avec les réglages. Appelé au lancement, puis seulement quand
    /// l'apparence change.
    func refreshPreviews() {
        guard previewedAppearances != settings.battery else { return }
        previewedAppearances = settings.battery
        for (phase, item) in previewItems {
            item.image = BatteryPreview.image(for: phase, appearances: settings.battery)
        }
    }
}
