import Foundation

/// Display-only keyboard bindings. A sheet never dispatches the listed actions.
public struct UIShortcutGroup: Sendable, Equatable {
    public struct Item: Sendable, Equatable {
        public var label: String, keys: [String]
        public init(_ label: String, _ keys: [String]) {
            self.label = label
            self.keys = keys
        }
    }
    public var title: String, items: [Item]
    public init(_ title: String, items: [Item]) {
        self.title = title
        self.items = items
    }
}

/// Pinned ShortcutSheet grid: one column by default, two at the viewport's
/// 640px breakpoint when requested. Coordinates are local and drawing is pure.
public struct UIShortcutSheet: Sendable {
    public var groups: [UIShortcutGroup], columns: Int
    public init(groups: [UIShortcutGroup], columns: Int = 1) {
        self.groups = groups
        self.columns = columns == 2 ? 2 : 1
    }
    public struct Layout: Sendable {
        public struct Row: Sendable {
            public let item: UIShortcutGroup.Item, bounds, label: Rect, labelLines: [String], keyRects: [Rect],
                separator: Bool
        }
        public struct Section: Sendable {
            public let title: String, bounds, heading: Rect, headingLines: [String], rows: [Row]
        }
        public let width, height: Double, columnCount: Int, sections: [Section]
    }
    public func measure(width: Double, viewportWidth: Double) -> Layout {
        guard width.isFinite, width > 0, width <= 16384, viewportWidth.isFinite, viewportWidth >= 0 else {
            return Layout(width: 0, height: 0, columnCount: 1, sections: [])
        }
        let count = columns == 2 && viewportWidth >= 640 ? 2 : 1
        let w = max(0, (width - Double(count - 1) * 20) / Double(count))
        var sections: [Layout.Section] = []
        var y = 0.0
        for start in stride(from: 0, to: groups.count, by: count) {
            var rowHeight = 0.0
            for col in 0..<count where start + col < groups.count {
                let group = groups[start + col]
                let x = Double(col) * (w + 20)
                let headings = TextTypography.chunks(group.title.uppercased(), width: max(1, w), size: 11, mono: false)
                    .map(\.text)
                let heading = Rect(x, y, w, Double(headings.count) * 16.5)
                var ry = y + heading.height + 6
                var rows: [Layout.Row] = []
                for (index, item) in group.items.enumerated() {
                    let widths = item.keys.map { UIShortcutKeycap.width($0) }
                    let keyWidth = widths.reduce(0, +) + Double(max(0, widths.count - 1)) * 4
                    let labelWidth = max(1, w - keyWidth - (item.keys.isEmpty ? 0 : 8))
                    let lines = TextTypography.chunks(item.label, width: labelWidth, size: 13, mono: false).map(\.text)
                    let textHeight = max(19.5, Double(lines.count) * 19.5)
                    let separator = index < group.items.count - 1
                    let h = max(19.5, textHeight) + 12 + (separator ? 1 : 0)
                    var kx = x + w - keyWidth
                    let keyRects = widths.map { kw -> Rect in
                        defer { kx += kw + 4 }
                        return Rect(kx, ry + 6 + (textHeight - 18.5) / 2, kw, 18.5)
                    }
                    rows.append(
                        .init(
                            item: item, bounds: Rect(x, ry, w, h), label: Rect(x, ry + 6, labelWidth, textHeight),
                            labelLines: lines, keyRects: keyRects, separator: separator))
                    ry += h
                }
                sections.append(
                    .init(
                        title: group.title, bounds: Rect(x, y, w, ry - y), heading: heading, headingLines: headings,
                        rows: rows))
                rowHeight = max(rowHeight, ry - y)
            }
            y += rowHeight + (start + count < groups.count ? 12 : 0)
        }
        return Layout(width: width, height: y, columnCount: count, sections: sections)
    }
}
