import Foundation

/// Consume the part of a wheel delta a child can move; pass the rest to its parent.
public struct UIScrollTransfer: Sendable, Equatable {
    public let offset, remainder: Double
    public init(delta: Double, offset: Double, maximum: Double) {
        let limit = maximum.isFinite ? max(0, maximum) : 0
        let current = offset.isFinite ? min(limit, max(0, offset)) : 0
        let delta = delta.isFinite ? delta : 0
        self.offset = min(limit, max(0, current + delta))
        let rest = delta - (self.offset - current)
        remainder = abs(rest) < 0.0001 ? 0 : rest
    }
}
