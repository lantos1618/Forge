import CoreText
import Foundation

/// Shared Kbd treatment from primitives.tsx: fixed LTR mono label, muted fill,
/// secondary foreground, line border, 4px horizontal padding.
public enum UIShortcutKeycap {
    public static func width(_ text: String) -> Double {
        let line = CTLineCreateWithAttributedString(
            TextTypography.attributed([.init(text, .muted)], size: 11, mono: true))
        return max(14, ceil(CTLineGetTypographicBounds(line, nil, nil, nil)) + 10)
    }
    public static func draw<L: ControlDrawing>(_ text: String, in rect: Rect, into list: inout L) {
        guard rect.width > 0, rect.height > 0 else { return }
        list.commands.append(.rounded(rect, 4, .raised))
        list.commands.append(.roundedStroke(rect.inset(0.5), 4, 1, .line))
        list.commands.append(.centerText(rect, text, 11, .muted, true))
    }
}

extension UIShortcutSheet {
    public func draw<L: ControlDrawing>(layout: Layout, id: String, in origin: Rect, into list: inout L) {
        guard layout.width > 0, origin.width == layout.width else { return }
        func offset(_ r: Rect) -> Rect { Rect(origin.x + r.x, origin.y + r.y, r.width, r.height) }
        for (groupIndex, section) in layout.sections.enumerated() {
            let groupID = id + ".group.\(groupIndex)"
            let group = ControlRegion<L.Action>(
                offset(section.bounds), .choose, groupID,
                accessibility: .init(label: section.title, role: .group, only: true), keyboardID: nil)
            list.hits.append(group)
            for (index, line) in section.headingLines.enumerated() {
                list.commands.append(
                    .styledText(
                        Rect(
                            origin.x + section.heading.x, origin.y + section.heading.y + Double(index) * 16.5,
                            section.heading.width, 16.5), [.init(line, .muted.opacity(0.8), style: .init(bold: true))],
                        11, false))
            }
            for (rowIndex, row) in section.rows.enumerated() {
                for (index, line) in row.labelLines.enumerated() {
                    list.text(
                        line, origin.x + row.label.x, origin.y + row.label.y + Double(index) * 19.5, row.label.width,
                        size: 13)
                }
                for (key, rect) in zip(row.item.keys, row.keyRects) {
                    UIShortcutKeycap.draw(key, in: offset(rect), into: &list)
                }
                if row.separator {
                    let r = offset(row.bounds)
                    list.commands.append(
                        .line(r.x, r.y + r.height - 0.5, r.x + r.width, r.y + r.height - 0.5, 1, .line))
                }
                let hit = ControlRegion<L.Action>(
                    offset(row.bounds), .choose, groupID + ".row.\(rowIndex)",
                    accessibility: .init(
                        label: row.item.label + ": " + row.item.keys.joined(separator: " "), parentID: groupID,
                        role: .staticText, only: true), keyboardID: nil)
                list.hits.append(hit)
            }
        }
    }
}
