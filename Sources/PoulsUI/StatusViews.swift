import AppKit
import CoreText
import PoulsCore

/// Couleurs de l'élément processeur, selon que la barre de menus est claire ou sombre.
/// Monochrome, comme les éléments du système. Celles de la batterie sont dans `BatteryPalette`.
@MainActor
struct Palette {
    let primary: CGColor
    let track: CGColor

    static let light = Palette(primary: CGColor(gray: 0, alpha: 0.88), track: CGColor(gray: 0, alpha: 0.14))
    static let dark = Palette(primary: CGColor(gray: 1, alpha: 0.95), track: CGColor(gray: 1, alpha: 0.2))
}

/// Mesures et texte de la barre, en points.
enum BarLayout {
    /// Marge à gauche et à droite de l'élément processeur.
    static let inset: CGFloat = 4
    /// Espace entre deux composants d'un même élément.
    static let gap: CGFloat = 4
    /// Chiffres à chasse fixe : la largeur d'un nombre ne dépend pas de ses chiffres.
    nonisolated(unsafe) static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    /// La couleur du texte vient du contexte graphique : la même ligne sert en clair et en sombre.
    static func attributes(_ font: NSFont) -> CFDictionary {
        [
            kCTFontAttributeName: font,
            kCTForegroundColorFromContextAttributeName: true,
        ] as [CFString: Any] as CFDictionary
    }

    static func makeLine(_ string: String, attributes: CFDictionary) -> CTLine {
        CTLineCreateWithAttributedString(
            CFAttributedStringCreate(kCFAllocatorDefault, string as CFString, attributes)
        )
    }

    static func width(of string: String, font: NSFont) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(makeLine(string, attributes: attributes(font)), nil, nil, nil))
    }

    /// Place fixe du pourcentage du processeur : toujours celle de « 100 % ».
    static let percentSlot = ceil(width(of: Format.barPercent(100), font: font))

    /// Ligne de base qui centre la hauteur des chiffres, alignée sur un pixel physique.
    static func baseline(in height: CGFloat, scale: CGFloat) -> CGFloat {
        (((height - font.capHeight) / 2) * scale).rounded() / scale
    }

    /// Bas d'un pictogramme de hauteur donnée, centré et aligné sur un pixel physique.
    static func glyphOrigin(in height: CGFloat, glyphHeight: CGFloat, scale: CGFloat) -> CGFloat {
        (((height - glyphHeight) / 2) * scale).rounded() / scale
    }
}

/// Une ligne de texte Core Text, recréée seulement quand la chaîne change.
final class TextLine {
    private let attributes: CFDictionary
    private var string: String?
    private var line: CTLine?
    private(set) var width: CGFloat = 0

    init(font: NSFont) {
        attributes = BarLayout.attributes(font)
    }

    func set(_ next: String) {
        guard next != string else { return }
        string = next
        let created = BarLayout.makeLine(next, attributes: attributes)
        line = created
        width = CGFloat(CTLineGetTypographicBounds(created, nil, nil, nil))
    }

    func draw(in context: CGContext, rightEdge: CGFloat, baseline: CGFloat) {
        guard let line else { return }
        context.textPosition = CGPoint(x: rightEdge - width, y: baseline)
        CTLineDraw(line, context)
    }

    /// Variante calée sur un pixel entier : des chiffres petits y gagnent en netteté.
    /// Renvoie le bord gauche du texte.
    @discardableResult
    func draw(in context: CGContext, rightEdge: CGFloat, baseline: CGFloat, scale: CGFloat) -> CGFloat {
        let left = ((rightEdge - width) * scale).rounded(.down) / scale
        draw(in: context, rightEdge: left + width, baseline: baseline)
        return left
    }
}

/// Base des deux éléments de la barre : une vue transparente posée dans le bouton du
/// `NSStatusItem`, qui ne se redessine que lorsqu'on le lui demande.
///
/// Le dessin va dans un tampon réutilisé, puis dans un sous-calque qui appartient à la vue.
/// Deux chemins y mènent (voir `RedrawPlanner`) : le remplacement direct du contenu du
/// sous-calque, et le passage par AppKit (`needsDisplay`, puis `updateLayer`).
@MainActor
public class StatusElementView: NSView {
    /// Nombre d'exécutions réelles du dessin. Sert aux mesures et aux tests.
    public private(set) var drawCount = 0
    /// Mises à jour directes du calque et passages complets par AppKit demandés par `show`.
    public private(set) var directUpdates = 0
    public private(set) var completeUpdates = 0
    /// Redessins dus au support et non à l'état : apparence, échelle, taille.
    public private(set) var supportUpdates = 0
    /// Vrai quand un seul écran est branché : les répliques d'AppKit ne sont alors pas
    /// affichées en continu. Faux par défaut, le choix toujours correct.
    public var directUpdatesAllowed = false
    private var planner = RedrawPlanner()
    private let glyph = CALayer()
    private var buffer: CGContext?
    /// Pixels physiques par point.
    public private(set) var pixelScale = 2
    /// Valeur lue par les aides techniques. Calculée seulement quand on la demande :
    /// elle ne coûte rien tant que personne ne l'interroge.
    var spokenValue: (() -> String?)?
    private(set) var palette = Palette.light
    private(set) var isDark = false

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        // Pas de redessin automatique au redimensionnement : seulement sur demande.
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        // Aucune animation implicite : le nouveau contenu remplace l'ancien d'un coup.
        glyph.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "contentsScale": NSNull()]
        glyph.contentsScale = CGFloat(pixelScale)
        glyph.frame = bounds
        layer?.addSublayer(glyph)
        refreshPalette()
    }

    @available(*, unavailable)
    public required init?(coder: NSCoder) {
        nil
    }

    public override var isOpaque: Bool { false }

    /// Les clics traversent la vue et atteignent le bouton, qui ouvre le menu.
    public override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    public override func isAccessibilityElement() -> Bool {
        true
    }

    public override func accessibilityRole() -> NSAccessibility.Role? {
        .staticText
    }

    public override func accessibilityValue() -> Any? {
        spokenValue?()
    }

    /// Renvoie vrai si la palette a changé. Toutes les apparences se ramènent à deux palettes.
    @discardableResult
    private func refreshPalette() -> Bool {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        guard dark != isDark else { return false }
        isDark = dark
        palette = dark ? .dark : .light
        return true
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if refreshPalette() {
            supportDidChange()
        }
    }

    /// Le support a changé : le même état donne d'autres pixels.
    private func supportDidChange() {
        supportUpdates += 1
        needsDisplay = true
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        adoptWindowScale()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        adoptWindowScale()
    }

    private func adoptWindowScale() {
        guard let window else { return }
        setPixelScale(Int(window.backingScaleFactor.rounded()))
    }

    /// Public pour les tests et le rendu hors écran, où la vue n'a pas de fenêtre.
    public func setPixelScale(_ scale: Int) {
        let next = max(1, scale)
        guard next != pixelScale else { return }
        pixelScale = next
        glyph.contentsScale = CGFloat(next)
        // L'état affiché ne dépend pas de l'échelle ; seul l'alignement sur les pixels change.
        supportDidChange()
    }

    public override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed {
            glyph.frame = bounds
            supportDidChange()
        }
    }

    /// Suite à donner à un état proposé. `changed` vient de `DisplayLatch`.
    func update(changed: Bool, now: Double) {
        switch planner.plan(changed: changed, directAllowed: directUpdatesAllowed, now: now) {
        case .none:
            break
        case .direct:
            directUpdates += 1
            refreshContents()
        case .complete:
            completeUpdates += 1
            needsDisplay = true
        }
    }

    public override var wantsUpdateLayer: Bool { true }

    /// Chemin d'AppKit : appelé pour l'élément lui-même, puis pour chacune de ses répliques,
    /// parfois sous une autre apparence (claire ou sombre).
    public override func updateLayer() {
        refreshContents()
    }

    /// Dessine l'état courant dans le tampon et le donne au sous-calque.
    private func refreshContents() {
        let scale = CGFloat(pixelScale)
        let width = Int((bounds.width * scale).rounded(.up))
        let height = Int((bounds.height * scale).rounded(.up))
        guard width > 0, height > 0, width <= 4_096, height <= 4_096 else { return }
        if buffer?.width != width || buffer?.height != height {
            buffer = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        }
        guard let buffer else { return }
        drawCount += 1
        buffer.clear(CGRect(x: 0, y: 0, width: width, height: height))
        buffer.saveGState()
        buffer.scaleBy(x: scale, y: scale)
        render(in: buffer)
        buffer.restoreGState()
        glyph.contents = buffer.makeImage()
    }

    /// Même dessin, dans le contexte courant : sert au rendu hors écran des tests.
    public override func draw(_ dirtyRect: NSRect) {
        drawCount += 1
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        render(in: context)
    }

    /// Dessin propre à chaque élément.
    func render(in context: CGContext) {}
}

/// Élément processeur : pourcentage, jauge ou graphique d'historique.
@MainActor
public final class CPUStatusView: StatusElementView {
    private var latch = DisplayLatch<CPUDisplayState>()
    private let text = TextLine(font: BarLayout.font)
    private var trackPath: CGPath?
    private var trackRect = CGRect.null
    private var columnRects: [CGRect] = []

    /// Largeur de l'élément. Elle dépend du style, jamais de la valeur : la barre de
    /// menus n'est pas remise en page quand l'usage change.
    public static func width(style: CPUStyle, showsPercent: Bool) -> CGFloat {
        let glyph: CGFloat
        switch style {
        case .text: return BarLayout.inset * 2 + BarLayout.percentSlot
        case .bar: glyph = CGFloat(GlyphMetrics.barWidth)
        case .graph: glyph = CGFloat(GlyphMetrics.graphColumns)
        }
        return BarLayout.inset * 2 + glyph + (showsPercent ? BarLayout.gap + BarLayout.percentSlot : 0)
    }

    /// Propose un état. Rien n'est redessiné s'il est identique à celui déjà à l'écran.
    @discardableResult
    public func show(_ state: CPUDisplayState, now: Double = SystemInfo.monotonicSeconds()) -> Bool {
        let changed = latch.offer(state)
        update(changed: changed, now: now)
        return changed
    }

    public var displayedState: CPUDisplayState? { latch.displayed }
    public var redrawsRequested: Int { latch.accepted }
    public var redrawsAvoided: Int { latch.skipped }

    private func track(for rect: CGRect, radius: CGFloat) -> CGPath {
        if let trackPath, rect == trackRect {
            return trackPath
        }
        let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        trackPath = path
        trackRect = rect
        return path
    }

    override func render(in context: CGContext) {
        guard let state = latch.displayed else { return }
        let scale = CGFloat(pixelScale)
        let glyphHeight = CGFloat(GlyphMetrics.glyphHeight)
        let glyphY = BarLayout.glyphOrigin(in: bounds.height, glyphHeight: glyphHeight, scale: scale)
        // Le pictogramme est à droite, le pourcentage à sa gauche, aligné à droite : la
        // place libre d'un nombre court se confond avec la marge de l'élément.
        var rightEdge = bounds.maxX - BarLayout.inset

        switch state.style {
        case .text:
            break
        case .bar:
            let width = CGFloat(GlyphMetrics.barWidth)
            let rect = CGRect(x: rightEdge - width, y: glyphY, width: width, height: glyphHeight)
            let path = track(for: rect, radius: 2)
            context.setFillColor(palette.track)
            context.addPath(path)
            context.fillPath()
            if state.barLevel > 0 {
                context.saveGState()
                context.addPath(path)
                context.clip()
                context.setFillColor(palette.primary)
                context.fill(CGRect(x: rect.minX, y: rect.minY, width: width, height: CGFloat(state.barLevel)))
                context.restoreGState()
            }
            rightEdge = rect.minX - BarLayout.gap
        case .graph:
            let width = CGFloat(GlyphMetrics.graphColumns)
            let rect = CGRect(x: rightEdge - width, y: glyphY, width: width, height: glyphHeight)
            let path = track(for: rect, radius: 2.5)
            context.setFillColor(palette.track)
            context.addPath(path)
            context.fillPath()
            columnRects.removeAll(keepingCapacity: true)
            for (column, level) in state.columns.enumerated() where level > 0 {
                columnRects.append(CGRect(x: rect.minX + CGFloat(column), y: rect.minY, width: 1, height: CGFloat(level)))
            }
            if !columnRects.isEmpty {
                context.saveGState()
                context.addPath(path)
                context.clip()
                context.setFillColor(palette.primary)
                context.fill(columnRects)
                context.restoreGState()
            }
            rightEdge = rect.minX - BarLayout.gap
        }

        if state.showsText {
            text.set(Format.barPercent(state.percent))
            context.setFillColor(palette.primary)
            text.draw(in: context, rightEdge: rightEdge, baseline: BarLayout.baseline(in: bounds.height, scale: scale))
        }
    }
}

/// Élément batterie : durée et pourcentage sur deux lignes, pile à droite.
@MainActor
public final class BatteryStatusView: StatusElementView {
    private var latch = DisplayLatch<BatteryDisplayState>()
    private let artwork = BatteryArtwork()

    /// Largeur de l'élément. Elle dépend de l'état de la batterie et de l'apparence choisie,
    /// jamais de la valeur affichée.
    public static func width(for state: BatteryDisplayState) -> CGFloat {
        BatteryArtwork.width(for: state)
    }

    @discardableResult
    public func show(_ state: BatteryDisplayState, now: Double = SystemInfo.monotonicSeconds()) -> Bool {
        let changed = latch.offer(state)
        update(changed: changed, now: now)
        return changed
    }

    public var displayedState: BatteryDisplayState? { latch.displayed }
    public var redrawsRequested: Int { latch.accepted }
    public var redrawsAvoided: Int { latch.skipped }

    override func render(in context: CGContext) {
        guard let state = latch.displayed else { return }
        artwork.draw(state, in: context, height: bounds.height, scale: CGFloat(pixelScale),
                     palette: isDark ? .dark : .light)
    }
}
