import Foundation

/// Discrete rows driven by accumulated pixel motion, including trackpad momentum.
public struct ListScrollState: Sendable {
    public private(set) var firstRow = 0
    private var remainder = 0.0
    public init() {}
    public mutating func seek(_ row: Int) {
        firstRow = max(0, row)
        remainder = 0
    }
    public mutating func scroll(pixels: Double, rowHeight: Double, maximum: Int) {
        guard pixels.isFinite, pixels != 0, rowHeight.isFinite, rowHeight > 0 else { return }
        let limit = max(0, maximum)
        firstRow = min(firstRow, limit)
        remainder += pixels
        let steps = (remainder / rowHeight).rounded(.towardZero)
        let target = min(Double(limit), max(0, Double(firstRow) + steps))
        firstRow = Int(target)
        remainder -= steps * rowHeight
        if (firstRow == 0 && remainder < 0) || (firstRow == limit && remainder > 0) { remainder = 0 }
    }
}
