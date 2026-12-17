import Foundation

extension UISettingsPage {
    public struct NavItem: Sendable { public let index: Int, rect: Rect, visible: Rect }
    public struct RowLayout: Sendable {
        public let row: Row, rect, label: Rect, control: Rect, labelLines, detailLines: [String]
    }
    public struct Layout: Sendable {
        public let bounds, nav, panel, heading, description: Rect
        public let horizontal: Bool, navItems: [NavItem], rows: [RowLayout], failure: Rect?, failureLines: [String],
            navContentWidth, scrollOffset: Double
    }
    public func layout(in rect: Rect, scrollOffset: Double = 0, coarse: Bool = false) -> Layout {
        let horizontal = rect.width > 0 && rect.width < 600
        let navHeight = 54.0
        let pad = horizontal ? 16.0 : 24.0
        let nav = Rect(
            rect.x, rect.y, horizontal ? rect.width : min(200, rect.width),
            horizontal ? navHeight : max(400, rect.height))
        let panelX = horizontal ? rect.x : rect.x + nav.width
        let panelY = horizontal ? rect.y + navHeight : rect.y
        let panelWidth = max(0, rect.width - (horizontal ? 0 : nav.width))
        let contentWidth = max(0, panelWidth - pad * 2)
        var navItems: [NavItem] = []
        var nx = nav.x + 10.0
        let navWidths = sections.map { UIFeedbackText.width($0.label, size: 13) + 45 }
        let navContentWidth = navWidths.reduce(20, +) + Double(max(0, sections.count - 1)) * 2
        let scroll = horizontal ? min(max(0, scrollOffset), max(0, navContentWidth - nav.width)) : 0
        for index in sections.indices {
            let box =
                horizontal
                ? Rect(nx - scroll, nav.y + 10, navWidths[index], 34)
                : Rect(nav.x + 10, nav.y + 10 + Double(index) * 36, max(0, nav.width - 20), 34)
            navItems.append(.init(index: index, rect: box, visible: box.clipped(to: nav)))
            nx += navWidths[index] + 2
        }
        let heading = Rect(panelX + pad, panelY + (horizontal ? 16 : 20), max(0, contentWidth - 80), 24)
        let descLines = Self.lines(activeSection?.description ?? "", width: contentWidth, size: 13)
        let description = Rect(heading.x, heading.y + 28, contentWidth, Double(descLines.count) * 19)
        var y = description.y + description.height + (descLines.isEmpty ? 0 : 16)
        var failureRect: Rect?
        var failureLines: [String] = []
        if let failure {
            failureLines = Self.lines(failure.text, width: max(1, contentWidth - 24), size: 13)
            failureRect = Rect(heading.x, y, contentWidth, Double(failureLines.count) * 19 + 16)
            y += Double(failureLines.count) * 19 + 28
        }
        var rows: [RowLayout] = []
        for row in activeSection?.rows ?? [] {
            let controlWidth: Double
            let controlHeight = coarse ? 40.0 : 36.0
            switch row.kind {
            case .toggle: controlWidth = 36
            case .text: controlWidth = horizontal ? contentWidth : min(220, contentWidth)
            case .select: controlWidth = horizontal ? contentWidth : min(180, contentWidth)
            case .action(let title):
                controlWidth = min(contentWidth, max(72, UIFeedbackText.width(title, size: 12) + 24))
            }
            let toggle: Bool
            if case .toggle = row.kind { toggle = true } else { toggle = false }
            // flex-wrap: the source label is an indivisible span, bounded only
            // by the panel. Text and select take a full second line on mobile.
            let desiredLabelWidth = min(
                contentWidth,
                max(UIFeedbackText.width(row.label, size: 13), UIFeedbackText.width(row.description, size: 12)))
            let stacked =
                (!toggle && horizontal
                    && {
                        if case .action = row.kind { return false }
                        return true
                    }()) || (!toggle && desiredLabelWidth + controlWidth + 16 > contentWidth)
            let labelWidth = stacked ? contentWidth : max(0, contentWidth - controlWidth - 16)
            let labels = Self.lines(row.label, width: labelWidth, size: 13)
            let details = Self.lines(row.description, width: labelWidth, size: 12)
            let textHeight = Double(labels.count) * 19 + (details.isEmpty ? 0 : 2 + Double(details.count) * 18)
            let rowHeight =
                24 + (stacked ? textHeight + 8 + controlHeight : max(textHeight, toggle ? 22 : controlHeight))
            let rowRect = Rect(heading.x, y, contentWidth, rowHeight)
            let control = Rect(
                stacked ? heading.x : heading.x + contentWidth - controlWidth,
                stacked ? y + 12 + textHeight + 8 : y + (rowHeight - (toggle ? 22 : controlHeight)) / 2, controlWidth,
                toggle ? 22 : controlHeight)
            rows.append(
                .init(
                    row: row, rect: rowRect, label: Rect(heading.x, y + 12, labelWidth, textHeight), control: control,
                    labelLines: labels, detailLines: details))
            y += rowHeight
        }
        let height = max(400, horizontal ? 0 : Double(sections.count) * 36 + 18, y - rect.y + (horizontal ? 16 : 20))
        let bounds = Rect(rect.x, rect.y, rect.width, height)
        return .init(
            bounds: bounds, nav: Rect(nav.x, nav.y, nav.width, horizontal ? navHeight : height),
            panel: Rect(panelX, panelY, panelWidth, max(0, height - (panelY - rect.y))), heading: heading,
            description: description, horizontal: horizontal, navItems: navItems, rows: rows, failure: failureRect,
            failureLines: failureLines, navContentWidth: navContentWidth, scrollOffset: scroll)
    }
    public static func lines(_ value: String, width: Double, size: Double) -> [String] {
        value.isEmpty ? [] : TextTypography.chunks(value, width: max(1, width), size: size, mono: false).map(\.text)
    }
}
