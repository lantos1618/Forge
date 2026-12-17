import CoreGraphics
import OneShotUI

#if os(iOS)
    import UIKit
#else
    import AppKit
#endif

/// White alpha masks for icons: the SF Symbol named by `IconName.systemSymbolName`,
/// or a hand-drawn glyph for the icons that have none. The GPU applies the tint.
@MainActor enum MetalIconMask {
    static func draw(_ id: IconName, size: Double, scale: Double) -> CGContext? {
        let pixels = max(1, Int(ceil(size * scale)))
        guard
            let context = CGContext(
                data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: pixels * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let data = context.data
        else { return nil }
        if id == .spinner {
            // Cache the loading arc raster by size and scale. Animate its rotation.
            context.saveGState()
            context.scaleBy(x: Double(pixels) / 24, y: Double(pixels) / 24)
            context.setLineWidth(2.4)
            context.setLineCap(.round)
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.16))
            context.strokeEllipse(in: CGRect(x: 2.5, y: 2.5, width: 19, height: 19))
            context.setStrokeColor(CGColor(gray: 1, alpha: 1))
            context.addArc(
                center: CGPoint(x: 12, y: 12), radius: 9.5, startAngle: 0, endAngle: Double.pi * 1.5, clockwise: false)
            context.strokePath()
            context.restoreGState()
        } else if id == .confetti {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: Double(pixels) / 4, width: Double(pixels), height: Double(pixels) / 2))
        } else if id == .rocket {
            drawRocket(into: context, size: Double(pixels))
        } else {
            #if os(iOS)
                guard let symbol = id.systemSymbolName,
                    let image = UIImage(
                        systemName: symbol,
                        withConfiguration: UIImage.SymbolConfiguration(pointSize: size * scale, weight: .regular))?
                        .withTintColor(.white, renderingMode: .alwaysOriginal),
                    let cg = image.cgImage
                else { return nil }
            #else
                guard let symbol = id.systemSymbolName,
                    let image = NSImage(systemSymbolName: symbol, accessibilityDescription: id.rawValue),
                    let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
                else { return nil }
            #endif
            let ratio = min(Double(pixels) / Double(cg.width), Double(pixels) / Double(cg.height))
            let w = Double(cg.width) * ratio
            let h = Double(cg.height) * ratio
            context.draw(cg, in: CGRect(x: (Double(pixels) - w) / 2, y: (Double(pixels) - h) / 2, width: w, height: h))
        }
        let bytes = data.assumingMemoryBound(to: UInt8.self)
        for pixel in 0..<(pixels * pixels) {
            let alpha = bytes[pixel * 4 + 3]
            bytes[pixel * 4] = alpha
            bytes[pixel * 4 + 1] = alpha
            bytes[pixel * 4 + 2] = alpha
        }
        return context
    }
    private static func drawRocket(into context: CGContext, size: Double) {
        context.saveGState()
        context.scaleBy(x: size / 24, y: size / 24)
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setLineWidth(1.6)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.move(to: CGPoint(x: 8, y: 9))
        context.addCurve(to: CGPoint(x: 21, y: 21), control1: CGPoint(x: 9, y: 15), control2: CGPoint(x: 14, y: 21))
        context.addCurve(to: CGPoint(x: 15, y: 8), control1: CGPoint(x: 21, y: 14), control2: CGPoint(x: 19, y: 10))
        context.addLine(to: CGPoint(x: 8, y: 9))
        context.strokePath()
        context.strokeEllipse(in: CGRect(x: 13.5, y: 14, width: 3, height: 3))
        context.move(to: CGPoint(x: 9, y: 13))
        context.addLine(to: CGPoint(x: 5, y: 12))
        context.addLine(to: CGPoint(x: 3, y: 7))
        context.addLine(to: CGPoint(x: 8, y: 8))
        context.strokePath()
        context.move(to: CGPoint(x: 13, y: 8))
        context.addLine(to: CGPoint(x: 12, y: 4))
        context.addLine(to: CGPoint(x: 17, y: 3))
        context.addLine(to: CGPoint(x: 16, y: 9))
        context.strokePath()
        context.move(to: CGPoint(x: 7, y: 6))
        context.addLine(to: CGPoint(x: 3, y: 2))
        context.strokePath()
        context.restoreGState()
    }
}
