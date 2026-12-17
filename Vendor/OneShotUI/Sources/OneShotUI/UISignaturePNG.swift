#if canImport(CoreGraphics) && canImport(ImageIO) && canImport(UniformTypeIdentifiers)
    import Foundation
    import CoreGraphics
    import ImageIO
    import UniformTypeIdentifiers

    /// Native PNG encoding of the exact source quadratic paths. No file dialog,
    /// filesystem, clipboard or JavaScript. Background, guide, cross and UI chrome
    /// remain transparent, matching canvas.toDataURL('image/png').
    public enum UISignaturePNG {
        public enum ExportError: Error { case invalidSize, invalidGeometry, bitmap, image, encoding }
        public static func data(
            _ signature: UISignaturePad.Snapshot, width: Double, height: Double,
            scale: Double = 2, ink: Ink = .text
        ) throws -> Data {
            guard width.isFinite, height.isFinite, width > 0, height > 0, scale.isFinite,
                [ink.r, ink.g, ink.b, ink.a].allSatisfy(\.isFinite)
            else { throw ExportError.invalidSize }
            let scale = min(2, max(1, scale))
            let pixelWidth = width * scale
            let pixelHeight = height * scale
            // Native bitmap/texture cap also bounds export memory (max64MiB RGBA).
            guard pixelWidth >= 1, pixelHeight >= 1, pixelWidth <= 4096, pixelHeight <= 4096 else {
                throw ExportError.invalidSize
            }
            guard
                signature.strokes.allSatisfy({ stroke in
                    stroke.points.allSatisfy {
                        ($0.x * width).isFinite && ($0.y * height).isFinite && $0.width.isFinite && $0.width > 0
                    }
                })
            else { throw ExportError.invalidGeometry }
            let columns = Int(pixelWidth)
            let rows = Int(pixelHeight)
            let space = CGColorSpace(name: CGColorSpace.sRGB)!
            guard
                let context = CGContext(
                    data: nil, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns * 4,
                    space: space,
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw ExportError.bitmap }
            context.clear(CGRect(x: 0, y: 0, width: columns, height: rows))
            context.translateBy(x: 0, y: Double(rows))
            context.scaleBy(x: scale, y: -scale)
            let color = CGColor(
                srgbRed: min(1, max(0, ink.r)), green: min(1, max(0, ink.g)), blue: min(1, max(0, ink.b)),
                alpha: min(1, max(0, ink.a)))
            context.setStrokeColor(color)
            context.setFillColor(color)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            func point(_ value: UISignaturePad.Point) -> CGPoint { CGPoint(x: value.x * width, y: value.y * height) }
            for stroke in signature.strokes {
                guard let first = stroke.points.first else { continue }
                if stroke.points.count == 1 {
                    let p = point(first)
                    let radius = first.width / 2
                    context.fillEllipse(
                        in: CGRect(x: p.x - radius, y: p.y - radius, width: radius * 2, height: radius * 2))
                    continue
                }
                for index in 1..<stroke.points.count {
                    let a = point(stroke.points[index - 1])
                    let b = point(stroke.points[index])
                    let previous = index >= 2 ? point(stroke.points[index - 2]) : nil
                    let start = previous.map { CGPoint(x: ($0.x + a.x) / 2, y: ($0.y + a.y) / 2) } ?? a
                    context.setLineWidth(stroke.points[index].width)
                    context.beginPath()
                    context.move(to: start)
                    context.addQuadCurve(to: CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2), control: a)
                    context.strokePath()
                }
            }
            guard let image = context.makeImage() else { throw ExportError.image }
            let bytes = NSMutableData()
            guard
                let destination = CGImageDestinationCreateWithData(
                    bytes as CFMutableData, UTType.png.identifier as CFString, 1, nil)
            else { throw ExportError.encoding }
            CGImageDestinationAddImage(destination, image, nil)
            guard CGImageDestinationFinalize(destination) else { throw ExportError.encoding }
            return bytes as Data
        }
        public static func dataURL(
            _ signature: UISignaturePad.Snapshot, width: Double, height: Double,
            scale: Double = 2, ink: Ink = .text
        ) throws -> String {
            "data:image/png;base64,"
                + (try data(signature, width: width, height: height, scale: scale, ink: ink)).base64EncodedString()
        }
    }

#endif
