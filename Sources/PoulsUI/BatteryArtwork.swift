import AppKit
import CoreText
import PoulsCore

/// Texte et symboles opaques, contour plus léger. Les niveaux de couleur
/// sont adaptés au fond clair ou sombre de la barre de menus.
struct BatteryPalette: Sendable {
    let ink: CGColor
    let outline: CGColor
    let levels: [BatteryLevelColor: CGColor]

    func level(_ color: BatteryLevelColor) -> CGColor {
        levels[color] ?? ink
    }

    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> CGColor {
        CGColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
    }

    static let light = BatteryPalette(
        ink: CGColor(gray: 0, alpha: 1),
        outline: CGColor(gray: 0, alpha: 0.7),
        levels: [
            .green: rgb(17, 126, 34), .blue: rgb(0, 104, 226), .yellow: rgb(140, 102, 0),
            .orange: rgb(184, 77, 0), .red: rgb(214, 33, 28), .pink: rgb(203, 34, 115),
        ]
    )

    static let dark = BatteryPalette(
        ink: CGColor(gray: 1, alpha: 1),
        outline: CGColor(gray: 1, alpha: 0.5),
        levels: [
            .green: rgb(52, 255, 0), .blue: rgb(77, 163, 255), .yellow: rgb(255, 214, 10),
            .orange: rgb(255, 149, 0), .red: rgb(255, 112, 104), .pink: rgb(255, 105, 170),
        ]
    )
}

/// Dessin partagé par la barre des menus et les aperçus des réglages.
final class BatteryArtwork {
    // MARK: - Mesures

    /// Marge de chaque côté. Le système en ajoute déjà huit points autour d'un élément.
    static let inset: CGFloat = 1
    /// Entre le texte et la pile.
    static let gap: CGFloat = 5.5
    /// Corps de la pile, espace et borne.
    static let cellWidth = CGFloat(GlyphMetrics.batteryBodyWidth) + 3
    /// Place d'un symbole affiché sans la pile.
    static let symbolWidth: CGFloat = 10
    // Polices et tracés sont immuables, donc partagés sans risque entre fils d'exécution.
    /// Deux lignes de texte, ou une seule, plus grande.
    nonisolated(unsafe) static let smallFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
    nonisolated(unsafe) static let largeFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    /// Places réservées aux textes les plus larges d'un état.
    private struct Slots {
        let clock: CGFloat
        let hundred: CGFloat
        let ninety: CGFloat

        init(font: NSFont) {
            clock = BarLayout.width(of: "88:88", font: font)
            hundred = BarLayout.width(of: Format.tightPercent(100), font: font)
            ninety = BarLayout.width(of: Format.tightPercent(88), font: font)
        }

        func width(for state: BatteryDisplayState) -> CGFloat {
            var result: CGFloat = 0
            if case .time = state.lead {
                result = clock
            }
            if state.percent != nil {
                result = max(result, state.reservesHundred ? hundred : ninety)
            }
            return result
        }
    }

    private static let smallSlots = Slots(font: smallFont)
    private static let largeSlots = Slots(font: largeFont)

    private struct Layout {
        /// Bord droit du texte, qui s'appuie sur la pile.
        var textRight: CGFloat
        var artworkLeft: CGFloat
        var width: CGFloat
    }

    /// La largeur dépend de l'état de la batterie et de l'apparence choisie, jamais de la
    /// valeur : la place des textes les plus larges (« 88:88 », « 100% ») est réservée.
    private static func layout(for state: BatteryDisplayState) -> Layout {
        let isDouble = state.lead != nil && state.percent != nil
        let text = (isDouble ? smallSlots : largeSlots).width(for: state)
        let artwork = state.showsCell ? cellWidth : (state.symbol == .nothing ? 0 : symbolWidth)
        // Largeurs entières : la pile tombe sur des pixels entiers à toute échelle.
        guard artwork > 0 else {
            let right = inset + ceil(text)
            return Layout(textRight: right, artworkLeft: right, width: right + inset)
        }
        let left = inset + (text > 0 ? ceil(text + gap) : 0)
        return Layout(textRight: left - gap, artworkLeft: left, width: left + artwork + inset)
    }

    static func width(for state: BatteryDisplayState) -> CGFloat {
        layout(for: state).width
    }

    // MARK: - Dessin

    private let smallLead = TextLine(font: BatteryArtwork.smallFont)
    private let smallPercent = TextLine(font: BatteryArtwork.smallFont)
    private let large = TextLine(font: BatteryArtwork.largeFont)

    /// Dessine l'élément depuis le bord gauche, centré dans `height`. `scale` : pixels par point.
    func draw(_ state: BatteryDisplayState, in context: CGContext, height: CGFloat, scale: CGFloat, palette: BatteryPalette) {
        let layout = Self.layout(for: state)
        let bodyHeight = CGFloat(GlyphMetrics.batteryBodyHeight)
        let body = CGRect(
            x: layout.artworkLeft,
            y: BarLayout.glyphOrigin(in: height, glyphHeight: bodyHeight, scale: scale),
            width: CGFloat(GlyphMetrics.batteryBodyWidth), height: bodyHeight
        )
        func snap(_ value: CGFloat) -> CGFloat {
            (value * scale).rounded() / scale
        }

        context.setFillColor(palette.ink)
        switch (state.lead, state.percent) {
        case (nil, nil):
            break
        case (let lead?, let percent?):
            // Onze points entre les deux lignes, autour du milieu de la pile.
            let top = snap(body.midY + 2)
            smallPercent.set(Format.tightPercent(percent))
            let left = smallPercent.draw(in: context, rightEdge: layout.textRight, baseline: snap(body.midY - 9), scale: scale)
            switch lead {
            case .time(let minutes):
                smallLead.set(Format.clock(minutes: minutes))
                smallLead.draw(in: context, rightEdge: layout.textRight, baseline: top, scale: scale)
            case .pause:
                Self.drawPause(in: context, center: left + smallPercent.width / 2, bottom: snap(body.midY + 1.5), scale: scale)
            }
        case (.pause?, nil):
            Self.drawPause(in: context, center: layout.textRight - 3.5, bottom: snap(body.midY - 3.5), scale: scale)
        case (.time(let minutes)?, nil):
            large.set(Format.clock(minutes: minutes))
            drawLarge(in: context, layout: layout, body: body, scale: scale)
        case (nil, let percent?):
            large.set(Format.tightPercent(percent))
            drawLarge(in: context, layout: layout, body: body, scale: scale)
        }

        if state.showsCell {
            Self.drawCell(state, body: body, in: context, scale: scale, palette: palette)
        }
        if state.symbol != .nothing {
            let center = CGPoint(x: state.showsCell ? body.midX : body.minX + Self.symbolWidth / 2, y: body.midY)
            Self.drawSymbol(state.symbol, hollow: state.plugIsHollow, center: center,
                            knocksOut: state.showsCell, in: context, color: palette.ink)
        }
    }

    private func drawLarge(in context: CGContext, layout: Layout, body: CGRect, scale: CGFloat) {
        let baseline = body.midY - (Self.largeFont.capHeight / 2 * scale).rounded() / scale
        large.draw(in: context, rightEdge: layout.textRight, baseline: baseline, scale: scale)
    }

    private static func drawPause(in context: CGContext, center: CGFloat, bottom: CGFloat, scale: CGFloat) {
        // Deux barres de 2 points, séparées de 3, hautes comme les chiffres.
        let left = ((center - 3.5) * scale).rounded() / scale
        for x in [left, left + 5] {
            context.addPath(CGPath(roundedRect: CGRect(x: x, y: bottom, width: 2, height: 7),
                                   cornerWidth: 1, cornerHeight: 1, transform: nil))
        }
        context.fillPath()
    }

    private static func drawCell(_ state: BatteryDisplayState, body: CGRect, in context: CGContext, scale: CGFloat, palette: BatteryPalette) {
        context.setStrokeColor(palette.outline)
        context.setLineWidth(1)
        context.addPath(CGPath(roundedRect: body.insetBy(dx: 0.5, dy: 0.5), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
        context.strokePath()

        // Borne : un segment de disque de 2 points sur 5.
        context.setFillColor(palette.outline)
        let terminal = CGRect(x: body.maxX + 1, y: body.midY - 2.5, width: 2, height: 5)
        context.saveGState()
        context.clip(to: terminal)
        context.fillEllipse(in: CGRect(x: terminal.maxX - 5, y: terminal.minY, width: 5, height: 5))
        context.restoreGState()

        guard state.fillLevel > 0 else { return }
        // Un point et demi de vide entre le contour et le niveau ; un point si l'écran n'a pas de demi-point.
        let inset: CGFloat = scale >= 2 ? 2.5 : 2
        let inner = body.insetBy(dx: inset, dy: inset)
        let fraction = CGFloat(state.fillLevel) / CGFloat(GlyphMetrics.batteryFillLevels)
        let width = max(1 / scale, (inner.width * fraction * scale).rounded() / scale)
        // Le rayon ne doit jamais dépasser la moitié d'un côté.
        let radius = min(1, width / 2)
        context.setFillColor(palette.level(state.levelColor))
        context.addPath(CGPath(
            roundedRect: CGRect(x: inner.minX, y: inner.minY, width: width, height: inner.height),
            cornerWidth: radius, cornerHeight: radius, transform: nil
        ))
        context.fillPath()
    }

    /// `knocksOut` : efface d'abord un liseré d'un point et quart autour du symbole, pour
    /// qu'il se détache du niveau et du contour quelle que soit la couleur de la barre.
    private static func drawSymbol(_ symbol: BatterySymbol, hollow: Bool, center: CGPoint, knocksOut: Bool,
                                   in context: CGContext, color: CGColor) {
        let path = symbol == .bolt ? boltPath : plugPath
        context.saveGState()
        context.translateBy(x: center.x, y: center.y)
        if knocksOut {
            context.setBlendMode(.clear)
            context.setLineWidth(2.5)
            context.setLineJoin(.round)
            context.addPath(path)
            context.drawPath(using: .fillStroke)
            context.setBlendMode(.normal)
        }
        context.setFillColor(color)
        context.addPath(path)
        context.fillPath()
        if hollow {
            context.setBlendMode(.clear)
            context.fillEllipse(in: CGRect(x: -1.2, y: -1.2, width: 2.4, height: 2.4))
        }
        context.restoreGState()
    }

    // MARK: - Tracés, centrés sur l'origine

    /// Éclair de 9 points sur 14,5, symétrique par rapport à son centre.
    nonisolated(unsafe) static let boltPath: CGPath = {
        let half: [(CGFloat, CGFloat)] = [(1.45, 7.22), (2.1, 7.22), (0.62, 1.22), (4.5, 1.22), (4.5, 0.72)]
        let path = CGMutablePath()
        path.addLines(between: (half + half.map { (-$0.0, -$0.1) }).map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
        return path
    }()

    /// Prise vue de face : deux broches arrondies, un corps en coupe, un cordon.
    nonisolated(unsafe) static let plugPath: CGPath = {
        let path = CGMutablePath()
        for x in [CGFloat(-3.06), 0.61] {
            path.addRoundedRect(in: CGRect(x: x, y: 2.5, width: 2.45, height: 4.8), cornerWidth: 1.2, cornerHeight: 1.2)
        }
        // Même sens de parcours que les broches : la règle de remplissage réunit les tracés.
        path.move(to: CGPoint(x: 4.35, y: 3.67))
        path.addLine(to: CGPoint(x: -4.35, y: 3.67))
        path.addQuadCurve(to: CGPoint(x: -4.89, y: 3.13), control: CGPoint(x: -4.89, y: 3.67))
        path.addLine(to: CGPoint(x: -4.89, y: 1.9))
        path.addCurve(to: CGPoint(x: -2.3, y: -2.75), control1: CGPoint(x: -4.89, y: -0.65), control2: CGPoint(x: -3.75, y: -1.75))
        path.addCurve(to: CGPoint(x: -1.22, y: -4.5), control1: CGPoint(x: -1.75, y: -3.15), control2: CGPoint(x: -1.22, y: -3.7))
        path.addLine(to: CGPoint(x: -1.22, y: -7.33))
        path.addLine(to: CGPoint(x: 1.22, y: -7.33))
        path.addLine(to: CGPoint(x: 1.22, y: -4.5))
        path.addCurve(to: CGPoint(x: 2.3, y: -2.75), control1: CGPoint(x: 1.22, y: -3.7), control2: CGPoint(x: 1.75, y: -3.15))
        path.addCurve(to: CGPoint(x: 4.89, y: 1.9), control1: CGPoint(x: 3.75, y: -1.75), control2: CGPoint(x: 4.89, y: -0.65))
        path.addLine(to: CGPoint(x: 4.89, y: 3.13))
        path.addQuadCurve(to: CGPoint(x: 4.35, y: 3.67), control: CGPoint(x: 4.89, y: 3.67))
        path.closeSubpath()
        return path
    }()
}
