import Foundation

public struct Rect: Codable, Equatable, Sendable {
    public var x, y, width, height: Double
    var isFinite: Bool { x.isFinite && y.isFinite && width.isFinite && height.isFinite }
    var isFiniteAndNonEmpty: Bool { isFinite && width > 0 && height > 0 }
    public init(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
    public func contains(_ x: Double, _ y: Double) -> Bool {
        x >= self.x && x <= self.x + width && y >= self.y && y <= self.y + height
    }
    public func contains(_ rect: Rect, tolerance: Double = 0.0001) -> Bool {
        rect.x >= x - tolerance && rect.y >= y - tolerance && rect.x + rect.width <= x + width + tolerance
            && rect.y + rect.height <= y + height + tolerance
    }
    public func clipped(to other: Rect) -> Rect {
        let left = max(x, other.x)
        let top = max(y, other.y)
        return Rect(
            left, top, max(0, min(x + width, other.x + other.width) - left),
            max(0, min(y + height, other.y + other.height) - top))
    }
    public func inset(_ value: Double) -> Rect {
        Rect(x + value, y + value, max(0, width - value * 2), max(0, height - value * 2))
    }
    public func fitting(aspectRatio: Double) -> Rect {
        guard aspectRatio.isFinite, aspectRatio > 0, width > 0, height > 0 else { return Rect(x, y, 0, 0) }
        let w = min(width, height * aspectRatio)
        let h = min(height, width / aspectRatio)
        return Rect(x + (width - w) / 2, y + (height - h) / 2, w, h)
    }
    public static func mix(_ a: Rect, _ b: Rect, _ t: Double) -> Rect {
        Rect(
            a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t, a.width + (b.width - a.width) * t,
            a.height + (b.height - a.height) * t)
    }
}
