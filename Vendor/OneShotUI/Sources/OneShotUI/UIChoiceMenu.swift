import Foundation

public struct UIChoice: Sendable, Equatable {
    public var title: String
    public var detail: String
    public var selected: Bool
    public var enabled: Bool
    public var value: String
    public var group, leading: String?
    public var dot: Ink?
    public var icon: IconName?
    public init(
        title: String, detail: String = "", selected: Bool = false, enabled: Bool = true, value: String? = nil,
        group: String? = nil, leading: String? = nil, dot: Ink? = nil, icon: IconName? = nil
    ) {
        self.title = title
        self.detail = detail
        self.selected = selected
        self.enabled = enabled
        self.value = value ?? title
        self.group = group
        self.leading = leading
        self.dot = dot
        self.icon = icon
    }
}

/// Filtering and navigation retain the original indices used by production
/// callbacks. Search results are cached when the query changes, never per frame.
public struct UIChoiceMenu: Sendable {
    public enum Indicator: Sendable { case check, radio, checkbox }
    public private(set) var choices: [UIChoice]
    public let hasDetails: Bool
    public private(set) var matches: [Int]
    public private(set) var highlighted: Int?
    public private(set) var query = ""
    private var scroll = ListScrollState()
    public var firstVisibleRow: Int { scroll.firstRow }
    public var highlightedRow: Int? { highlighted.flatMap { matches.firstIndex(of: $0) } }
    public init(_ choices: [UIChoice], initialRow: Int? = nil) {
        self.choices = choices
        hasDetails = choices.contains { !$0.detail.isEmpty }
        matches = Array(choices.indices)
        highlighted =
            choices.indices.first { choices[$0].selected && choices[$0].enabled }
            ?? choices.indices.first { choices[$0].enabled }
        scroll.seek(
            min(
                max(0, choices.count - ChoiceListLayout.Metrics.visibleRows),
                initialRow ?? max(0, (highlighted ?? 0) - ChoiceListLayout.Metrics.visibleRows + 1)))
    }
    public func layout(headerHeight: Double, maximumVisibleRows: Int = 6) -> ChoiceListLayout {
        ChoiceListLayout(
            count: matches.count, hasDetails: hasDetails, headerHeight: headerHeight,
            maximumVisibleRows: maximumVisibleRows)
    }
    public mutating func replaceChoices(_ choices: [UIChoice], maximumVisibleRows: Int = 6) {
        let query = self.query
        let row = firstVisibleRow
        let highlight = highlighted.map { self.choices[$0].value }
        let top = matches.indices.contains(row) ? self.choices[matches[row]].value : nil
        var updated = UIChoiceMenu(choices, initialRow: row)
        if !query.isEmpty { updated.filter(query) }
        if let highlight, let index = choices.firstIndex(where: { $0.value == highlight }) {
            updated.highlight(index)
        }
        let newRow =
            top.flatMap { value in
                updated.matches.firstIndex { choices[$0].value == value }
            } ?? row
        updated.seek(newRow, maximumVisibleRows: maximumVisibleRows)
        self = updated
    }
    public mutating func filter(_ query: String) {
        self.query = query
        let search = SearchQuery(query)
        matches = choices.indices.compactMap { index -> (Int, Int)? in
            search.score(title: choices[index].title, keywords: [choices[index].detail]).map { ($0, index) }
        }
        .sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }.map { $0.1 }
        highlighted = matches.first { choices[$0].enabled }
        scroll.seek(0)
    }
    public mutating func highlight(_ index: Int) {
        if matches.contains(index), choices[index].enabled { highlighted = index }
    }
    @discardableResult public mutating func toggleSelection(_ index: Int) -> Bool {
        guard canChoose(index) else { return false }
        choices[index].selected.toggle()
        return true
    }
    public mutating func move(_ delta: Int, maximumVisibleRows: Int = 6) {
        let enabled = matches.filter { choices[$0].enabled }
        guard !enabled.isEmpty else {
            highlighted = nil
            return
        }
        let current = highlighted.flatMap { enabled.firstIndex(of: $0) } ?? 0
        highlighted = enabled[min(enabled.count - 1, max(0, current + delta))]
        reveal(maximumVisibleRows: maximumVisibleRows)
    }
    public mutating func jump(toLast: Bool, maximumVisibleRows: Int = 6) {
        highlighted = (toLast ? matches.reversed().map { $0 } : matches).first { choices[$0].enabled }
        reveal(maximumVisibleRows: maximumVisibleRows)
    }
    public mutating func reveal(maximumVisibleRows: Int = 6) {
        let geometry = layout(headerHeight: 0, maximumVisibleRows: maximumVisibleRows)
        scroll.seek(geometry.firstRow(revealing: highlightedRow ?? 0, current: scroll.firstRow))
    }
    public mutating func clamp(maximumVisibleRows: Int = 6) {
        scroll.seek(
            min(scroll.firstRow, layout(headerHeight: 0, maximumVisibleRows: maximumVisibleRows).maximumFirstRow))
    }
    public mutating func seek(_ row: Int, maximumVisibleRows: Int = 6) {
        scroll.seek(max(0, min(row, layout(headerHeight: 0, maximumVisibleRows: maximumVisibleRows).maximumFirstRow)))
    }
    public mutating func scroll(pixels: Double, maximumVisibleRows: Int = 6) {
        let geometry = layout(headerHeight: 0, maximumVisibleRows: maximumVisibleRows)
        scroll.scroll(pixels: pixels, rowHeight: geometry.rowStride, maximum: geometry.maximumFirstRow)
    }
    public func canChoose(_ index: Int) -> Bool { matches.contains(index) && choices[index].enabled }

    public func draw<List: ControlDrawing>(
        in rect: Rect, headerHeight: Double, maximumVisibleRows: Int = 6, indicator: Indicator = .check,
        highlightPosition: Double? = nil, selections: [Int: Double] = [:], action: List.Action = .choose,
        into list: inout List
    ) {
        let layout = layout(headerHeight: headerHeight, maximumVisibleRows: maximumVisibleRows)
        let viewport = Rect(rect.x, rect.y + headerHeight, rect.width, max(0, rect.height - headerHeight))
        list.commands.append(.clip(viewport))
        defer { list.commands.append(.unclip) }
        if matches.isEmpty {
            list.commands.append(
                .centerText(
                    Rect(rect.x + 12, viewport.y + 12, max(0, rect.width - 24), 22),
                    query.isEmpty ? "No options available" : "No matching options", 12, .muted, false))
            if viewport.height >= 72 {
                list.commands.append(
                    .centerText(
                        Rect(rect.x + 12, viewport.y + 40, max(0, rect.width - 24), 22),
                        "Try another search or clear the field.", 11, .muted, false))
            }
            return
        }
        if let selected = highlightedRow {
            let position = highlightPosition.flatMap { $0.isFinite ? $0 : nil } ?? Double(selected) * layout.rowStride
            let pill = Rect(
                rect.x + 6, rect.y + headerHeight + position - Double(firstVisibleRow) * layout.rowStride,
                max(0, rect.width - 12), layout.rowHeight)
            list.commands.append(.rounded(pill, 8, .raised))
        }
        for rowIndex in layout.visibleRange(firstRow: firstVisibleRow) {
            let index = matches[rowIndex]
            let choice = choices[index]
            let local = layout.row(index: rowIndex, firstRow: firstVisibleRow, width: rect.width)
            let row = Rect(rect.x + local.x, rect.y + local.y, local.width, local.height)
            Self.drawRow(choice, in: row, indicator: indicator, selectionProgress: selections[index], into: &list)
            let visible = row.clipped(to: viewport)
            if choice.enabled, visible.width > 0, visible.height == row.height {
                list.hits.append(
                    ControlRegion<List.Action>(
                        visible, action, String(index),
                        accessibility: .init(
                            label: choice.title + (choice.selected && indicator != .checkbox ? ", selected" : "")
                                + (choice.detail.isEmpty ? "" : ", " + choice.detail),
                            role: indicator == .radio ? .radio : (indicator == .checkbox ? .checkbox : .menuItem),
                            checked: choice.selected)))
            }
        }
    }
    /// Actual shared row renderer: legacy menus retain trailing indicators;
    /// source option lists use a leading checkbox and highlighted query text.
    public static func drawRow<List: ControlDrawing>(
        _ choice: UIChoice, in row: Rect, indicator: Indicator = .check, selectionProgress: Double? = nil,
        query: String = "", checkboxLeading: Bool = false, inlineDetailTitleWidth: Double? = nil, into list: inout List
    ) {
        var x = row.x + 12
        let y = row.y + (choice.detail.isEmpty || inlineDetailTitleWidth != nil ? (row.height - 18) / 2 : 7)
        let ink: Ink = choice.enabled ? .text : .muted
        if indicator == .checkbox && checkboxLeading {
            UIControls.checkbox(
                "", checked: choice.selected, in: Rect(x, row.y + (row.height - 16) / 2, 16, 16),
                state: choice.enabled ? .normal : .disabled, position: selectionProgress, action: nil, into: &list)
            x += 24
        }
        if let leading = choice.leading {
            list.text(leading, x, y, 20, size: 13)
            x += 24
        }
        if let dot = choice.dot {
            list.commands.append(.ellipse(Rect(x, y + 5, 8, 8), dot))
            x += 16
        }
        if let icon = choice.icon {
            list.commands.append(.icon(Rect(x, y + 1, 15, 15), icon, .muted))
            x += 23
        }
        let caption = Rect(x, y, max(0, row.x + row.width - (checkboxLeading ? 12 : 32) - x), 20)
        let titleWidth = inlineDetailTitleWidth.map { min(caption.width, max(0, $0)) } ?? caption.width
        let runs = Self.titleRuns(choice, query: query)
        if runs.count == 1 {
            list.text(choice.title, caption.x, caption.y, titleWidth, size: 13, ink: ink)
        } else {
            list.commands.append(.styledText(Rect(caption.x, caption.y, titleWidth, caption.height), runs, 13, false))
        }
        if !choice.detail.isEmpty {
            if let inlineDetailTitleWidth {
                let hintX = caption.x + min(caption.width, max(0, inlineDetailTitleWidth)) + 8
                list.text(choice.detail, hintX, y + 1, max(0, caption.x + caption.width - hintX), size: 12, ink: .muted)
            } else {
                list.text(choice.detail, row.x + 12, row.y + 28, max(0, row.width - 44), size: 10, ink: .muted)
            }
        }
        let target = Rect(row.x + row.width - 28, row.y + (row.height - 18) / 2, 18, 18)
        if indicator == .radio {
            UIControls.radio(
                "", selected: choice.selected, in: Rect(target.x + 2, target.y, target.width, target.height),
                state: choice.enabled ? .normal : .disabled, action: nil, into: &list)
        } else if indicator == .checkbox && !checkboxLeading {
            UIControls.checkbox(
                "", checked: choice.selected, in: target, state: choice.enabled ? .normal : .disabled,
                position: selectionProgress, action: nil, into: &list)
        } else if indicator == .check && choice.selected {
            list.commands.append(.icon(Rect(target.x + 4, y + 2, 14, 14), .check, ink))
        }
    }
    public static func titleRuns(_ choice: UIChoice, query: String) -> [StyledTextRun] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let ink: Ink = choice.enabled ? .text : .muted
        guard !q.isEmpty, let hit = choice.title.range(of: q, options: .caseInsensitive) else {
            return [StyledTextRun(choice.title, ink)]
        }
        return [
            StyledTextRun(String(choice.title[..<hit.lowerBound]), ink),
            StyledTextRun(String(choice.title[hit]), ink, style: TextStyle(bold: true)),
            StyledTextRun(String(choice.title[hit.upperBound...]), ink),
        ]
    }

}
