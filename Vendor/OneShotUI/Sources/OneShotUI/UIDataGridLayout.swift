import Foundation

/// Source datagrid.tsx geometry. One prefix array is retained by the view;
/// scrolling finds a bounded row window without visiting the backing data.
public enum UIDataGridLayout {
    public struct RowIndex: Sendable {
        public let starts: [Double]
        public init(heights: [Double]) { starts = UIDataGridLayout.starts(heights: heights) }
        public init?(starts: [Double]) {
            guard starts.first == 0, starts.allSatisfy(\.isFinite),
                zip(starts, starts.dropFirst()).allSatisfy({ $0.0 < $0.1 })
            else { return nil }
            self.starts = starts
        }
    }
    public struct Column: Sendable, Equatable {
        public var key: String, width: Double, pin: UIDataGrid.Pin?
        public init(key: String, width: Double = 120, pin: UIDataGrid.Pin? = nil) {
            self.key = key
            self.width = width
            self.pin = pin
        }
    }
    public struct PlacedColumn: Sendable, Equatable {
        public let key: String, rect, clip: Rect, logicalX, width: Double, pin: UIDataGrid.Pin?
    }
    public struct Snapshot: Sendable {
        public let grid, header, rowsViewport, checkboxHeader: Rect
        public let columns: [PlacedColumn], preparedRows: [Int], visibleRows: Range<Int>
        public let rowStarts: [Double], rowHeight, contentWidth, contentHeight, maximumX, maximumY, offsetX, offsetY,
            leftWidth, rightWidth: Double
        public var narrow: Bool { grid.width > 0 && grid.width < 520 }
        public func rowRect(_ index: Int) -> Rect? {
            guard index >= 0, index + 1 < rowStarts.count else { return nil }
            return Rect(
                grid.x, grid.y + rowHeight + rowStarts[index] - offsetY, grid.width,
                rowStarts[index + 1] - rowStarts[index])
        }
        public func cellRect(row: Int, column: String) -> Rect? {
            guard let r = rowRect(row), let c = columns.first(where: { $0.key == column }) else { return nil }
            return Rect(c.rect.x, r.y, c.width, r.height)
        }
        public func cellClip(row: Int, column: String) -> Rect? {
            guard let rect = cellRect(row: row, column: column), let c = columns.first(where: { $0.key == column })
            else { return nil }
            return rect.clipped(to: Rect(c.clip.x, rowsViewport.y, c.clip.width, rowsViewport.height))
        }
    }
    public static func valid(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height, rect.x + rect.width, rect.y + rect.height].allSatisfy(\.isFinite)
            && rect.width >= 0 && rect.height >= 0
    }
    public static func starts(heights: [Double]) -> [Double] {
        guard heights.allSatisfy({ $0.isFinite && $0 > 0 }) else { return [0] }
        var result = [0.0]
        result.reserveCapacity(heights.count + 1)
        for height in heights {
            let next = result[result.count - 1] + height
            guard next.isFinite else { return [0] }
            result.append(next)
        }
        return result
    }
    public static func find(_ offset: Double, starts: [Double]) -> Int {
        guard starts.count > 1, offset.isFinite else { return 0 }
        var lo = 0
        var hi = starts.count - 2
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }
    public static func make(
        in grid: Rect, columns input: [Column], rows: RowIndex, rowHeight: Double = 38, tailHeight: Double = 0,
        horizontal: Double = 0, vertical: Double = 0, virtual: Bool = true, keep: Int? = nil, overscan: Int = 6
    ) -> Snapshot? {
        guard valid(grid), rowHeight.isFinite, rowHeight > 0, tailHeight.isFinite, tailHeight >= 0, horizontal.isFinite,
            vertical.isFinite, input.allSatisfy({ $0.width.isFinite && $0.width > 0 })
        else { return nil }
        let rowStarts = rows.starts
        let narrow = grid.width > 0 && grid.width < 520
        let firstLeft = input.first(where: { $0.pin == .left })?.key
        let widths = input.enumerated().map { index, col in
            index == 0 && narrow && col.pin == .left ? min(col.width, 120) : col.width
        }
        let total = 40 + widths.reduce(0, +)
        let height = rowHeight + (rowStarts.last ?? 0) + tailHeight
        guard total.isFinite, height.isFinite else { return nil }
        let mx = max(0, total - grid.width)
        let my = max(0, height - grid.height)
        let sx = min(mx, max(0, horizontal))
        let sy = min(my, max(0, vertical))
        let sticks = input.enumerated().map { _, col in
            col.pin == .left && (!narrow || col.key == firstLeft)
                ? UIDataGrid.Pin.left : (!narrow && col.pin == .right ? .right : nil)
        }
        let left = 40 + widths.enumerated().reduce(0) { $0 + (sticks[$1.offset] == .left ? $1.element : 0) }
        let right = widths.enumerated().reduce(0) { $0 + (sticks[$1.offset] == .right ? $1.element : 0) }
        var placed: [PlacedColumn] = []
        var logical = 40.0
        var l = 40.0
        for (i, col) in input.enumerated() {
            let w = widths[i]
            let pin = sticks[i]
            let rightOffset = widths.enumerated().reduce(0) {
                $0 + ($1.offset > i && sticks[$1.offset] == .right ? $1.element : 0)
            }
            var x = grid.x + logical - sx
            if pin == .left {
                x = max(x, grid.x + l)
                l += w
            }
            if pin == .right { x = min(x, grid.x + grid.width - rightOffset - w) }
            let natural = Rect(x, grid.y, w, rowHeight)
            let zone: Rect
            if pin == .left {
                zone = Rect(grid.x + 40, grid.y, max(0, min(grid.width - 40, left - 40)), grid.height)
            } else if pin == .right {
                // Sticky right columns stay at their natural table position
                // until that position reaches the viewport edge. When the
                // declared table is narrower than its viewport, forcing this
                // clip to the far edge would discard an otherwise visible cell.
                let start = min(grid.x + grid.width - right, grid.x + total - right - sx)
                zone = Rect(max(grid.x + 40, start), grid.y, max(0, min(right, grid.width - 40)), grid.height)
            } else {
                zone = Rect(grid.x + min(grid.width, left), grid.y, max(0, grid.width - left - right), grid.height)
            }
            placed.append(
                .init(
                    key: col.key, rect: natural, clip: natural.clipped(to: zone).clipped(to: grid), logicalX: logical,
                    width: w, pin: pin))
            logical += w
        }
        let viewport = Rect(grid.x, grid.y + min(rowHeight, grid.height), grid.width, max(0, grid.height - rowHeight))
        let count = max(0, rowStarts.count - 1)
        let first = count > 0 ? find(sy, starts: rowStarts) : 0
        var end = first
        while end < count && rowStarts[end] < sy + viewport.height { end += 1 }
        let visible = first..<max(first, end)
        let a = virtual ? max(0, first - max(0, overscan)) : 0
        let b = virtual ? min(count, end + max(0, overscan)) : count
        var indices = Array(a..<max(a, b))
        if let keep, keep >= 0, keep < count, !indices.contains(keep) {
            indices.append(keep)
            indices.sort()
        }
        return .init(
            grid: grid, header: Rect(grid.x, grid.y, grid.width, min(rowHeight, grid.height)), rowsViewport: viewport,
            checkboxHeader: Rect(grid.x, grid.y, min(40, grid.width), min(rowHeight, grid.height)), columns: placed,
            preparedRows: indices, visibleRows: visible, rowStarts: rowStarts, rowHeight: rowHeight,
            contentWidth: total, contentHeight: height, maximumX: mx, maximumY: my, offsetX: sx, offsetY: sy,
            leftWidth: left, rightWidth: right)
    }
    public static func reveal(row: Int, column: String, in layout: Snapshot) -> (horizontal: Double, vertical: Double)?
    {
        guard row >= 0, row + 1 < layout.rowStarts.count, let c = layout.columns.first(where: { $0.key == column })
        else { return nil }
        var y = layout.offsetY
        var x = layout.offsetX
        let a = layout.rowStarts[row]
        let z = layout.rowStarts[row + 1]
        let room = layout.rowsViewport.height
        if a < y { y = a } else if z > y + room { y = max(a, z - room) }
        if c.pin == nil {
            let lo = layout.offsetX + layout.leftWidth
            let hi = layout.offsetX + layout.grid.width - layout.rightWidth
            if c.logicalX < lo {
                x = c.logicalX - layout.leftWidth
            } else if c.logicalX + c.width > hi {
                x = min(c.logicalX - layout.leftWidth, c.logicalX + c.width - layout.grid.width + layout.rightWidth)
            }
        }
        return (min(layout.maximumX, max(0, x)), min(layout.maximumY, max(0, y)))
    }
}
