import Foundation

/// Conservative pixel bounds for a logical clip. The shader retains the exact
/// logical boundary; the hardware scissor must not remove its clampedPixelEdge pixels.
public struct PixelScissor: Equatable, Sendable {
    public let x, y, width, height: Int

    public init(rect: Rect, scale: Double, pixelWidth: Int, pixelHeight: Int) {
        let limitX = max(0, pixelWidth)
        let limitY = max(0, pixelHeight)
        guard scale.isFinite, scale > 0,
            rect.x.isFinite, rect.y.isFinite, rect.width.isFinite, rect.height.isFinite
        else {
            x = 0
            y = 0
            width = 0
            height = 0
            return
        }
        func clampedPixelEdge(_ value: Double, limit: Int, roundUp: Bool) -> Int {
            let bounded = min(Double(limit), max(0, value * scale))
            return Int(roundUp ? ceil(bounded) : floor(bounded))
        }
        x = clampedPixelEdge(rect.x, limit: limitX, roundUp: false)
        y = clampedPixelEdge(rect.y, limit: limitY, roundUp: false)
        let right = clampedPixelEdge(rect.x + max(0, rect.width), limit: limitX, roundUp: true)
        let bottom = clampedPixelEdge(rect.y + max(0, rect.height), limit: limitY, roundUp: true)
        width = rect.width > 0 ? max(0, right - x) : 0
        height = rect.height > 0 ? max(0, bottom - y) : 0
    }
}
