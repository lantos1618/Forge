import Foundation

/// Conservative, fully initialized snapshot bounds for an inline material.
/// Physical axes stay separate for sampling; the Gaussian uses the larger scale.
/// Effects are limited to 40 logical points / 128 physical pixels of sigma.
public struct UIBackdropLayout: Sendable, Equatable {
    public let rect: Rect
    public let cornerRadius, opacity, sigma, scaleX, scaleY: Double
    public let cropX, cropY, cropWidth, cropHeight: Int

    public init?(
        rect: Rect, cornerRadius: Double, opacity: Double, blurRadius: Double,
        logicalWidth: Double, logicalHeight: Double, pixelWidth: Int, pixelHeight: Int, clip: Rect? = nil
    ) {
        guard
            [rect.x, rect.y, rect.width, rect.height, cornerRadius, opacity, blurRadius, logicalWidth, logicalHeight]
                .allSatisfy(\.isFinite),
            rect.width > 0, rect.height > 0, logicalWidth > 0, logicalHeight > 0, opacity > 0, blurRadius > 0,
            (1...16384).contains(pixelWidth), (1...16384).contains(pixelHeight)
        else { return nil }
        let viewport = Rect(0, 0, logicalWidth, logicalHeight)
        let floatLimit = Double(Float.greatestFiniteMagnitude)
        guard
            [rect.x, rect.y, rect.width, rect.height, logicalWidth, logicalHeight].allSatisfy({ abs($0) <= floatLimit })
        else { return nil }
        if let clip, !clip.isFinite { return nil }
        let visible = rect.clipped(to: viewport).clipped(to: clip ?? viewport)
        guard visible.width > 0, visible.height > 0 else { return nil }
        let sx = Double(pixelWidth) / logicalWidth
        let sy = Double(pixelHeight) / logicalHeight
        guard sx.isFinite, sy.isFinite, sx <= floatLimit, sy <= floatLimit else { return nil }
        let sigma = min(128, min(40, blurRadius) * max(sx, sy))
        guard sigma.isFinite, sigma > 0, Float(sigma).isFinite, Float(sigma) > 0 else { return nil }
        // Four sigma plus antialiasing keeps high-contrast content near crop
        // edges out of the material. Padding is not restricted by parent clips.
        let halo = ceil(4 * sigma) + 2
        func axis(_ start: Double, _ length: Double, _ scale: Double, _ limit: Int) -> (Int, Int) {
            let low = Int(max(0, min(Double(limit), floor(start * scale) - halo)))
            let high = Int(max(0, min(Double(limit), ceil((start + length) * scale) + halo)))
            let needed = max(1, high - low)
            let bucket = min(limit, ((needed + 63) / 64) * 64)
            // Shift the WHOLE bucket into the scene so every sampled texel is
            // copied this frame; no uninitialized allocation slack is exposed.
            return (min(low, limit - bucket), bucket)
        }
        let horizontal = axis(visible.x, visible.width, sx, pixelWidth)
        let vertical = axis(visible.y, visible.height, sy, pixelHeight)
        self.rect = rect
        self.cornerRadius = min(max(0, cornerRadius), min(rect.width, rect.height) / 2)
        self.opacity = min(1, opacity)
        self.sigma = sigma
        scaleX = sx
        scaleY = sy
        cropX = horizontal.0
        cropWidth = horizontal.1
        cropY = vertical.0
        cropHeight = vertical.1
    }
}
