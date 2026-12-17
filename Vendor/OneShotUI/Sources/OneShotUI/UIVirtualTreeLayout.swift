import Foundation

extension UIVirtualTree {
    /// Viewport geometry for hosts that supply their own visible tree order and row content.
    /// A single expanded row can grow without building an offset array for the document.
    public struct RowLayout: Sendable {
        public let viewport: Rect
        public let count: Int
        public let scroll: Double
        private let rowHeight: Double
        private let expandedRow: Int?
        private let extraHeight: Double

        public init(
            count: Int, rowHeight: Double, in viewport: Rect, scroll: Double = 0,
            expandedRow: Int? = nil, extraHeight: Double = 0
        ) {
            self.viewport = viewport
            self.count = max(0, count)
            self.rowHeight = rowHeight.isFinite && rowHeight > 0 ? rowHeight : 1
            let expands =
                expandedRow.map { $0 >= 0 && $0 < count } == true
                && extraHeight.isFinite && extraHeight > 0
            self.expandedRow = expands ? expandedRow : nil
            self.extraHeight = expands ? extraHeight : 0
            let height = Double(self.count) * self.rowHeight + self.extraHeight
            self.scroll = Self.clamp(scroll, maximum: max(0, height - max(0, viewport.height)))
        }

        public var contentHeight: Double { offset(count) }
        public var maximumScroll: Double { max(0, contentHeight - max(0, viewport.height)) }

        public func offset(_ index: Int) -> Double {
            Double(index) * rowHeight + ((expandedRow.map { $0 < index } ?? false) ? extraHeight : 0)
        }

        public func row(_ index: Int, position: Double? = nil) -> Rect {
            Rect(
                viewport.x, viewport.y + (position ?? offset(index)) - scroll, viewport.width,
                rowHeight + (expandedRow == index ? extraHeight : 0))
        }

        public var visibleRange: Range<Int> { visibleRange(height: viewport.height) }

        // A virtual tree can page through a viewport larger than its clipped surface.
        func visibleRange(height: Double) -> Range<Int> {
            let first = firstEnding(after: scroll)
            guard height > 0, first < count else { return first..<first }
            let bottom = scroll + height
            var end = firstEnding(after: bottom)
            if end < count, offset(end) < bottom { end += 1 }
            return first..<max(first, end)
        }

        public func revealing(_ index: Int) -> Double {
            guard count > 0 else { return 0 }
            let row = min(max(0, index), count - 1)
            let top = offset(row)
            let bottom = offset(row + 1)
            let target =
                bottom - top > viewport.height
                ? top : max(min(scroll, top), bottom - viewport.height)
            return Self.clamp(target, maximum: maximumScroll)
        }

        private func firstEnding(after position: Double) -> Int {
            if expandedRow == nil {
                let index = (position / rowHeight).rounded(.down)
                if index >= Double(count) { return count }
                return index > 0 ? Int(index) : 0
            }
            var lower = 0
            var upper = count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if offset(middle + 1) <= position { lower = middle + 1 } else { upper = middle }
            }
            return lower
        }

        private static func clamp(_ value: Double, maximum: Double) -> Double {
            min(max(0, value.isFinite ? value : 0), maximum)
        }
    }
}
