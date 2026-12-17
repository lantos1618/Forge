import Foundation

extension UICommandPalette {
    /// Native editors cover layout.input and own caret/selection/IME. The host
    /// supplies modal responder containment; display-list hits carry list semantics.
    public func draw<L: ControlDrawing>(
        id: String = "command.palette", nativeInput: Bool = false, focused: String? = nil, hovered: String? = nil,
        into list: inout L
    ) {
        guard mounted, let g = layout else { return }
        list.commands.append(.fill(g.viewport, Ink(0, 0, 0, 0.4 * backdropOpacity)))
        if open {
            list.hits.append(
                ControlRegion<L.Action>(g.viewport, .choose, id + ".outside", accessibility: .init(hidden: true)))
        }
        var panel = DrawingList<L.Action>(width: g.viewport.width, height: g.viewport.height)
        panel.commands.append(.backdrop(g.panel, 12, 1))
        panel.commands.append(.rounded(g.panel, 12, .panel))
        panel.commands.append(.roundedStroke(g.panel, 12, 1, .line))
        panel.commands.append(.clipRounded(g.panel, 12))
        panel.hits.append(ControlRegion<L.Action>(g.panel, .choose, id + ".shield", accessibility: .init(hidden: true)))
        let dialog = ControlRegion<L.Action>(
            g.panel, .choose, id + ".dialog",
            accessibility: .init(
                label: "Command palette", help: "Modal dialog", role: .dialog, only: true, busy: loading, modal: true))
        panel.hits.append(dialog)
        panel.commands.append(.icon(Rect(g.header.x + 16, g.header.y + 16, 16, 16), .search, .muted))
        for (i, rect) in g.breadcrumbs.enumerated() {
            panel.commands.append(.rounded(rect, 4, .raised))
            panel.text(pages[i].command.label, rect.x + 6, rect.y + 2, max(0, rect.width - 12), size: 12, ink: .muted)
            panel.text("/", rect.x + rect.width + 4, rect.y + 2, 8, size: 12, ink: .muted)
            let crumb = ControlRegion<L.Action>(
                rect, .choose, id + ".back.\(i)",
                accessibility: .init(
                    label: "Back to " + (i == 0 ? "all commands" : pages[i - 1].command.label),
                    parentID: id + ".dialog", role: .button))
            panel.hits.append(crumb)
        }
        if !nativeInput {
            panel.text(
                query.isEmpty ? searchPlaceholder : query, g.input.x, g.input.y + 14, g.input.width, size: 16,
                ink: query.isEmpty ? .muted : .text)
        }
        let input = ControlRegion<L.Action>(
            g.input, .choose, id + ".input",
            accessibility: .init(
                label: searchLabel, parentID: id + ".dialog",
                help:
                    "Up and Down move through results. Enter runs or opens. Backspace on an empty search goes back. Escape closes.",
                role: .combobox, controlsID: id + ".results",
                activeDescendantID: self.list.indices.contains(active) ? id + ".option.\(active)" : nil, busy: loading,
                expanded: open, hidden: nativeInput))
        panel.hits.append(input)
        if loading {
            panel.commands.append(
                .rotatedIcon(
                    Rect(g.header.x + g.header.width - 30, g.header.y + 17, 14, 14), .spinner, .muted,
                    reducedMotion ? 0 : lastTime * 2 * Double.pi))
        }
        panel.commands.append(
            .line(
                g.header.x, g.header.y + g.header.height, g.header.x + g.header.width, g.header.y + g.header.height, 1,
                .line))
        if let error = currentError, let box = g.error {
            panel.commands.append(.icon(Rect(box.x + 16, box.y + 9, 13, 13), .warning, .danger))
            panel.text(error, box.x + 35, box.y + 8, max(0, box.width - 51), size: 12, ink: .danger)
            let alert = ControlRegion<L.Action>(
                box, .choose, id + ".error",
                accessibility: .init(label: error, help: "Alert", role: .staticText, only: true))
            panel.hits.append(alert)
            panel.commands.append(.line(box.x, box.y + box.height, box.x + box.width, box.y + box.height, 1, .line))
        }
        let results = ControlRegion<L.Action>(
            g.list, .choose, id + ".results",
            accessibility: .init(
                label: "Results", parentID: id + ".dialog", role: .listbox, only: true, busy: loading,
                setSize: self.list.count))
        panel.hits.append(results)
        panel.commands.append(.clip(g.list))
        if self.list.isEmpty {
            let status = ControlRegion<L.Action>(
                g.list, .choose, id + ".status",
                accessibility: .init(
                    label: g.emptyLines.joined(separator: " "), parentID: id + ".results", help: "Status",
                    role: .staticText, only: true))
            panel.hits.append(status)
            for (i, line) in g.emptyLines.enumerated() {
                let width = min(max(0, g.list.width - 60), UIFeedbackText.width(line, size: 13))
                let box = Rect(g.list.x + (g.list.width - width) / 2, g.list.y + 30 + Double(i) * 20, width, 20)
                let quoted = "“\(suggestedQuery)”"
                if !loading, currentError == nil, pages.isEmpty, !suggestedQuery.isEmpty,
                    let match = line.range(of: quoted)
                {
                    let before = String(line[..<match.lowerBound])
                    let after = String(line[match.upperBound...])
                    let prefix = UIFeedbackText.width(before, size: 13)
                    let suggestWidth = UIFeedbackText.width(quoted, size: 13)
                    panel.commands.append(
                        .styledText(
                            box,
                            [
                                .init(before, .muted), .init(quoted, .accent, style: .init(bold: true)),
                                .init(after, .muted),
                            ], 13, false))
                    panel.hits.append(
                        ControlRegion<L.Action>(
                            Rect(box.x + prefix, box.y, suggestWidth, 20), .choose, id + ".suggest",
                            accessibility: .init(label: "Try " + suggestedQuery, role: .button)))
                } else {
                    panel.text(line, box.x, box.y, box.width, size: 13, ink: .muted)
                }
            }
        }
        if !virtualized, self.list.indices.contains(active) {
            panel.commands.append(
                .rounded(
                    Rect(
                        g.list.x + 6, g.list.y + activeIndicatorY - g.scrollOffset, max(0, g.list.width - 12),
                        g.rowHeight), 6, .raised))
        }
        for rowIndex in g.renderedRows {
            let row = g.rows[rowIndex]
            guard let box = g.rowRect(rowIndex) else { continue }
            switch row.kind {
            case .heading(let title):
                panel.text(title, box.x + 8, box.y + 8, max(0, box.width - 24), size: 11, ink: .muted)
            case .option(let i):
                let hit = self.list[i]
                let c = hit.command
                let visible = box.clipped(to: g.list)
                let onScreen = visible.width > 0 && visible.height > 0
                // Keep-active mounting does not make offscreen rows pointer targets.
                if onScreen {
                    if virtualized, i == active { panel.commands.append(.rounded(box, 6, .raised)) }
                    let trailing = c.nested ? 22.0 : (!g.coarse && i == active ? 26.0 : 0)
                    let shortcutWidth = !g.coarse ? c.shortcut.map { UIFeedbackText.width($0, size: 11) + 12 } ?? 0 : 0
                    var x = box.x + 8
                    if let icon = c.icon {
                        panel.commands.append(.icon(Rect(x, box.y + (box.height - 15) / 2, 15, 15), icon, .muted))
                        x += 23
                    }
                    let available = max(0, box.x + box.width - 8 - trailing - shortcutWidth - x)
                    let titleWidth = min(available, g.titleWidths[i] ?? available)
                    let words = Self.sourceWords(query.lowercased())
                    panel.commands.append(
                        .styledText(
                            Rect(x, box.y + (box.height - 20) / 2, titleWidth, 20), Self.marked(c.label, words: words),
                            13, false))
                    let detail = hit.tags.isEmpty ? c.hint : "· " + hit.tags.joined(separator: " · ")
                    if let detail {
                        panel.text(
                            detail, x + titleWidth + 8, box.y + (box.height - 18) / 2,
                            max(0, available - titleWidth - 8), size: 12, ink: .muted)
                    }
                    var right = box.x + box.width - 8
                    if c.nested {
                        panel.commands.append(
                            .icon(Rect(right - 14, box.y + (box.height - 14) / 2, 14, 14), .chevronRight, .muted))
                        right -= 22
                    } else if i == active, !g.coarse {
                        Self.kbd("↵", in: Rect(right - 20, box.y + (box.height - 20) / 2, 20, 20), into: &panel)
                        right -= 26
                    }
                    if let shortcut = c.shortcut, !g.coarse {
                        Self.kbd(
                            shortcut, in: Rect(right - shortcutWidth, box.y + (box.height - 20) / 2, shortcutWidth, 20),
                            into: &panel)
                    }
                }
                let option = ControlRegion<L.Action>(
                    onScreen ? visible : Rect(g.list.x, g.list.y, 0, 0), .choose, id + ".option.\(i)",
                    accessibility: .init(
                        label: c.label + (c.hint.map { ", " + $0 } ?? "")
                            + (hit.tags.isEmpty ? "" : ", " + hit.tags.joined(separator: ", ")),
                        parentID: id + ".results", help: c.nested ? "Opens a nested page" : nil, role: .option,
                        checked: i == active, only: !onScreen, positionInSet: i + 1, setSize: self.list.count))
                panel.hits.append(option)
            }
        }
        panel.commands.append(.unclip)
        if !g.coarse {
            panel.commands.append(.line(g.footer.x, g.footer.y, g.footer.x + g.footer.width, g.footer.y, 1, .line))
            let action = self.list.indices.contains(active) && self.list[active].command.nested ? "open" : "run"
            let text = "↑ ↓ move    ↵ " + action + (!pages.isEmpty ? "    ⌫ back" : "") + "    esc close"
            panel.text(text, g.footer.x + 12, g.footer.y + 9, max(0, g.footer.width - 100), size: 11, ink: .muted)
            panel.commands.append(
                .rightText(
                    Rect(g.footer.x + max(0, g.footer.width - 104), g.footer.y + 9, min(92, g.footer.width), 16),
                    resultAnnouncement, 11, .muted, false))
        }
        panel.commands.append(.unclip)
        let firstPanelHit = list.hits.count
        UIFeedbackDrawing.append(
            panel, dy: panelY, scale: panelScale,
            anchor: .init(g.panel.x + g.panel.width / 2, g.panel.y + g.panel.height / 2), opacity: panelOpacity,
            interactive: open, clip: g.viewport, into: &list)
        if open {
            for i in firstPanelHit..<list.hits.count where list.hits[i].accessibility.only == true {
                list.hits[i].accessibility.hidden = false
            }
        }
    }
    private static func kbd<L: ControlDrawing>(_ text: String, in rect: Rect, into list: inout L) {
        list.commands.append(.rounded(rect, 4, .panel))
        list.commands.append(.roundedStroke(rect, 4, 1, .line))
        list.commands.append(.centerText(rect, text, 11, .muted, false))
    }
    /// All case-insensitive query words are marked, with regex metacharacters escaped.
    public static func marked(_ text: String, words: [String]) -> [StyledTextRun] {
        guard !words.isEmpty,
            let regex = try? NSRegularExpression(
                pattern: words.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|"),
                options: .caseInsensitive)
        else { return [.init(text, .text)] }
        let source = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: source.length))
        var at = 0
        var runs: [StyledTextRun] = []
        for match in matches {
            if match.range.location > at {
                runs.append(
                    .init(source.substring(with: NSRange(location: at, length: match.range.location - at)), .muted))
            }
            runs.append(.init(source.substring(with: match.range), .text, style: .init(bold: true)))
            at = match.range.location + match.range.length
        }
        if at < source.length { runs.append(.init(source.substring(from: at), .muted)) }
        return runs.isEmpty ? [.init(text, .muted)] : runs
    }
}
