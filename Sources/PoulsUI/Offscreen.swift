import AppKit

/// Dessine une vue hors écran, dans une image en mémoire.
/// Sert aux tests de rendu et, dans l'essai accéléré, à exercer le dessin des menus.
/// Le tampon est réutilisé d'un dessin à l'autre tant que la taille ne change pas.
@MainActor
public final class OffscreenRenderer {
    private var context: CGContext?

    public init() {}

    /// Exécute le `draw(_:)` de la vue dans le tampon. Renvoie faux si la vue est vide.
    @discardableResult
    public func draw(_ view: NSView, scale: Int = 2) -> Bool {
        let factor = CGFloat(max(1, scale))
        let width = Int((view.bounds.width * factor).rounded(.up))
        let height = Int((view.bounds.height * factor).rounded(.up))
        guard width > 0, height > 0, width <= 8_192, height <= 8_192 else { return false }
        if context?.width != width || context?.height != height {
            context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )
        }
        guard let context else { return false }
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.saveGState()
        context.scaleBy(x: factor, y: factor)
        if view.isFlipped {
            context.translateBy(x: 0, y: view.bounds.height)
            context.scaleBy(x: 1, y: -1)
        }
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: view.isFlipped)
        // Les couleurs dynamiques (clair ou sombre) se résolvent selon l'apparence de la vue.
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.draw(view.bounds)
        }
        NSGraphicsContext.current = previous
        context.restoreGState()
        return true
    }

    public var image: CGImage? {
        context?.makeImage()
    }

    public func pngData() -> Data? {
        guard let image else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Composantes d'un pixel (rouge, vert, bleu, alpha), l'origine étant en haut à gauche.
    public func pixel(x: Int, y: Int) -> (red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8)? {
        guard let context, let data = context.data,
              x >= 0, y >= 0, x < context.width, y < context.height
        else { return nil }
        let offset = y * context.bytesPerRow + x * 4
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        return (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3])
    }

    public var pixelSize: (width: Int, height: Int) {
        (context?.width ?? 0, context?.height ?? 0)
    }
}
