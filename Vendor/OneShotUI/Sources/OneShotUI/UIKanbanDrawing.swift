import Foundation

private enum Metrics {
    static let iconSide = 11.0
}

extension UIKanban {
    public func draw<L: ControlDrawing>(
        id: String = "kanban", focused: String? = nil, hovered: String? = nil, nativeEditor: Bool = false,
        into list: inout L
    ) {
        guard visible, let layout else { return }
        let first = list.hits.count
        if coarse {
            list.text(
                "Press and hold a card to move it", layout.summary.x, layout.summary.y, layout.summary.width * 0.6,
                size: 12, ink: .muted)
        }
        list.commands.append(.rightText(layout.summary, summary, 12, .muted, false))
        let summaryHit = ControlRegion<L.Action>(
            layout.summary, .choose, id + ".summary",
            accessibility: .init(label: summary, role: .staticText, only: true))
        list.hits.append(summaryHit)
        let boardClip = layout.board.clipped(to: viewport)
        list.commands.append(.clip(boardClip))
        for column in layout.columns {
            guard let value = columns.first(where: { $0.id == column.id }) else { continue }
            let rect = columnMotion[column.id]?.rect ?? column.rect
            drawColumn(
                value, layout: column, in: rect, id: id, focused: focused, hovered: hovered,
                placeholder: dragging == .column(column.id), ghost: false, nativeEditor: nativeEditor, into: &list)
        }
        list.commands.append(.unclip)
        if layout.leftEdge {
            list.commands.append(
                .linearGradient(
                    Rect(layout.board.x, layout.board.y, 18, layout.board.height), .init(0, 0), .init(1, 0),
                    [.init(0, .background.opacity(0.7)), .init(1, .background.opacity(0))]))
        }
        if layout.rightEdge {
            list.commands.append(
                .linearGradient(
                    Rect(layout.board.x + layout.board.width - 24, layout.board.y, 24, layout.board.height),
                    .init(0, 0), .init(1, 0), [.init(0, .background.opacity(0)), .init(1, .background.opacity(0.8))]))
            if !scrollTouched {
                list.commands.append(
                    .rounded(Rect(layout.board.x + layout.board.width - 113, layout.board.y + 8, 105, 25), 12, .panel))
                list.text(
                    "More columns →", layout.board.x + layout.board.width - 105, layout.board.y + 12, 98, size: 11,
                    ink: .muted)
            }
        }
        UIFeedbackText.clipHits(from: first, to: bounds.clipped(to: viewport), into: &list)
    }
    func drawColumn<L: ControlDrawing>(
        _ column: Column, layout: ColumnLayout, in rect: Rect, id: String, focused: String?, hovered: String?,
        placeholder: Bool, ghost: Bool, nativeEditor: Bool = false, into list: inout L
    ) {
        let dx = rect.x - layout.rect.x
        let dy = rect.y - layout.rect.y
        func shifted(_ r: Rect) -> Rect { Rect(r.x + dx, r.y + dy, r.width, r.height) }
        if placeholder {
            dashed(rect, radius: 10, ink: .line, into: &list)
            return
        }
        list.commands.append(.rounded(rect, 10, .raised.opacity(0.6)))
        if column.overLimit {
            list.commands.append(.roundedStroke(rect.inset(0.75), 10, 1.5, .danger.opacity(0.5)))
        } else if overColumn == column.id, case .card? = dragging {
            list.commands.append(.roundedStroke(rect.inset(0.75), 10, 1.5, .line))
        }
        let header = shifted(layout.header)
        drawGrip(at: .init(header.x + 4, header.y + (header.height - 12) / 2), ink: .muted.opacity(0.4), into: &list)
        list.commands.append(
            .ellipse(Rect(header.x + 22, header.y + (header.height - 8) / 2, 8, 8), column.color ?? .muted))
        list.text(
            column.title, header.x + 38, header.y + (header.height - 20) / 2, max(0, header.width - 120), size: 13)
        let countWidth = max(23, Double(String(column.cards.count).count) * 7 + 12)
        let countX =
            header.x + min(max(46, UIFeedbackText.width(column.title, size: 13) + 42), max(46, header.width - 85))
        let count = Rect(countX, header.y + (header.height - 18) / 2, countWidth, 18)
        let scale = countMotion[column.id]?.value ?? 1
        let countRect = Rect(
            count.x + count.width * (1 - scale) / 2, count.y + count.height * (1 - scale) / 2, count.width * scale,
            count.height * scale)
        list.commands.append(.rounded(countRect, 9, column.overLimit ? .danger.opacity(0.12) : .panel))
        list.commands.append(
            .centerText(countRect, String(column.cards.count), 11 * scale, column.overLimit ? .danger : .muted, false))
        if let limit = column.limit, limit != 0 {
            list.commands.append(
                .rightText(
                    Rect(header.x + header.width - 70, header.y + (header.height - 18) / 2, 70, 18), "Limit \(limit)",
                    11, .muted, false))
        }
        if !ghost {
            let group = ControlRegion<L.Action>(
                rect, .choose, id + ".group." + column.id,
                accessibility: .init(
                    label: column.title + ", \(column.cards.count) " + (column.cards.count == 1 ? "card" : "cards"),
                    role: .group, only: true))
            list.hits.append(group)
            let handle = ControlRegion<L.Action>(
                header, .choose, self.id(for: .column(column.id), prefix: id),
                accessibility: .init(label: "Drag to reorder " + column.title, role: .group, hidden: true))
            list.hits.append(handle)
        }
        let byID = Dictionary(column.cards.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for (position, cardLayout) in layout.cards.enumerated() {
            guard let card = byID[cardLayout.id] else { continue }
            let box = ghost ? shifted(cardLayout.rect) : cardMotion[card.id]?.rect ?? shifted(cardLayout.rect)
            if !ghost, dragging == .card(card.id) {
                dashed(box, radius: 6, ink: .line, into: &list)
                continue
            }
            let born = birth[card.id].map { max(0, min(1, (lastTime - $0) / 0.4)) } ?? 1
            let p = Self.cardSpring.value(born)
            var content = DrawingList<L.Action>(width: box.width, height: box.height)
            drawCard(
                card, column: column, in: box, id: id, focused: focused, hovered: hovered, interactive: !ghost,
                position: position, into: &content)
            UIFeedbackDrawing.append(
                content, scale: ghost || reducedMotion ? 1 : 0.96 + 0.04 * p,
                anchor: .init(box.x + box.width / 2, box.y + box.height / 2), opacity: ghost ? 1 : min(1, p),
                interactive: !ghost, clip: layout.rect.clipped(to: viewport), into: &list)
        }
        if layout.editor == nil {
            let add = shifted(layout.add)
            let value = self.id(for: .add(column.id), prefix: id)
            UIControls.button(
                "+ Add card", in: add, variant: .ghost,
                state: focused == value ? .focused : hovered == value ? .hovered : .normal, action: .choose,
                value: value, accessibilityLabel: "Add card in " + column.title, into: &list)
        }
        if let edit = editor, edit.columnID == column.id, let editor = layout.editor {
            let box = shifted(editor)
            list.commands.append(.rounded(box, 6, .panel))
            list.commands.append(.roundedStroke(box, 6, 1, .muted))
            let text = edit.text.isEmpty ? "Card title, Enter to add" : edit.text
            if ghost || !nativeEditor {
                list.commands.append(.clip(box))
                let lines = UIFeedbackText.lines(text, width: max(1, box.width - 20), size: coarse ? 16 : 13)
                UIFeedbackText.draw(
                    lines, in: box.inset(10), size: coarse ? 16 : 13, pitch: coarse ? 22 : 18,
                    ink: edit.text.isEmpty ? .muted : .text, into: &list)
                list.commands.append(.unclip)
            }
            if !ghost {
                let input = ControlRegion<L.Action>(
                    box, .choose, id + ".editor", accessibility: .init(label: edit.label, role: .group, only: true))
                list.hits.append(input)
            }
        }
        // Native textarea owns every live pixel, input and AX element inside editor.
    }
    func drawCard<L: ControlDrawing>(
        _ card: Card, column: Column, in rect: Rect, id: String, focused: String?, hovered: String?, interactive: Bool,
        position: Int? = nil, into list: inout L
    ) {
        guard let metrics = cardMetrics[card.id] else { return }
        let first = list.hits.count
        let handleID = self.id(for: .card(card.id), prefix: id)
        let infoID = id + ".info." + card.id
        if interactive {
            let info = ControlRegion<L.Action>(
                rect, .choose, infoID,
                accessibility: .init(
                    label: metrics.accessibilityLabel, parentID: id + ".group." + column.id, role: .row, only: true))
            list.hits.append(info)
        }
        list.commands.append(.rounded(Rect(rect.x, rect.y + 1, rect.width, rect.height + 1), 6, Ink(0, 0, 0, 0.04)))
        list.commands.append(.rounded(rect, 6, .panel))
        if card.blocked?.isEmpty == false {
            list.commands.append(.clipRounded(rect, 6))
            for offset in stride(from: -rect.height, to: rect.width, by: 28) {
                list.commands.append(
                    .line(
                        rect.x + offset, rect.y + rect.height, rect.x + offset + rect.height, rect.y, 10,
                        .raised.opacity(0.7)))
            }
            list.commands.append(.unclip)
        }
        list.commands.append(.roundedStroke(rect.inset(0.5), 6, 1, hovered == handleID ? .muted : .line))
        if focused == handleID { list.commands.append(.roundedStroke(rect.inset(-1), 7, 2, .accent)) }
        if interactive {
            let surface = ControlRegion<L.Action>(
                rect, .choose, self.id(for: .cardSurface(card.id), prefix: id),
                accessibility: .init(label: card.title, parentID: id + ".group." + column.id, role: .row, hidden: true))
            list.hits.append(surface)
        }
        let x = rect.x + 12
        let w = max(0, rect.width - 24)
        var y = rect.y + 10
        if let cover = card.cover {
            let r = Rect(x - 4, y - 4, w + 8, 64)
            list.commands.append(.clipRounded(r, 3))
            let ends = UILinearGradient.endpoints(in: r, cssAngle: 135)
            list.commands.append(
                .linearGradient(
                    r, ends.0, ends.1, [.init(0, cover.from.opacity(0.9)), .init(1, cover.to.opacity(0.9))]))
            list.commands.append(.unclip)
            y += 68
        }
        var badgeX = x
        if let tag = card.tag {
            let width = min(max(0, w - 28), Double(tag.label.count) * 6.2 + 14)
            list.commands.append(.rounded(Rect(badgeX, y, width, 20), 10, tag.tone.ink.opacity(0.12)))
            list.commands.append(.centerText(Rect(badgeX, y, width, 20), tag.label, 11, tag.tone.ink, false))
            badgeX += width + 6
        }
        if card.blocked?.isEmpty == false {
            let r = Rect(badgeX, y, min(70, max(0, x + w - 28 - badgeX)), 20)
            list.commands.append(.rounded(r, 10, .danger.opacity(0.12)))
            list.commands.append(.centerText(r, "▣ Blocked", 11, .danger, false))
        }
        let handle = Rect(rect.x + rect.width - 36, y - 1, 28, max(coarse ? 36 : 24, 24))
        drawGrip(at: .init(handle.x + 8, handle.y + 6), ink: .muted.opacity(focused == handleID ? 1 : 0.4), into: &list)
        if interactive {
            let hit = ControlRegion<L.Action>(
                Rect(handle.x - 6, handle.y - 8, 40, 40), .choose, handleID,
                accessibility: .init(
                    label:
                        "Move \(card.title), \(column.title), \((position ?? column.cards.firstIndex{$0.id==card.id} ?? 0)+1) of \(column.cards.count)",
                    parentID: infoID,
                    help:
                        "Drag handle. Arrow keys move between cards. Alt and arrow keys move this card; Alt, Shift and left or right move its column.",
                    role: .button), keyboardID: handleID)
            list.hits.append(hit)
        }
        y += 30
        UIFeedbackText.draw(
            metrics.title, in: Rect(x, y, w, Double(max(1, metrics.title.count)) * 18), size: 13, pitch: 18, bold: true,
            into: &list)
        y += Double(max(1, metrics.title.count)) * 18 + 8
        if !metrics.waiting.isEmpty {
            UIFeedbackText.draw(
                metrics.waiting, in: Rect(x, y, w, Double(metrics.waiting.count) * 17), size: 12, pitch: 17,
                ink: .muted, into: &list)
            y += Double(metrics.waiting.count) * 17 + 4
        }
        if let metric = card.metric {
            let panel = Rect(x, y, w, 56)
            list.commands.append(.roundedStroke(panel, 6, 1, .line))
            list.text(metric.label, x + 8, y + 5, w - 16, size: 11, ink: .muted)
            list.text(metric.value, x + 8, y + 22, w * 0.4, size: 14)
            let delta = UIDeltaBadge(
                metric.delta, lowerIsBetter: metric.lowerIsBetter,
                digits: metric.delta.rounded(.towardZero) == metric.delta ? 0 : 1)
            delta.draw(
                id: id + ".metric." + card.id,
                in: Rect(x + 8 + min(w * 0.4, Double(metric.value.count) * 7.5 + 5), y + 23, min(70, w * 0.35), 18),
                locale: Locale(identifier: "en_US"), into: &list)
            if metric.trend.count > 1 {
                UISparkChart.draw(
                    UISparkChart.snapshot(metric.trend), in: Rect(x + w * 0.65, y + 15, w * 0.31, 26),
                    color: delta.isGood ? .success : .danger, accessible: false, into: &list)
            }
            y += 64
        }
        if let pr = card.pr {
            let start = y
            let height =
                Double(
                    max(
                        1,
                        Int(
                            ceil(
                                (Double(pr.number.count) * 7 + 28
                                    + pr.checks.reduce(0) { $0 + Double($1.name.count) * 6 + 25 }) / max(1, w))))) * 22
            list.commands.append(.roundedStroke(Rect(x, y, w, height), 6, 1, .line))
            list.commands.append(.icon(Rect(x + 7, y + 5, Metrics.iconSide, Metrics.iconSide), .branch, .muted))
            list.text(pr.number, x + 23, y + 4, w - 28, size: 11, mono: true)
            var cx = x + 23 + Double(pr.number.count) * 7 + 8
            var cy = y + 4
            for check in pr.checks {
                let cw = Double(check.name.count) * 6 + 23
                if cx + cw > x + w - 4 {
                    cx = x + 7
                    cy += 22
                }
                let ink: Ink = check.status == .ok ? .success : check.status == .bad ? .danger : .warning
                if check.status == .running {
                    let angle = reducedMotion ? 0 : lastTime * Double.pi * 2
                    list.commands.append(
                        .arc(
                            Rect(cx, cy + 1, Metrics.iconSide, Metrics.iconSide), angle, angle + Double.pi * 1.5, 1.5,
                            ink))
                } else {
                    list.commands.append(
                        .icon(
                            Rect(cx, cy + 1, Metrics.iconSide, Metrics.iconSide), check.status == .ok ? .check : .close,
                            ink))
                }
                list.text(check.name, cx + 15, cy, cw - 15, size: 11, ink: .muted)
                cx += cw
                if interactive {
                    let status = ControlRegion<L.Action>(
                        Rect(cx - cw, cy, cw, 18), .choose, id + ".pr." + card.id + "." + check.name,
                        accessibility: .init(
                            label: check.name + ": " + check.status.label, role: .staticText, only: true))
                    list.hits.append(status)
                }
            }
            y = start + height + 8
        }
        if let checklist = card.checklist {
            let done = checklist.filter(\.done).count
            let total = checklist.count
            let ch = coarse ? 32.0 : 24.0
            let header = Rect(x, y, w, ch)
            let value = self.id(for: .checklist(card.id), prefix: id)
            let track = Rect(x, y + (ch - 5) / 2, max(0, w - 38), 5)
            list.commands.append(.rounded(track, 2.5, .raised))
            list.commands.append(
                .rounded(
                    Rect(
                        track.x, track.y,
                        track.width
                            * max(0, progressMotion[card.id]?.value ?? (total > 0 ? Double(done) / Double(total) : 0)),
                        5), 2.5, total > 0 && done == total ? .success : .accent))
            list.commands.append(
                .rightText(Rect(x + w - 34, y + (ch - 18) / 2, 34, 18), "\(done)/\(total)", 11, .muted, true))
            if focused == value { list.commands.append(.roundedStroke(header.inset(-2), 4, 1.5, .accent)) }
            if interactive {
                let hit = ControlRegion<L.Action>(
                    header, .choose, value,
                    accessibility: .init(
                        label: "Checklist \(done)/\(total) done", parentID: infoID, role: .button,
                        expanded: openChecklists.contains(card.id)))
                list.hits.append(hit)
            }
            y += ch + 2
            let progress = checklistExpansion(for: card.id)
            if progress > 0 {
                let geometry = checklistLayout(checklist, width: w, coarse: coarse)
                let clip = Rect(x, y, w, geometry.height * progress)
                list.commands.append(.clip(clip))
                var checkY = y
                for (index, item) in checklist.enumerated() {
                    let (lines, h) = geometry.rows[index]
                    let r = Rect(x, checkY, w, h)
                    let box = Rect(x, checkY + (h - 15) / 2, 15, 15)
                    list.commands.append(.roundedStroke(box, 3, 1, item.done ? .text : .line))
                    if item.done {
                        list.commands.append(.rounded(box, 3, .text))
                        list.commands.append(.icon(box.inset(2), .check, .panel))
                    }
                    UIFeedbackText.draw(
                        lines, in: Rect(x + 23, checkY + 4, w - 23, h - 8), size: coarse ? 13 : 12, pitch: 17,
                        ink: item.done ? .muted : .text, into: &list)
                    if item.done {
                        for (n, line) in lines.enumerated() {
                            list.commands.append(
                                .line(
                                    x + 23, checkY + 12 + Double(n) * 17, min(x + w, x + 23 + Double(line.count) * 6),
                                    checkY + 12 + Double(n) * 17, 0.6, .muted))
                        }
                    }
                    if interactive && openChecklists.contains(card.id) {
                        let hit = ControlRegion<L.Action>(
                            r.clipped(to: clip), .choose, self.id(for: .item(card.id, index), prefix: id),
                            accessibility: .init(label: item.text, parentID: value, role: .checkbox, checked: item.done)
                        )
                        list.hits.append(hit)
                    }
                    checkY += h
                }
                list.commands.append(.unclip)
                y += clip.height
            }
        }
        var footerX = x
        let footerY = y
        let avatarSize = coarse ? 26.0 : 22.0
        if let priority = card.priority {
            list.commands.append(.rounded(Rect(footerX, footerY + 7, 7, 7), 2, priority.ink))
            footerX += 15
        }
        func metadata(_ text: String, _ icon: IconName) {
            let width = Double(text.count) * 6 + 19
            list.commands.append(.icon(Rect(footerX, footerY + 5, Metrics.iconSide, Metrics.iconSide), icon, .muted))
            list.text(text, footerX + 15, footerY + 2, width - 15, size: 11, ink: .muted)
            footerX += width
        }
        if let due = card.due, !due.isEmpty { metadata(due, .calendar) }
        if let comments = card.comments, comments != 0 { metadata(String(comments), .message) }
        if let attachments = card.attachments, attachments != 0 { metadata(String(attachments), .artifact) }
        if !card.people.isEmpty {
            let count = min(3, card.people.count) + (card.people.count > 3 ? 1 : 0)
            let width = avatarSize + Double(max(0, count - 1)) * (avatarSize - 8)
            let rowY = metrics.footerRows > 1 ? footerY + avatarSize + 4 : footerY
            let start = list.hits.count
            UIAvatarStack.draw(
                card.people.map { .init($0) }, limit: 3, size: avatarSize, id: id + ".people." + card.id,
                in: Rect(x + w - width, rowY, width, avatarSize), into: &list)
            for i in start..<list.hits.count {
                list.hits[i].accessibility.role = .staticText
                list.hits[i].accessibility.only = true
            }
        }
        if !interactive { list.hits.removeSubrange(first..<list.hits.count) }
    }
    mutating func capturePreview(control: Control, size: Rect) {
        var preview = DrawingList<ControlAction>(width: size.width, height: size.height)
        let local = Rect(0, 0, size.width, size.height)
        if case .card(let id) = control, let column = columns.first(where: { $0.cards.contains { $0.id == id } }),
            let card = column.cards.first(where: { $0.id == id })
        {
            drawCard(
                card, column: column, in: local, id: "kanban-preview", focused: nil, hovered: nil, interactive: false,
                into: &preview)
        } else if case .column(let id) = control, let column = columns.first(where: { $0.id == id }),
            let geometry = layout?.columns.first(where: { $0.id == id })
        {
            drawColumn(
                column, layout: geometry, in: local, id: "kanban-preview", focused: nil, hovered: nil,
                placeholder: false, ghost: true, into: &preview)
        }
        previewGeneration &+= 1
        previewCommands = preview.commands
        previewSize = local
        // Capture immutable LOCAL pixels once. A fresh model may reuse both the
        // layer ID and generation1, so the counter alone is not content identity.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.nonConformingFloatEncodingStrategy = .convertToString(
            positiveInfinity: "+Infinity", negativeInfinity: "-Infinity", nan: "NaN")
        guard let encoded = try? encoder.encode(previewCommands) else {
            previewCommands = []
            return
        }
        var fingerprint = UIContentFingerprint("OneShotUI.Kanban.preview.v1")
        fingerprint.append(encoded)
        previewContentRevision = UIContentFingerprint.mixed(fingerprint.value, previewGeneration)
    }
    public func drawOverlays<L: ControlDrawing>(id: String = "kanban", viewport: Rect, into list: inout L) {
        guard visible, let preview = dragPreview else { return }
        let layer = UIDrawingLayer(
            id: id + ".drag-ghost", revision: preview.contentRevision, width: preview.sourceBounds.width,
            height: preview.sourceBounds.height, in: preview.destinationRect, rotation: preview.angle,
            opacity: preview.opacity, commands: preview.commands)
        list.commands.append(.clip(viewport))
        list.commands.append(.layer(layer))
        list.commands.append(.unclip)
    }
    func drawGrip<L: ControlDrawing>(at p: UIChartVertex, ink: Ink, into list: inout L) {
        for row in 0..<3 {
            for col in 0..<2 {
                list.commands.append(.ellipse(Rect(p.x + Double(col) * 5, p.y + Double(row) * 4, 2, 2), ink))
            }
        }
    }
    func dashed<L: ControlDrawing>(_ rect: Rect, radius: Double, ink: Ink, into list: inout L) {
        let gap = 6.0
        for x in stride(from: rect.x + radius, to: rect.x + rect.width - radius, by: gap) {
            list.commands.append(.line(x, rect.y, min(x + 3, rect.x + rect.width - radius), rect.y, 1, ink))
            list.commands.append(
                .line(x, rect.y + rect.height, min(x + 3, rect.x + rect.width - radius), rect.y + rect.height, 1, ink))
        }
        for y in stride(from: rect.y + radius, to: rect.y + rect.height - radius, by: gap) {
            list.commands.append(.line(rect.x, y, rect.x, min(y + 3, rect.y + rect.height - radius), 1, ink))
            list.commands.append(
                .line(rect.x + rect.width, y, rect.x + rect.width, min(y + 3, rect.y + rect.height - radius), 1, ink))
        }
    }
}
