import Foundation

extension UIAICanvas {
    public func draw<L: ControlDrawing>(
        id: String = "ai.canvas", focused: String? = nil, hovered: String? = nil, nativeInputs: Set<String> = [],
        into list: inout L
    ) {
        guard visible, !disposed, let g = layout else { return }
        let viewport = g.bounds.clipped(to: lastViewport)
        let start = list.hits.count
        list.commands.append(.clipRounded(g.bounds, 10))
        list.fill(g.bounds, .panel)
        list.fill(g.chat, .raised.opacity(0.35))
        if g.narrow {
            list.commands.append(.line(g.chat.x, g.document.y, g.chat.x + g.chat.width, g.document.y, 1, .line))
        } else {
            list.commands.append(.line(g.document.x, g.chat.y, g.document.x, g.chat.y + g.chat.height, 1, .line))
        }
        drawLog(id: id, in: g, focused: focused, into: &list)
        if let suggestion = nextSuggestion, g.suggestion.height > 0 {
            UIControls.button(
                suggestion, in: g.suggestion, variant: .secondary,
                state: focused == id + ".suggestion" ? .focused : .normal, icon: .star, action: .choose,
                value: id + ".suggestion", into: &list)
        }
        list.commands.append(.rounded(g.input, g.input.height / 2, .panel.opacity(canRespond ? 1 : 0.6)))
        list.commands.append(
            .roundedStroke(g.input.inset(0.5), g.input.height / 2, 1, focused == id + ".input" ? .muted : .line))
        if !nativeInputs.contains(id + ".input") {
            let text = draft.isEmpty ? (canRespond ? "Ask for a change" : "No assistant connected") : draft
            list.text(
                text, g.inputContent.x, g.inputContent.y + max(0, (g.inputContent.height - 20) / 2),
                g.inputContent.width, size: coarse ? 16 : 13, ink: draft.isEmpty ? .muted : .text)
        }
        let input = ControlRegion<L.Action>(
            g.inputContent, .choose, id + ".input",
            accessibility: .init(label: "Ask for a change", role: .group, enabled: canRespond),
            keyboardID: id + ".input")
        list.hits.append(input)
        UIControls.button(
            "", in: g.send, variant: .primary,
            state: busy || !canRespond || UICommandPalette.sourceTrim(draft).isEmpty
                ? .disabled : (focused == id + ".send" ? .focused : .normal), icon: .send, action: .choose,
            value: id + ".send", accessibilityLabel: UIStrings.Action.send, into: &list)
        list.commands.append(
            .line(
                g.header.x, g.header.y + g.header.height, g.header.x + g.header.width, g.header.y + g.header.height, 1,
                .line))
        if g.fileLabel.width > 0 {
            list.commands.append(.icon(Rect(g.fileLabel.x, g.fileLabel.y + 3, 13, 13), .artifact, .muted))
            list.text(file, g.fileLabel.x + 19, g.fileLabel.y, max(0, g.fileLabel.width - 19), size: 13)
        }
        UIControls.segments(
            ["Code", "Preview"], selected: view == .code ? 0 : 1, in: g.modes,
            values: [id + ".mode.code", id + ".mode.preview"],
            focused: focused == id + ".mode.code" ? 0 : (focused == id + ".mode.preview" ? 1 : nil), into: &list)
        UIControls.button(
            "", in: g.previous, variant: .ghost,
            state: current == 0 || edit != nil ? .disabled : (focused == id + ".previous" ? .focused : .normal),
            icon: .chevronLeft, action: .choose, value: id + ".previous", accessibilityLabel: "Previous version",
            into: &list)
        list.commands.append(.centerText(g.version, "v\(current+1)", 12, .muted, true))
        UIControls.button(
            "", in: g.next, variant: .ghost,
            state: current + 1 == versions.count || edit != nil
                ? .disabled : (focused == id + ".next" ? .focused : .normal), icon: .chevronRight, action: .choose,
            value: id + ".next", accessibilityLabel: "Next version", into: &list)
        UIControls.button(
            "", in: g.copy, variant: .ghost, state: focused == id + ".copy" ? .focused : .normal,
            icon: copyNote == UIStrings.Status.copied ? .check : .copy, action: .choose, value: id + ".copy",
            accessibilityLabel: copyNote ?? "Copy code", into: &list)
        list.commands.append(.clip(g.documentBody))
        if shownCode.isEmpty, edit == nil {
            list.commands.append(
                .icon(
                    Rect(
                        g.documentBody.x + g.documentBody.width / 2 - 12,
                        g.documentBody.y + g.documentBody.height / 2 - 42, 24, 24), .artifact, .muted))
            let text = canRespond ? "Nothing here yet. Ask for something and it will appear here." : "Nothing here yet."
            let lines = Self.wrapped(text, width: max(0, g.documentBody.width - 48))
            for (i, line) in lines.enumerated() {
                list.commands.append(
                    .centerText(
                        Rect(
                            g.documentBody.x + 24, g.documentBody.y + g.documentBody.height / 2 + Double(i) * 20,
                            g.documentBody.width - 48, 20), line, 13, .muted, false))
            }
        } else if view == .code {
            drawCode(id: id, in: g.documentBody, focused: focused, into: &list)
        } else {
            list.fill(g.documentBody, .background)
            if !previewReady {
                list.commands.append(
                    .centerText(
                        Rect(
                            g.documentBody.x + 12, g.documentBody.y + g.documentBody.height / 2 - 10,
                            max(0, g.documentBody.width - 24), 20),
                        previewError == nil ? "Preparing preview…" : "Couldn’t load preview", 13,
                        previewError == nil ? .muted : .danger, false))
            }
        }
        if !shownCode.isEmpty {
            let label =
                "\(shownLines.count) \(shownLines.count==1 ? "line":"lines") · v\(current+1) of \(versions.count)"
            let width = min(g.documentBody.width - 24, Self.textWidth(label, size: 11, mono: true) + 16)
            let pill = Rect(
                g.documentBody.x + 12, g.documentBody.y + max(0, g.documentBody.height - 34), max(0, width), 22)
            list.commands.append(.rounded(pill, 6, .panel))
            list.commands.append(.roundedStroke(pill.inset(0.5), 6, 1, .line))
            list.commands.append(.centerText(pill, label, 11, .muted, true))
        }
        list.commands.append(.unclip)
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(g.bounds.inset(0.5), 10, 1, .line))
        for i in list.hits.indices.reversed() where i >= start {
            list.hits[i].rect = list.hits[i].rect.clipped(to: viewport)
            if list.hits[i].rect.width <= 0 || list.hits[i].rect.height <= 0 { list.hits.remove(at: i) }
        }
    }
}

extension UIAICanvas {
    private func drawLog<L: ControlDrawing>(id: String, in g: Layout, focused: String?, into list: inout L) {
        list.commands.append(.clip(g.log))
        for row in logRows {
            guard let message = messages.first(where: { $0.id == row.id }) else { continue }
            func frame(_ r: Rect) -> Rect { Rect(g.log.x + r.x, g.log.y + r.y - logVertical, r.width, r.height) }
            let rect = frame(row.frame)
            guard rect.clipped(to: g.log).height > 0 else { continue }
            if message.role == .user {
                list.commands.append(.rounded(rect, 14, .text))
                for (i, line) in row.lines.enumerated() {
                    list.text(
                        line, rect.x + 12, rect.y + 8 + Double(i) * 19.5, max(0, rect.width - 24), size: 13,
                        ink: .onPrimary)
                }
            } else {
                list.commands.append(.ellipse(Rect(rect.x, rect.y + 5, 8, 8), .accent))
                list.text(
                    UIStrings.Accessibility.assistant, rect.x + 14, rect.y, rect.width - 14, size: 12, ink: .muted)
                if message.dots {
                    let t = reducedMotion ? 0 : lastTime
                    for i in 0..<3 {
                        let wave = (sin(t * 6 - Double(i) * 0.8) + 1) / 2
                        list.commands.append(
                            .ellipse(
                                Rect(rect.x + Double(i) * 7, rect.y + 27, 4, 4),
                                .muted.opacity(reducedMotion ? 0.6 : 0.35 + wave * 0.65)))
                    }
                }
                if let tool = message.tool {
                    let toolRect = frame(row.toolFrame)
                    list.commands.append(.rounded(toolRect, 6, .raised))
                    list.commands.append(
                        .icon(
                            Rect(toolRect.x + 10, toolRect.y + 10, 12, 12), tool.running ? .spinner : .check,
                            tool.running ? .accent : .success))
                    list.text(
                        (tool.running ? "Editing " : "Edited ") + file, toolRect.x + 28, toolRect.y + 7,
                        max(0, toolRect.width - 38), size: 12, ink: .muted)
                    if !tool.running {
                        list.commands.append(
                            .styledText(
                                Rect(toolRect.x + 10, toolRect.y + 36, max(0, toolRect.width - 106), 20),
                                [.init("+\(tool.additions)", .success), .init(" −\(tool.deletions)", .danger)], 12, true
                            ))
                        UIControls.button(
                            "View v\(tool.version)", in: frame(row.versionFrame), variant: .ghost,
                            state: focused == id + ".version.\(tool.version-1)" ? .focused : .normal, action: .choose,
                            value: id + ".version.\(tool.version-1)", into: &list)
                    }
                }
                let textY = rect.y + 20 + (message.tool == nil ? 0 : row.toolFrame.height + 8)
                for (i, line) in row.lines.enumerated() {
                    list.text(
                        line, rect.x, textY + Double(i) * 19.5, rect.width, size: 13,
                        ink: message.failure == nil ? .text : .danger)
                }
                if message.failure != nil {
                    UIControls.button(
                        UIStrings.Action.retry, in: frame(row.retryFrame), variant: .ghost,
                        state: busy ? .disabled : (focused == id + ".retry.\(message.id)" ? .focused : .normal),
                        action: .choose, value: id + ".retry.\(message.id)", into: &list)
                }
            }
        }
        list.commands.append(.unclip)
    }
    private func drawCode<L: ControlDrawing>(id: String, in body: Rect, focused: String?, into list: inout L) {
        var y = body.y + 12 - codeVertical
        if let e = edit {
            let collapse = e.phase == .collapse ? min(1, e.elapsed / 0.18) : 0
            // Once an exiting removal is below one point, it has no useful
            // raster ink; retain its geometry but skip commands for its glyphs.
            let indices = lineHeight * (1 - collapse) < 1 ? diffKeptIndices : diffAllIndices
            func top(_ position: Int) -> Double {
                let index = indices[position]
                return 12 + Double(index) * lineHeight - Double(diffRemovedPrefix[index]) * lineHeight * collapse
            }
            func lowerBound(_ target: Double) -> Int {
                var a = 0
                var b = indices.count
                while a < b {
                    let mid = (a + b) / 2
                    if top(mid) < target { a = mid + 1 } else { b = mid }
                }
                return a
            }
            let first = max(0, lowerBound(codeVertical - lineHeight) - 1)
            let end = min(indices.count, lowerBound(codeVertical + body.height) + 1)
            if first < end {
                for position in first..<end {
                    let i = indices[position]
                    let row = e.rows[i]
                    y = body.y + top(position) - codeVertical
                    let height = row.kind == .removed ? lineHeight * (1 - collapse) : lineHeight
                    let rect = Rect(body.x, y, body.width, height)
                    guard height > 0, rect.clipped(to: body).height > 0 else { continue }
                    let added = row.kind == .added
                    let removed = row.kind == .removed
                    let typing = added && i == e.typing
                    let inkAlpha = removed ? 0.7 * (1 - collapse) : 1
                    if removed {
                        list.fill(rect, .danger.opacity(0.14 * (1 - collapse)))
                    } else if added, i <= e.typing {
                        list.fill(rect, .success.opacity(0.16))
                    }
                    if let n = row.afterLine, !removed {
                        list.commands.append(
                            .rightText(Rect(body.x + 12 - codeHorizontal, y, 24, height), String(n), 12, .muted, true))
                    }
                    let text =
                        added
                        ? (i < e.typing
                            ? row.text
                            : (typing
                                ? String(decoding: Array(row.text.utf16.prefix(Int(e.characters))), as: UTF16.self)
                                : "")) : row.text
                    let runs =
                        typing
                        ? [StyledTextRun(text, .text)]
                        : (text.isEmpty
                            ? []
                            : diffRuns[i].map { StyledTextRun($0.text, $0.ink.opacity(inkAlpha), style: $0.style) })
                    list.commands.append(.clip(rect))
                    list.commands.append(
                        .styledText(
                            Rect(body.x + 52 - codeHorizontal, y, max(body.width, diffWidths[i]), height), runs, 12,
                            true))
                    if removed {
                        list.commands.append(
                            .line(
                                body.x + 52 - codeHorizontal, y + lineHeight / 2,
                                body.x + 52 - codeHorizontal + diffWidths[i], y + lineHeight / 2, 1,
                                .danger.opacity(inkAlpha)))
                    }
                    list.commands.append(.unclip)
                }
            }
        } else {
            let first = max(0, Int(floor((codeVertical - 12) / lineHeight)))
            let end = min(shownLines.count, Int(ceil((codeVertical + body.height - 12) / lineHeight)))
            if first < end {
                for i in first..<end {
                    y = body.y + 12 + Double(i) * lineHeight - codeVertical
                    let r = Rect(body.x, y, body.width, lineHeight)
                    let value = id + ".line.\(i)"
                    let selected = selectedLine == i + 1
                    if selected {
                        list.fill(r, .accent.opacity(0.14))
                    } else if focused == value {
                        list.fill(r, .raised.opacity(0.7))
                        list.fill(Rect(r.x, r.y, 2, r.height), .accent)
                    }
                    let textY = y + max(0, (lineHeight - 19.8) / 2)
                    list.commands.append(
                        .rightText(Rect(body.x + 12 - codeHorizontal, textY, 24, 19.8), String(i + 1), 12, .muted, true)
                    )
                    list.commands.append(
                        .styledText(
                            Rect(
                                body.x + 52 - codeHorizontal, textY, max(body.width, documentWidths[current][i]), 19.8),
                            documentRuns[current][i], 12, true))
                    let hit = ControlRegion<L.Action>(
                        r, .choose, value,
                        accessibility: .init(
                            label: "Line \(i+1): " + shownLines[i], role: .button,
                            pressed: canRespond || canExplain ? selected : nil), keyboardID: value)
                    list.hits.append(hit)
                }
            }
            if let selectedLine, canRespond || canExplain {
                let lineY = body.y + 12 + Double(selectedLine - 1) * lineHeight - codeVertical
                let label = "Ask about line \(selectedLine)"
                let w = min(max(0, body.width - 32), Self.textWidth(label, size: coarse ? 13 : 12) + 28)
                let h = coarse ? 40.0 : 28.0
                let frame = Rect(body.x + max(0, body.width - w - 16), lineY + (lineHeight - h) / 2, w, h)
                if frame.clipped(to: body).height > 0 {
                    UIControls.button(
                        label, in: frame, variant: .secondary,
                        state: busy && !canRespond ? .disabled : (focused == id + ".askLine" ? .focused : .normal),
                        action: .choose, value: id + ".askLine", into: &list)
                }
            }
        }
    }
}
