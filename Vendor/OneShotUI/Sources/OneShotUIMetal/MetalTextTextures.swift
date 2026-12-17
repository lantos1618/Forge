import CoreText
import Metal
import OneShotUI

/// Rasterized text and icon masks for one surface. Entries used this frame stay
/// warm; older ones are trimmed once the cache exceeds its count or byte budget.
@MainActor final class MetalTextTextures {
    private struct CachedText {
        let texture: any MTLTexture
        var frame: UInt64
        var bytes: Int { texture.width * texture.height * 4 }
    }
    private let device: any MTLDevice
    private let resolveInk: @MainActor (Ink) -> Ink
    private var textCache: [String: CachedText] = [:]
    private var frame: UInt64 = 0
    private(set) var rasterizationCount = 0
    init(device: any MTLDevice, resolveInk: @escaping @MainActor (Ink) -> Ink) {
        self.device = device
        self.resolveInk = resolveInk
    }
    func beginFrame() { frame &+= 1 }
    func plainTextTexture(_ text: String, size: Double, mono: Bool, scale: Double, maxWidth: Double, ink: Ink) -> (
        texture: any MTLTexture, ink: Ink
    )? {
        // Bake RGB for emoji runs to preserve intrinsic glyph colors.
        // Apply opacity at draw time so fades reuse the texture.
        let hasIntrinsicColorGlyphs = text.unicodeScalars.contains {
            $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x20E3
        }
        guard hasIntrinsicColorGlyphs else {
            guard let texture = textTexture(text, size: size, mono: mono, scale: scale, maxWidth: maxWidth) else {
                return nil
            }
            return (texture, ink)
        }
        let color = resolveInk(ink)
        let run = StyledTextRun(text, Ink(color.r, color.g, color.b, 1))
        guard let texture = textTexture(runs: [run], size: size, mono: mono, scale: scale, maxWidth: maxWidth) else {
            return nil
        }
        return (texture, Ink(1, 1, 1, color.a))
    }
    func textTexture(_ text: String, size: Double, mono: Bool, scale: Double, maxWidth: Double) -> (any MTLTexture)? {
        textTexture(runs: [StyledTextRun(text, Ink(1, 1, 1))], size: size, mono: mono, scale: scale, maxWidth: maxWidth)
    }
    func textTexture(
        runs: [StyledTextRun], size: Double, mono: Bool, scale: Double, maxWidth: Double? = nil,
        fontName: String? = nil, tracking: Double = 0
    ) -> (any MTLTexture)? {
        let colors = runs.map { resolveInk($0.ink) }
        let key =
            "\(size)|\(mono)|\(fontName ?? "")|\(tracking)|\(scale)|\(maxWidth ?? 0)|"
            + zip(runs, colors).map { run, ink in
                "\(run.text.utf8.count):\(run.text):\(String(describing:run.style)):\(ink.r),\(ink.g),\(ink.b),\(ink.a)"
            }.joined(separator: "|")
        if let cached = cachedText(key) { return cached }
        let attributed = NSMutableAttributedString(string: "")
        for (run, color) in zip(runs, colors) {
            // Shape at logical size to preserve optical sizing and align with layout.
            let font =
                fontName.map { CTFontCreateWithName($0 as CFString, size, nil) }
                ?? TextTypography.font(style: run.style, size: size, mono: mono)
            var attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
                    red: color.r, green: color.g, blue: color.b, alpha: color.a),
            ]
            if tracking != 0 { attributes[.kern] = tracking }
            attributed.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        var line = CTLineCreateWithAttributedString(attributed)
        if let maxWidth, CTLineGetTypographicBounds(line, nil, nil, nil) > maxWidth {
            let token = CTLineCreateWithAttributedString(
                NSAttributedString(string: "…", attributes: attributed.attributes(at: 0, effectiveRange: nil)))
            line = CTLineCreateTruncatedLine(line, maxWidth, .end, token) ?? token
        }
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        let width = min(8192, max(1, Int(ceil(CTLineGetTypographicBounds(line, &ascent, &descent, nil) * scale)) + 2))
        let height = max(1, Int(ceil(size * scale * 1.65)))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        context.textPosition = CGPoint(x: 0, y: CGFloat(height) / scale - ascent - 2)
        CTLineDraw(line, context)
        guard let texture = device.texture(uploading: context) else { return nil }
        cacheText(texture, key: key)
        return texture
    }
    private func cachedText(_ key: String) -> (any MTLTexture)? {
        guard let entry = textCache[key] else { return nil }
        textCache[key]?.frame = frame
        return entry.texture
    }
    private func cacheText(_ texture: any MTLTexture, key: String) {
        rasterizationCount += 1
        textCache[key] = CachedText(texture: texture, frame: frame)
    }
    func trimTextCache() {
        var bytes = textCache.values.reduce(0) { $0 + $1.bytes }
        guard textCache.count > 900 || bytes > 64 * 1024 * 1024 else { return }
        // Keep the visible frame warm. Clearing the whole cache at the limit
        // repeatedly rasterized all on-screen text during long chat scrolls.
        let stale = textCache.filter { $0.value.frame != frame }.sorted { $0.value.frame < $1.value.frame }
        for (key, entry) in stale {
            guard textCache.count > 900 || bytes > 64 * 1024 * 1024 else { break }
            textCache.removeValue(forKey: key)
            bytes -= entry.bytes
        }
    }
    func iconTexture(_ id: IconName, size: Double, scale: Double) -> (any MTLTexture)? {
        let key = "icon|\(id)|\(size)|\(scale)"
        if let texture = cachedText(key) { return texture }
        guard let context = MetalIconMask.draw(id, size: size, scale: scale),
            let texture = device.texture(uploading: context)
        else { return nil }
        cacheText(texture, key: key)
        return texture
    }
}
