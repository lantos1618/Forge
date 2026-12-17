import CoreText
import Foundation

/// Source geometry: headings 29, rows 36/40, six-pixel list padding,
/// virtualisation strictly above sixty hits. Rows retain stable hit indices.
public struct UICommandPaletteLayout: Sendable {
    public enum RowKind: Sendable, Equatable {
        case heading(String)
        case option(Int)
    }
    public struct Row: Sendable { public let kind: RowKind, y, height: Double }
    public let viewport, panel, header, input, list, footer: Rect
    public let safeAreaTop, contentHeight, maximumScroll, rowHeight: Double
    private(set) var scrollOffset: Double
    public let rows: [Row], optionRows: [Int: Int], breadcrumbs: [Rect], titleWidths: [Int: Double]
    private(set) var renderedRows: [Int] = []
    /// Number of text-run measurements/line plans performed by this construction.
    public let measurementCount: Int
    private var windowActive: Int?, windowVirtualized: Bool?
    public let coarse: Bool
    public let emptyLines: [String]
    public var error: Rect?
    public init(
        _ model: UICommandPalette, viewport: Rect, coarse: Bool = false, safeAreaTop: Double = 0,
        scrollOffset: Double = 0, titleWidths: [Int: Double]? = nil
    ) {
        var measurements = 0
        self.viewport = viewport
        self.coarse = coarse
        self.safeAreaTop = safeAreaTop
        rowHeight = coarse ? 40 : 36
        var rows: [Row] = []
        var at: [Int: Int] = [:]
        var y = 6.0
        var previous: (Bool, String)?
        for (i, hit) in model.list.enumerated() {
            let group = hit.recent ? "" : hit.command.group ?? ""
            if (hit.recent || !group.isEmpty) && (previous == nil || previous!.0 != hit.recent || previous!.1 != group)
            {
                rows.append(Row(kind: .heading(hit.recent ? "Recent" : group), y: y, height: 29))
                y += 29
            }
            previous = (hit.recent, group)
            at[i] = rows.count
            rows.append(Row(kind: .option(i), y: y, height: rowHeight))
            y += rowHeight
        }
        self.rows = rows
        optionRows = at
        contentHeight = y + 6
        let width = min(540, max(0, viewport.width - 32))
        let top =
            viewport.height <= 500
            ? max(8, safeAreaTop) : viewport.width <= 640 ? max(12, safeAreaTop) : viewport.height * 0.14
        let suggest =
            !model.loading && model.currentError == nil && model.pages.isEmpty && !model.suggestedQuery.isEmpty
            ? " Try “\(model.suggestedQuery)”" : ""
        if !model.list.isEmpty || model.emptyMessage.isEmpty {
            emptyLines = []
        } else {
            emptyLines = UIFeedbackText.lines(model.emptyMessage + suggest, width: max(1, width - 60), size: 13)
            measurements += 1
        }
        let maxList = viewport.width <= 640 ? min(420, viewport.height * 0.6) : min(340, viewport.height * 0.5)
        let listHeight =
            model.virtualized
            ? maxList : min(maxList, model.list.isEmpty ? 60 + Double(emptyLines.count) * 20 : contentHeight)
        let headerHeight = 48.0
        let errorHeight = model.currentError == nil ? 0.0 : 32.0
        let footerHeight = coarse ? 0.0 : 34.0
        panel = Rect(
            viewport.x + (viewport.width - width) / 2, viewport.y + top, width,
            headerHeight + errorHeight + listHeight + footerHeight)
        header = Rect(panel.x, panel.y, width, headerHeight)
        var x = panel.x + 40
        var crumbs: [Rect] = []
        // The web breadcrumb flex items are capped at 120px. Native input gets
        // the remaining measured space, including very narrow nested pages.
        let available = max(0, width - 92 - Double(model.pages.count) * 12)
        let cap = model.pages.isEmpty ? 0 : min(120, available / Double(model.pages.count))
        for page in model.pages {
            measurements += 1
            let w = min(cap, UIFeedbackText.width(page.command.label, size: 12) + 12)
            crumbs.append(Rect(x, panel.y + 14, max(0, w), 20))
            x += w + 12
        }
        breadcrumbs = crumbs
        input = Rect(x, panel.y, max(0, panel.x + width - 16 - (model.loading ? 22 : 0) - x), headerHeight)
        list = Rect(panel.x, panel.y + headerHeight + errorHeight, width, listHeight)
        footer = Rect(panel.x, list.y + listHeight, width, footerHeight)
        error = model.currentError == nil ? nil : Rect(panel.x, panel.y + headerHeight, width, errorHeight)
        maximumScroll = max(0, contentHeight - listHeight)
        self.scrollOffset = min(max(0, scrollOffset), maximumScroll)
        if let titleWidths {
            self.titleWidths = titleWidths
        } else {
            var widths: [Int: Double] = [:]
            for (i, hit) in model.list.enumerated() where hit.command.hint != nil || !hit.tags.isEmpty {
                measurements += 1
                let line = CTLineCreateWithAttributedString(
                    TextTypography.attributed(
                        UICommandPalette.marked(
                            hit.command.label, words: UICommandPalette.sourceWords(model.query.lowercased())), size: 13)
                )
                widths[i] = ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
            }
            self.titleWidths = widths
        }
        measurementCount = measurements
        _ = updateWindow(scrollOffset: self.scrollOffset, active: model.active, virtualized: model.virtualized)
    }
    /// Reuses measured geometry. A window update only clamps/reveals pixel
    /// offsets and selects visible+six-row-overscan+kept-active row indices.
    @discardableResult mutating func updateWindow(
        scrollOffset requested: Double, active: Int, virtualized: Bool, reveal: Bool = false
    ) -> Bool {
        let oldOffset = scrollOffset
        var offset = min(max(0, requested), maximumScroll)
        if reveal, let index = optionRows[active] {
            let row = rows[index]
            if row.y < offset {
                offset = row.y
            } else if row.y + row.height > offset + list.height {
                offset = row.y + row.height - list.height
            }
            offset = min(max(0, offset), maximumScroll)
        }
        guard offset != oldOffset || windowActive != active || windowVirtualized != virtualized else { return false }
        scrollOffset = offset
        if virtualized, !rows.isEmpty {
            var lo = 0
            var hi = rows.count - 1
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if rows[mid].y <= offset { lo = mid } else { hi = mid - 1 }
            }
            let first = lo
            var last = first
            while last + 1 < rows.count, rows[last + 1].y < offset + list.height { last += 1 }
            var indices = Array(max(0, first - 6)...min(rows.count - 1, last + 6))
            if let kept = optionRows[active], !indices.contains(kept) {
                indices.append(kept)
                indices.sort()
            }
            renderedRows = indices
        } else if windowVirtualized != false {
            renderedRows = Array(rows.indices)
        }
        windowActive = active
        windowVirtualized = virtualized
        return true
    }
    public func rowRect(_ row: Int) -> Rect? {
        guard rows.indices.contains(row) else { return nil }
        return Rect(list.x + 6, list.y + rows[row].y - scrollOffset, max(0, list.width - 12), rows[row].height)
    }
    public func optionRect(_ hit: Int) -> Rect? { optionRows[hit].flatMap { rowRect($0) } }
}
