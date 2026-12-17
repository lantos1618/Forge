import Foundation

/// One row geometry drives option-menu drawing, scrolling and keyboard reveal.
/// A menu uses one density so rows never shift when its selection changes.
public struct ChoiceListLayout: Sendable {
    public enum Metrics {
        public static let visibleRows = 6
        public static let compactHeight = 40.0
        public static let detailedHeight = 52.0
        public static let rowGap = 1.0
        public static let bottomInset = 8.0
        public static let rowInset = 6.0
        public static let textInset = 18.0
        public static let titleHeight = 18.0
        public static let detailOffset = 28.0
    }

    public let count: Int
    public let headerHeight: Double
    public let rowHeight: Double
    public let maximumVisibleRows: Int
    public var rowStride: Double { rowHeight + Metrics.rowGap }
    public var visibleCount: Int { min(count, maximumVisibleRows) }
    public var maximumFirstRow: Int { max(0, count - visibleCount) }
    public var height: Double { headerHeight + Double(visibleCount) * rowStride + Metrics.bottomInset }

    public init(count: Int, hasDetails: Bool, headerHeight: Double, maximumVisibleRows: Int = Metrics.visibleRows) {
        self.count = max(0, count)
        self.maximumVisibleRows = max(1, maximumVisibleRows)
        self.headerHeight = headerHeight
        rowHeight = hasDetails ? Metrics.detailedHeight : Metrics.compactHeight
    }

    public func visibleRange(firstRow: Int) -> Range<Int> {
        let first = min(maximumFirstRow, max(0, firstRow))
        return first..<min(count, first + visibleCount)
    }

    public func row(index: Int, firstRow: Int, width: Double) -> Rect {
        Rect(
            Metrics.rowInset, headerHeight + Double(index - firstRow) * rowStride,
            max(0, width - 2 * Metrics.rowInset), rowHeight)
    }

    public func titleY(in row: Rect, hasDetail: Bool) -> Double {
        row.y + (hasDetail ? 7 : (rowHeight - Metrics.titleHeight) / 2)
    }

    public func firstRow(revealing index: Int, current: Int) -> Int {
        let first = min(maximumFirstRow, max(0, current))
        guard count > 0 else { return 0 }
        if index < first { return max(0, index) }
        if index >= first + visibleCount { return min(maximumFirstRow, index - visibleCount + 1) }
        return first
    }
}
