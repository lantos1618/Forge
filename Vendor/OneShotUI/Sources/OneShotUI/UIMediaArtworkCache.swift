import CoreGraphics
import Foundation

/// Explicit host preparation, outside model/layout/draw. Pixels use top-row-first
/// source coordinates and premultiplied RGBA8, including zero-alpha channels.
/// Source art is opaque; the same pixel format supports the cropper's exports.
public struct UIMediaArtworkCache: Sendable {
    private struct Entry: Sendable {
        let pixels: ImagePreviewPixels
        var used: UInt64
    }
    private var entries: [String: Entry] = [:], use: UInt64 = 0
    public let maximumBytes: Int, maximumCount: Int
    private(set) var preparationCount = 0, commandPreparationCount = 0
    public var cachedBytes: Int { entries.values.reduce(0) { $0 + $1.pixels.bytes.count } }
    public var cachedCount: Int { entries.count }
    public init(maximumBytes: Int = 64 * 1024 * 1024, maximumCount: Int = 64) {
        self.maximumBytes = max(0, min(64 * 1024 * 1024, maximumBytes))
        self.maximumCount = max(0, min(64, maximumCount))
    }
    public func pixels(forKey key: String) -> ImagePreviewPixels? { entries[key]?.pixels }
    public mutating func removeAll() { entries.removeAll(keepingCapacity: true) }
    public mutating func retain(keys: Set<String>) {
        entries = entries.filter { keys.contains($0.key) }
    }
    public mutating func prepare(_ recipe: UIMediaArtwork.Recipe) -> ImagePreviewPixels? {
        guard recipe.isValid, maximumCount > 0 else { return nil }
        use &+= 1
        if var entry = entries[recipe.key] {
            entry.used = use
            entries[recipe.key] = entry
            return entry.pixels
        }
        let bytes = recipe.width * recipe.height * 4
        guard bytes <= maximumBytes, let commands = UIMediaArtwork.commands(for: recipe) else {
            return nil
        }
        commandPreparationCount += 1
        while entries.count >= maximumCount || cachedBytes > maximumBytes - bytes {
            guard let key = entries.min(by: { $0.value.used < $1.value.used })?.key else { break }
            entries.removeValue(forKey: key)
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        guard
            let context = CGContext(
                data: nil, width: recipe.width, height: recipe.height, bitsPerComponent: 8,
                bytesPerRow: recipe.width * 4, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                    | CGBitmapInfo.byteOrder32Big.rawValue), let data = context.data
        else { return nil }
        context.clear(CGRect(x: 0, y: 0, width: recipe.width, height: recipe.height))
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        // CGContext geometry is bottom-up while prepared image bytes are
        // top-row-first. Paint in the source canvas's downward y coordinates.
        context.translateBy(x: 0, y: Double(recipe.height))
        context.scaleBy(x: 1, y: -1)
        func color(_ ink: Ink) -> CGColor {
            CGColor(colorSpace: colorSpace, components: [ink.r, ink.g, ink.b, ink.a])!
        }
        func gradient(_ stops: [UIGradientStop]) -> CGGradient? {
            CGGradient(
                colorsSpace: colorSpace, colors: stops.map { color($0.ink) } as CFArray,
                locations: stops.map { CGFloat($0.location) })
        }
        func rect(_ r: Rect) -> CGRect { CGRect(x: r.x, y: r.y, width: r.width, height: r.height) }
        var lastFill: Ink?
        func fill(_ ink: Ink) {
            if lastFill != ink {
                context.setFillColor(color(ink))
                lastFill = ink
            }
        }
        for command in commands {
            switch command {
            case .fill(let r, let ink):
                fill(ink)
                context.fill(rect(r))
            case .linearGradient(let r, let a, let b, let stops):
                guard let ramp = gradient(stops) else { return nil }
                context.saveGState()
                context.clip(to: rect(r))
                context.drawLinearGradient(
                    ramp, start: CGPoint(x: r.x + a.x * r.width, y: r.y + a.y * r.height),
                    end: CGPoint(x: r.x + b.x * r.width, y: r.y + b.y * r.height),
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                context.restoreGState()
            case .radialGradient(let r, let a, let ar, let b, let br, let stops):
                guard let ramp = gradient(stops) else { return nil }
                context.saveGState()
                context.clip(to: rect(r))
                let minimum = min(r.width, r.height)
                context.drawRadialGradient(
                    ramp, startCenter: CGPoint(x: r.x + a.x * r.width, y: r.y + a.y * r.height),
                    startRadius: ar * minimum,
                    endCenter: CGPoint(x: r.x + b.x * r.width, y: r.y + b.y * r.height),
                    endRadius: br * minimum,
                    options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                context.restoreGState()
            case .triangleStrip(let points, let ink):
                // This helper consumes only the artwork's monotone strips.
                // A single closed path avoids alpha seams at internal edges.
                guard points.count >= 3 else { continue }
                let path = CGMutablePath()
                path.move(to: CGPoint(x: points[1].x, y: points[1].y))
                for i in stride(from: 0, to: points.count - 1, by: 2) {
                    path.addLine(to: CGPoint(x: points[i].x, y: points[i].y))
                }
                let last = points[points.count - 1]
                path.addLine(to: CGPoint(x: last.x, y: last.y))
                path.closeSubpath()
                fill(ink)
                context.addPath(path)
                context.fillPath()
            default: return nil
            }
        }
        let pixels = ImagePreviewPixels(
            bytes: Data(bytes: data, count: bytes), width: recipe.width, height: recipe.height)
        entries[recipe.key] = Entry(pixels: pixels, used: use)
        preparationCount += 1
        return pixels
    }
}
