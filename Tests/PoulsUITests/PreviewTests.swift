import AppKit
import PoulsCore
import XCTest
@testable import PoulsUI

/// Aperçu du README, hors écran et sans lecture du matériel ou des réglages.
@MainActor
final class PreviewTests: XCTestCase {
    func testReadmePreview() throws {
        let bars: [UInt8] = [1, 2, 1, 1, 3, 5, 4, 3, 1, 2, 1, 1, 2, 6, 8, 12,
                             11, 9, 6, 3, 4, 3, 2, 2, 1, 3, 4, 8, 9, 7, 6, 5]
        let cpu = Rendering.cpuView(CPUDisplayState(
            style: .graph, showsText: true, percent: 35, barLevel: 0, columns: bars
        ), dark: true)
        let battery = Rendering.batteryView(Rendering.battery(76, ac: true, charging: true, toFull: 52), dark: true)
        let processor = DetailView()
        let power = DetailView()
        processor.appearance = Rendering.appearance(dark: true)
        power.appearance = Rendering.appearance(dark: true)
        processor.rows = DetailRows.cpu(
            usage: CPUUsage(user: 0.26, system: 0.09, idle: 0.65),
            cores: [0.65, 0.38, 0.42, 0.7, 0.12, 0.22, 0.08, 0.23], coreCount: 8,
            topology: CoreTopology(groups: [
                .init(name: "économes", cores: [0, 1, 2, 3]),
                .init(name: "performants", cores: [4, 5, 6, 7]),
            ]),
            load: (1.25, 1.50, 1.75), uptimeSeconds: 100_800
        )
        power.rows = DetailRows.battery(
            state: Rendering.state(76, ac: true, charging: true, toFull: 52),
            details: BatteryDetails(cycleCount: 120, designCapacity: 8_000, maximumCapacity: 7_600,
                                    temperature: 30, adapterWatts: 60)
        )

        let width = DetailView.width + 16
        let height = max(processor.bounds.height, power.bounds.height) + 18
        let canvas = CGSize(width: 2 * width + 64, height: height + 96)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: Int(canvas.width) * 2, height: Int(canvas.height) * 2,
            bitsPerComponent: 8, bytesPerRow: 0, space: try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.scaleBy(x: 2, y: 2)
        let colors = [CGColor(srgbRed: 0.08, green: 0.19, blue: 0.27, alpha: 1),
                      CGColor(srgbRed: 0.15, green: 0.43, blue: 0.46, alpha: 1)]
        let gradient = try XCTUnwrap(CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                                colors: colors as CFArray, locations: nil))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: canvas.width, y: canvas.height), options: [])
        func panel(_ rect: CGRect, radius: CGFloat) {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
            context.setFillColor(CGColor(srgbRed: 0.075, green: 0.10, blue: 0.14, alpha: 0.83))
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.18))
            context.setLineWidth(0.5)
            context.drawPath(using: .fillStroke)
        }
        func place(_ view: NSView, center: CGFloat, y: CGFloat) throws {
            let image = try XCTUnwrap(Rendered(view).renderer.image)
            context.draw(image, in: CGRect(x: (center - view.bounds.width / 2).rounded(), y: y,
                                           width: view.bounds.width, height: view.bounds.height))
        }
        panel(CGRect(x: 24, y: height + 36, width: canvas.width - 48, height: 36), radius: 12)
        for (index, item) in [processor, power].enumerated() {
            let x = 24 + CGFloat(index) * (width + 16)
            panel(CGRect(x: x, y: 24, width: width, height: height), radius: 14)
            try place(index == 0 ? cpu : battery, center: x + width / 2, y: height + 43)
            try place(item, center: x + width / 2, y: 24 + height - 9 - item.bounds.height)
        }
        let preview = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        try Rendering.write(preview.representation(using: .png, properties: [:]), name: "pouls.png")
    }
}
