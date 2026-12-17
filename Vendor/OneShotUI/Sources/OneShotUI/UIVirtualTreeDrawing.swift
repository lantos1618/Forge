import Foundation

extension UIVirtualTree {
    /// Rows here are the already prepared source window plus six-row overscan
    /// and the retained selection. No flatten, set construction, prefix rebuild,
    /// label measurement, time sampling or state mutation occurs while drawing.
    public func draw<L: ControlDrawing>(
        id: String = "tree", focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard visible, bounds.width > 0, bounds.height > 0 else { return }
        let tree = ControlRegion<L.Action>(
            clip, .choose, id,
            accessibility: .init(
                label: ariaLabel,
                help:
                    "Up and Down move; Right opens or enters a folder; Left closes or selects its parent. Page Up and Page Down move a page; Home and End jump. Enter opens a file or toggles a folder.",
                role: .tree, only: true, multiselectable: false))
        list.hits.append(tree)
        if document.entries.isEmpty {
            list.text("No items", bounds.x + 12, bounds.y + 12, max(0, bounds.width - 24), ink: .muted)
            return
        }
        let base = compact ? 4.0 : 8.0
        let step = compact ? 12.0 : 16.0
        let selectedPosition = selectedID.flatMap { visibleIndex[$0] } ?? 0
        let selection =
            visibleIndices.indices.contains(selectedPosition) ? document.entries[visibleIndices[selectedPosition]] : nil
        let activeOwner: String? = selection.flatMap { e in
            e.folder && expanded.contains(e.id) ? e.id : e.parent.map { document.entries[$0].id }
        }
        list.commands.append(.clip(clip))
        for p in mountedPositions {
            let e = document.entries[visibleIndices[p]]
            let r = Rect(bounds.x, bounds.y + starts[p] - scrollY, bounds.width, rowHeight)
            let shown = r.clipped(to: clip)
            let onscreen = shown.width > 0 && shown.height > 0
            let selected = e.id == selectedID
            let rowID = rowID(e.id, prefix: id)
            let x = r.x + base + Double(e.depth) * step
            var hit = ControlRegion<L.Action>(
                onscreen ? shown : Rect(clip.x, clip.y, 0, 0), .choose, rowID,
                accessibility: .init(
                    label: e.label + (compact || e.count.isEmpty ? "" : " " + e.count), parentID: id, level: e.depth,
                    role: .row, checked: selected, only: !onscreen, positionInSet: e.position, setSize: e.siblings),
                keyboardID: rowID)
            if e.folder { hit.accessibility.expanded = expanded.contains(e.id) }
            list.hits.append(hit)
            if onscreen {
                list.commands.append(.clip(shown))
                if selected {
                    list.commands.append(.rounded(r, 6, .selected))
                } else if hovered == rowID {
                    list.commands.append(.rounded(r, 6, .raised))
                }
                if focused == rowID { list.commands.append(.roundedStroke(r.inset(1), 6, 2, .accent)) }
            }
            if lines {
                for (depth, index) in e.path.enumerated() {
                    let own = depth == e.depth - 1
                    let continues = e.rails[depth + 1]
                    guard own || continues else { continue }
                    let owner = document.entries[index]
                    let value = lineID(owner: owner.id, row: e.id, prefix: id)
                    let gx = r.x + base + Double(depth) * step + 7
                    // ui-target's ::after expands the thin guide button to a
                    // 24px fine / 36px coarse target, centred on its column.
                    let targetWidth = max(step, rowHeight == 36 ? 36.0 : 24.0)
                    let lineRect = Rect(gx - targetWidth / 2, r.y, targetWidth, rowHeight).clipped(to: clip)
                    let lineShown = lineRect.width > 0 && lineRect.height > 0
                    let line = ControlRegion<L.Action>(
                        lineShown ? lineRect : Rect(clip.x, clip.y, 0, 0), .choose, value,
                        accessibility: .init(
                            label: "Collapse " + owner.label, parentID: rowID, role: .button, only: !lineShown))
                    list.hits.append(line)
                    if onscreen {
                        let ink: Ink =
                            (hotOwner == owner.id || hovered == value)
                            ? .muted : (owner.id == activeOwner ? .accent : .line)
                        list.commands.append(
                            .line(gx, r.y, gx, own && !continues ? r.y + rowHeight / 2 : r.y + rowHeight, 1, ink))
                        if own {
                            let reach = step - 7 + (e.folder ? -1.0 : 10.0)
                            list.commands.append(
                                .line(gx, r.y + rowHeight / 2, gx + reach, r.y + rowHeight / 2, 1, ink))
                        }
                    }
                }
            }
            if onscreen {
                if e.folder {
                    list.commands.append(
                        .rotatedIcon(
                            Rect(x + 1.5, r.y + (rowHeight - 11) / 2, 11, 11), .chevronRight, .muted,
                            rotation(for: e.id) * Double.pi / 2))
                }
                let iconRect = Rect(x + 20, r.y + (rowHeight - 15) / 2, 15, 15)
                let icon = e.icon ?? (e.folder ? .folder : .note)
                if e.folder, expanded.contains(e.id) {
                    list.commands.append(.rounded(iconRect.inset(2), 2, .warning.opacity(0.25)))
                }
                list.commands.append(.icon(iconRect, icon, e.icon != nil ? .muted : Self.iconInk(e)))
                let countWidth = compact ? 0.0 : 60.0
                let textX = x + 41
                list.text(
                    e.label, textX, r.y + (rowHeight - (rowHeight == 36 ? 18 : 16)) / 2,
                    max(0, r.x + r.width - 8 - countWidth - textX), size: rowHeight == 36 ? 14 : compact ? 12 : 13,
                    ink: selected ? .accent : .text)
                if !compact {
                    list.commands.append(
                        .rightText(
                            Rect(
                                max(r.x, r.x + r.width - 66), r.y + (rowHeight - 14) / 2, min(58, max(0, r.width - 8)),
                                14), e.count, 11, .muted, false))
                }
                list.commands.append(.unclip)
                if e.folder {
                    // The source chevron cell has z-index:1 over the widened
                    // thread buttons. Keep it a pointer alias of its row,
                    // without creating another native accessibility element.
                    let chevron = Rect(x, r.y + (rowHeight - 14) / 2, 14, 14).clipped(to: clip)
                    if chevron.width > 0, chevron.height > 0 {
                        let overlay = ControlRegion<L.Action>(
                            chevron, .choose, rowID, accessibility: .init(hidden: true), keyboardID: rowID)
                        list.hits.append(overlay)
                    }
                }
            }
        }
        list.commands.append(.unclip)
    }
    private static func iconInk(_ e: Entry) -> Ink {
        if e.folder { return .warning }
        switch e.label.split(separator: ".").last.map(String.init) ?? "" {
        case "tsx", "ts", "jsx": return .accent
        case "js", "json": return .warning
        case "css": return .syntaxNumber
        case "svg", "png", "jpg": return .syntaxString
        default: return .muted
        }
    }
}
