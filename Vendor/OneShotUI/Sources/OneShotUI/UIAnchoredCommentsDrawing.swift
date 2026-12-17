import Foundation

extension UIAnchoredComments {
    /// Pure command emission. All wrapping, text extents, anchor ranges and
    /// button sizes come from prepare; draw performs no CoreText measurement.
    public func draw<L: ControlDrawing>(
        id: String = "collab.comments", in bounds: Rect, focused: String? = nil, hovered: String? = nil,
        nativeInputs: Set<String> = [], into list: inout L
    ) {
        guard let layout = layout(in: bounds) else { return }
        let activeFocus = focused ?? self.focused.map { self.id(for: $0, prefix: id) }
        list.commands.append(.rounded(layout.document, 8, .panel))
        list.commands.append(.roundedStroke(layout.document, 8, 1, .line))
        let documentGroup = ControlRegion<L.Action>(
            layout.document, .choose, id + ".document",
            accessibility: .init(label: "Document", role: .group, only: true))
        list.hits.append(documentGroup)
        for line in layout.lines {
            for fragment in line.fragments {
                guard let thread = fragment.thread else { continue }
                let resolved = threads.first(where: { $0.id == thread })?.resolved == true
                let r = Rect(line.frame.x + fragment.x - 1, line.frame.y + 1, fragment.width + 2, 23.2)
                if resolved {
                    var x = r.x
                    while x < r.x + r.width {
                        list.commands.append(
                            .line(x, r.y + r.height, min(x + 2, r.x + r.width), r.y + r.height, 1, .muted))
                        x += 4
                    }
                } else {
                    list.commands.append(
                        .rounded(
                            r, 3, .warning.opacity(0.22 + 0.23 * (hotMotion[thread]?.value ?? (hot == thread ? 1 : 0))))
                    )
                }
            }
            let runs = line.fragments.map { fragment in
                StyledTextRun(
                    fragment.text,
                    fragment.thread.map { thread in
                        threads.first(where: { $0.id == thread })?.resolved == true ? .muted : .text
                    } ?? .muted)
            }
            list.commands.append(.styledText(line.frame, runs, 14, false))
        }
        for anchor in layout.anchors {
            let value = self.id(for: anchor.control, prefix: id)
            let resolved = threads.first(where: { $0.id == anchor.thread })?.resolved == true
            for (index, fragment) in anchor.fragments.enumerated() {
                let hitRect = Rect(
                    fragment.x - 1, fragment.y - (measuredCoarse ? 7 : 0), fragment.width + 2,
                    fragment.height + (measuredCoarse ? 14 : 0)
                ).clipped(to: layout.document)
                let hit = ControlRegion<L.Action>(
                    hitRect, .choose, value,
                    accessibility: .init(
                        label: anchor.text + ": open comment thread" + (resolved ? " (resolved)" : ""),
                        parentID: id + ".document", role: .button, controlsID: id + ".thread." + anchor.thread,
                        hidden: index > 0), keyboardID: value)
                list.hits.append(hit)
                if activeFocus == value {
                    list.commands.append(
                        .roundedStroke(
                            Rect(fragment.x - 2, fragment.y, fragment.width + 4, fragment.height), 3, 2, .warning))
                }
            }
        }
        for card in layout.threads {
            guard let thread = threads.first(where: { $0.id == card.id }) else { continue }
            let groupID = id + ".thread." + thread.id
            let alpha = cardAlpha[thread.id]?.value ?? 1
            let on = (hotMotion[thread.id]?.value ?? (hot == thread.id ? 1 : 0)) * (thread.resolved ? 0 : 1)
            var part = DrawingList<L.Action>(width: card.frame.width, height: card.frame.height)
            if on > 0 { part.commands.append(.roundedStroke(card.frame.inset(-2), 10, 3, .warning.opacity(0.15 * on))) }
            part.commands.append(.rounded(card.frame, 8, .panel))
            part.commands.append(.roundedStroke(card.frame, 8, 1, on > 0 ? .warning.opacity(on) : .line))
            part.commands.append(.clipRounded(card.frame, 8))
            let pointer = ControlRegion<L.Action>(
                card.frame, .choose, groupID, accessibility: .init(parentID: groupID, hidden: true))
            part.hits.append(pointer)
            let group = ControlRegion<L.Action>(
                card.frame, .choose, groupID,
                accessibility: .init(
                    label: "Comment thread" + (thread.resolved ? ", resolved" : ""), role: .group, only: true))
            part.hits.append(group)
            for message in card.messages {
                guard let record = entries[thread.id]?.first(where: { $0.message.id == message.id }) else { continue }
                let pose = messagePose(record)
                var row = DrawingList<L.Action>(width: message.frame.width, height: message.frame.height)
                UIAvatar.draw(
                    .init(message.author), id: groupID + ".message." + message.id + ".author", in: message.avatar,
                    into: &row)
                let headerText = message.author + (message.time.isEmpty ? "" : "  " + message.time)
                if message.header.height > 18 {
                    row.commands.append(
                        .styledText(
                            Rect(message.header.x, message.header.y, message.header.width, 18),
                            [.init(message.author, .text, style: TextStyle(bold: true))], 12, false))
                    row.text(
                        message.time, message.header.x, message.header.y + 18, message.header.width, size: 11,
                        ink: .muted)
                } else {
                    row.commands.append(
                        .styledText(
                            Rect(
                                message.header.x, message.header.y, min(message.authorWidth, message.header.width), 18),
                            [.init(message.author, .text, style: TextStyle(bold: true))], 12, false))
                    if !message.time.isEmpty {
                        row.text(
                            message.time, message.header.x + message.authorWidth + 6, message.header.y + 1,
                            max(0, message.header.width - message.authorWidth - 6), size: 11, ink: .muted)
                    }
                }
                for (i, line) in message.lines.enumerated() {
                    row.text(line, message.body.x, message.body.y + Double(i) * 19.5, message.body.width, size: 13)
                }
                let text = ControlRegion<L.Action>(
                    message.frame, .choose, groupID + ".message." + message.id,
                    accessibility: .init(
                        label: headerText + ". " + record.message.text, parentID: groupID, role: .staticText, only: true
                    ))
                row.hits.append(text)
                for i in row.hits.indices where row.hits[i].accessibility.parentID == nil {
                    row.hits[i].accessibility.parentID = groupID
                }
                UIFeedbackDrawing.append(
                    row, dx: pose.x, dy: pose.y, scale: pose.scale,
                    anchor: .init(
                        message.frame.x + message.frame.width / 2, message.frame.y + message.frame.height / 2),
                    opacity: pose.opacity, interactive: record.phase != .exit, clip: card.frame, into: &part)
            }
            if thread.resolved, let reopen = card.controls[.reopen(thread.id)] {
                let y = reopen.y + (reopen.height - 18) / 2
                part.commands.append(.icon(Rect(card.frame.x + 48, y + 3, 12, 12), .check, .success))
                part.text("Resolved", card.frame.x + 68, y, max(0, reopen.x - card.frame.x - 72), size: 12, ink: .muted)
                pill(
                    "Reopen", control: .reopen(thread.id), frame: reopen, selected: false, focused: activeFocus,
                    hovered: hovered, id: id, into: &part)
            } else {
                for emoji in reactions {
                    let control = Control.reaction(thread: thread.id, emoji: emoji)
                    guard let rect = card.controls[control] else { continue }
                    let count = thread.reactions[emoji] ?? 0
                    let title = emoji + (count > 0 ? " \(Self.number(count))" : "")
                    var reaction = DrawingList<L.Action>(width: rect.width, height: rect.height)
                    pill(
                        title, control: control, frame: rect, selected: thread.mine.contains(emoji),
                        focused: activeFocus, hovered: hovered, id: id, into: &reaction)
                    if let last = reaction.hits.indices.last {
                        reaction.hits[last].accessibility.label = "React " + emoji + (count > 0 ? ", \(count)" : "")
                        reaction.hits[last].accessibility.pressed = thread.mine.contains(emoji)
                    }
                    UIFeedbackDrawing.append(
                        reaction, scale: reactionScale(thread: thread.id, emoji: emoji),
                        anchor: .init(rect.x + rect.width / 2, rect.y + rect.height / 2), clip: card.frame, into: &part)
                }
                if let resolve = card.controls[.resolve(thread.id)] {
                    pill(
                        "Resolve", control: .resolve(thread.id), frame: resolve, selected: false, focused: activeFocus,
                        hovered: hovered, id: id, icon: .check, into: &part)
                }
                if let field = card.input, let editor = card.editor, let button = card.controls[.reply(thread.id)] {
                    let value = self.id(for: .input(thread.id), prefix: id)
                    let draft = drafts[thread.id] ?? ""
                    let form = Rect(
                        card.frame.x, field.y - 8, card.frame.width, card.frame.y + card.frame.height - field.y + 8)
                    part.commands.append(.fill(form, .raised.opacity(0.4)))
                    part.commands.append(.line(form.x, form.y, form.x + form.width, form.y, 1, .line))
                    UIControls.field(in: field, state: activeFocus == value ? .focused : .normal, into: &part)
                    if !nativeInputs.contains(value) {
                        part.text(
                            draft.isEmpty ? "Reply…" : draft, editor.x, editor.y, editor.width,
                            size: measuredCoarse ? 16 : 13, ink: draft.isEmpty ? .muted : .text)
                    }
                    let input = ControlRegion<L.Action>(
                        field, .choose, value,
                        accessibility: .init(
                            label: "Reply", parentID: groupID, role: .combobox, hidden: nativeInputs.contains(value)))
                    part.hits.append(input)
                    UIControls.button(
                        "Reply", in: button, variant: .primary,
                        state: !canReply(thread: thread.id)
                            ? .disabled
                            : (activeFocus == self.id(for: .reply(thread.id), prefix: id) ? .focused : .normal),
                        action: .choose, value: self.id(for: .reply(thread.id), prefix: id), into: &part)
                }
            }
            for i in part.hits.indices where part.hits[i].accessibility.parentID == nil && part.hits[i].value != groupID
            { part.hits[i].accessibility.parentID = groupID }
            part.commands.append(.unclip)
            UIFeedbackDrawing.append(part, opacity: alpha, clip: card.frame.inset(-4), into: &list)
        }
    }
    private func pill<L: ControlDrawing>(
        _ title: String, control: Control, frame: Rect, selected: Bool, focused: String?, hovered: String?, id: String,
        icon: IconName? = nil, into list: inout L
    ) {
        let value = self.id(for: control, prefix: id)
        let isFocused = focused == value
        list.commands.append(
            .rounded(frame, frame.height / 2, selected ? .selected : (hovered == value ? .raised : .panel)))
        list.commands.append(.roundedStroke(frame, frame.height / 2, 1, selected ? .accent : .line))
        if isFocused { list.commands.append(.roundedStroke(frame.inset(-1), frame.height / 2, 2, .accent)) }
        let inset = icon == nil ? 4.0 : 18.0
        if let icon {
            list.commands.append(.icon(Rect(frame.x + 8, frame.y + (frame.height - 11) / 2, 11, 11), icon, .text))
        }
        let font: Double
        switch control {
        case .reaction: font = measuredCoarse ? 14 : 12
        case .resolve: font = measuredCoarse ? 13 : 12
        default: font = 12
        }
        list.commands.append(
            .centerText(
                Rect(frame.x + inset, frame.y, max(0, frame.width - inset - 4), frame.height), title, font, .text, false
            ))
        list.hits.append(ControlRegion(frame, .choose, value, accessibility: .init(label: title, role: .button)))
    }
    private func messagePose(_ record: MessageRecord) -> (x: Double, y: Double, scale: Double, opacity: Double) {
        guard record.phase != .stable else { return (0, 0, 1, 1) }
        let p = min(1, max(0, (lastTime - record.began) / record.duration))
        if reducedMotion { return (0, 0, 1, record.opacity(at: lastTime, reducedMotion: reducedMotion)) }
        if record.phase == .enter {
            let q = UIFeedbackCurve.spring.value(p)
            return (0, -8 * (1 - q), 0.98 + 0.02 * q, record.opacity(at: lastTime, reducedMotion: reducedMotion))
        }
        // Exit motion matches the source's ui-out timing.
        return (24 * MessageRecord.exitProgress(p), 0, 1, record.opacity(at: lastTime, reducedMotion: reducedMotion))
    }
}
