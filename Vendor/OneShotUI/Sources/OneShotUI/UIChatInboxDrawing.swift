import Foundation

private enum Metrics {
    static let iconButtonSide = 36.0
}

extension UIChatInbox {
    public func draw<L: ControlDrawing>(
        id: String = "chat.inbox", nativeEditors: Set<Editor> = [], focused: String? = nil, hovered: String? = nil,
        into list: inout L
    ) {
        guard let g = layoutCache else { return }
        list.commands.append(.rounded(g.bounds, 8, .panel))
        list.commands.append(.roundedStroke(g.bounds, 8, 1, .line))
        list.commands.append(.clipRounded(g.bounds, 8))
        if let pane = g.list {
            drawConversations(
                id: id, in: pane, nativeEditor: nativeEditors.contains(.search), focused: focused, into: &list)
        }
        if let pane = g.thread {
            drawThread(id: id, in: pane, nativeEditor: nativeEditors.contains(.composer), focused: focused, into: &list)
        }
        if let pane = g.details { drawDetails(id: id, in: pane, into: &list) }
        list.commands.append(.unclip)
    }
    public func drawOverlay<L: ControlDrawing>(id: String = "chat.inbox", into list: inout L) {
        guard let g = layoutCache, let overlay = g.overlay, let thread = g.thread else { return }
        let first = list.hits.count
        list.commands.append(.clipRounded(g.bounds, 8))
        list.commands.append(.clip(thread))
        list.commands.append(.backdrop(overlay, 0, 1))
        list.fill(overlay, .panel)
        list.commands.append(.line(overlay.x, overlay.y, overlay.x, overlay.y + overlay.height, 1, .line))
        let shield = ControlRegion<L.Action>(
            overlay, .choose, id + ".details.shield", accessibility: .init(hidden: true))
        list.hits.append(shield)
        UIControls.button(
            "", in: Rect(overlay.x + overlay.width - 42, overlay.y + 6, Metrics.iconButtonSide, Metrics.iconButtonSide),
            variant: .ghost, icon: .close, action: .choose, value: id + ".details.close",
            accessibilityLabel: "Close details", into: &list)
        drawDetails(
            id: id, in: Rect(overlay.x, overlay.y + 48, overlay.width, max(0, overlay.height - 48)), into: &list)
        list.commands.append(.unclip)
        list.commands.append(.unclip)
        UIFeedbackText.clipHits(from: first, to: overlay.clipped(to: thread).clipped(to: g.bounds), into: &list)
        if !details { for i in first..<list.hits.count { list.hits[i].accessibility.only = true } }
    }
    private func drawConversations<L: ControlDrawing>(
        id: String, in pane: Rect, nativeEditor: Bool, focused: String?, into list: inout L
    ) {
        guard let g = layoutCache else { return }
        let top = coarse ? 64.0 : 52.0
        let viewport = Rect(pane.x, pane.y + top, pane.width, max(0, pane.height - top))
        let shown = shown
        UIControls.field(in: g.search, state: focused == id + ".search" ? .focused : .normal, into: &list)
        if !nativeEditor {
            list.text(
                query.isEmpty ? "Search" : query, g.search.x + 10, g.search.y + (g.search.height - 20) / 2,
                max(0, g.search.width - 20), size: coarse ? 16 : 13, ink: query.isEmpty ? .muted : .text)
        }
        let editor = ControlRegion<L.Action>(
            g.search, .choose, id + ".search", accessibility: .init(label: "Search conversations", hidden: nativeEditor)
        )
        list.hits.append(editor)
        let group = ControlRegion<L.Action>(
            viewport, .choose, id + ".conversations",
            accessibility: .init(label: "Conversations", role: .listbox, only: true, setSize: shown.count))
        list.hits.append(group)
        list.commands.append(.line(pane.x, pane.y + top, pane.x + pane.width, pane.y + top, 1, .line))
        list.commands.append(.clip(viewport))
        for (index, c) in shown.enumerated() {
            let rect = Rect(pane.x, viewport.y + Double(index) * 57 - listOffset, pane.width, 57)
            let clipped = rect.clipped(to: viewport)
            let value = id + ".conversation." + c.id
            let onscreen = clipped.width > 0 && clipped.height > 0
            let hit = ControlRegion<L.Action>(
                onscreen ? clipped : Rect(viewport.x, viewport.y, 0, 0), .choose, value,
                accessibility: .init(
                    label: c.name + ", " + c.last + ((c.unread ?? 0) > 0 ? ", \(c.unread!) unread" : ""),
                    parentID: id + ".conversations", role: .option, checked: c.id == selectedID, only: !onscreen,
                    positionInSet: index + 1, setSize: shown.count))
            list.hits.append(hit)
            guard onscreen else { continue }
            if c.id == selectedID, g.mode != .narrow { list.fill(rect, .selected) }
            if focused == value { list.commands.append(.roundedStroke(rect.inset(1), 0, 2, .accent)) }
            let avatarStart = list.hits.count
            UIAvatar.draw(
                .init(c.name, presence: c.online ? .online : nil), id: id + ".avatar." + c.id,
                in: Rect(rect.x + 12, rect.y + 10, 36, 36), into: &list)
            for i in avatarStart..<list.hits.count {
                list.hits[i].accessibility.only = true
                list.hits[i].accessibility.parentID = value
            }
            let x = rect.x + 58
            let w = max(0, rect.width - 70)
            list.commands.append(
                .styledText(
                    Rect(x, rect.y + 10, max(0, w - 54), 18), [.init(c.name, .text, style: .init(bold: true))], 13,
                    false))
            list.commands.append(
                .rightText(Rect(rect.x + rect.width - 68, rect.y + 11, 56, 16), c.last, 11, .muted, false))
            let preview =
                typing.contains(c.id)
                ? "typing…" : c.messages.last.map { ($0.from == .me ? "You: " : "") + $0.text } ?? ""
            list.text(preview, x, rect.y + 28, max(0, w - 26), size: 12, ink: typing.contains(c.id) ? .accent : .muted)
            if let count = c.unread, count > 0 {
                let progress = unreadEntries[c.id].map { UIFeedbackCurve.spring.value((lastTime - $0) / 0.55) } ?? 1
                let scale = 0.4 + 0.6 * progress
                let box = Rect(rect.x + rect.width - 34, rect.y + 33, 22, 18)
                list.commands.append(
                    .rounded(
                        Rect(
                            box.x + box.width * (1 - scale) / 2, box.y + box.height * (1 - scale) / 2,
                            box.width * scale, box.height * scale), 9, .accent))
                list.commands.append(.centerText(box, String(count), 11, .onPrimary, false))
            }
            list.commands.append(
                .line(rect.x, rect.y + rect.height, rect.x + rect.width, rect.y + rect.height, 1, .line))
        }
        if shown.isEmpty {
            list.commands.append(
                .centerText(
                    viewport,
                    Self.trimmed(query).isEmpty ? "No conversations yet" : "No conversations match “\(query)”", 13,
                    .muted, false))
        }
        list.commands.append(.unclip)
    }
    private func drawThread<L: ControlDrawing>(
        id: String, in pane: Rect, nativeEditor: Bool, focused: String?, into list: inout L
    ) {
        guard let g = layoutCache, let c = current else { return }
        var x = pane.x + 12
        if g.mode == .narrow {
            UIControls.button(
                "", in: Rect(x, pane.y + 9, Metrics.iconButtonSide, Metrics.iconButtonSide), variant: .ghost,
                icon: .chevronLeft, action: .choose, value: id + ".back", accessibilityLabel: "Back to conversations",
                into: &list)
            x += 46
        }
        UIAvatar.draw(.init(c.name), id: id + ".current.avatar", in: Rect(x, pane.y + 12, 30, 30), into: &list)
        x += 40
        list.commands.append(
            .styledText(
                Rect(x, pane.y + 8, max(0, pane.x + pane.width - x - 52), 20),
                [.init(c.name, .text, style: .init(bold: true))], 14, false))
        list.text(
            isTyping ? "typing…" : (c.online ? "Online" : "Last seen " + c.last), x, pane.y + 29,
            max(0, pane.x + pane.width - x - 52), size: 12, ink: .muted)
        if g.mode != .threePanes {
            UIControls.button(
                "", in: Rect(pane.x + pane.width - 48, pane.y + 9, Metrics.iconButtonSide, Metrics.iconButtonSide),
                variant: .ghost, icon: .information, action: .choose, value: id + ".details",
                accessibilityLabel: "Conversation details", into: &list)
            if let index = list.hits.indices.last { list.hits[index].accessibility.pressed = details }
        }
        list.commands.append(.line(pane.x, pane.y + 54, pane.x + pane.width, pane.y + 54, 1, .line))
        let log = ControlRegion<L.Action>(
            g.log, .choose, id + ".log",
            accessibility: .init(label: "Messages with " + c.name, help: "Message log", role: .group, only: true))
        list.hits.append(log)
        list.commands.append(.clip(g.log))
        let dividerY = g.log.y + 20 - threadOffset
        list.commands.append(
            .line(
                g.log.x + 12 + threadX, dividerY + 7, g.log.x + g.log.width / 2 - 30 + threadX, dividerY + 7, 1,
                .line.opacity(threadOpacity)))
        list.commands.append(
            .line(
                g.log.x + g.log.width / 2 + 30 + threadX, dividerY + 7, g.log.x + g.log.width - 12 + threadX,
                dividerY + 7, 1, .line.opacity(threadOpacity)))
        list.commands.append(
            .centerText(
                Rect(g.log.x + g.log.width / 2 - 28 + threadX, dividerY, 56, 14), UIStrings.Action.today, 11,
                .muted.opacity(threadOpacity), false))
        for message in c.messages {
            guard let b = bubbleCache[message.id], let rect = bubbleRect(message.id) else { continue }
            let clipped = rect.clipped(to: g.log)
            let value = id + ".message." + message.id
            let text = ControlRegion<L.Action>(
                clipped, .choose, value,
                accessibility: .init(
                    label: message.text
                        + (message.status == .sending ? ", sending" : (message.status == .failed ? ", not sent" : "")),
                    parentID: id + ".log", role: .staticText, only: true))
            list.hits.append(text)
            guard clipped.width > 0, clipped.height > 0 else { continue }
            var part = DrawingList<L.Action>(
                width: list.commands.count > 0 ? g.bounds.width : 0, height: g.bounds.height)
            let entry = messageEntries[message.id].map { UIFeedbackCurve.spring.value((lastTime - $0) / 0.3) } ?? 1
            let bubble = Rect(rect.x, rect.y, b.width, b.textHeight + 16)
            let background: Ink = b.from == .me ? .text : .raised
            let foreground: Ink = b.from == .me ? .onPrimary : .text
            part.commands.append(.rounded(bubble, 12, background))
            let corner = Rect(
                b.from == .me ? bubble.x + bubble.width - 12 : bubble.x, bubble.y + bubble.height - 12, 12, 12)
            part.commands.append(.rounded(corner, 5, background))
            UIFeedbackText.draw(
                b.lines, in: Rect(bubble.x + 12, bubble.y + 8, max(0, bubble.width - 24), b.textHeight), size: 13,
                pitch: 18.85, ink: foreground, into: &part)
            if b.status == .failed {
                let retryY = bubble.y + bubble.height + 2
                part.text(UIStrings.Status.notSent, bubble.x, retryY, max(0, bubble.width - 38), size: 11, ink: .danger)
                UIControls.button(
                    UIStrings.Action.retry,
                    in: Rect(bubble.x + max(0, bubble.width - 40), retryY, 40, coarse ? 32 : 20), variant: .ghost,
                    action: .choose, value: id + ".retry." + c.id + "." + b.id, accessibilityLabel: "Retry message",
                    into: &part)
            }
            UIFeedbackDrawing.append(
                part, dx: 0, dy: 10 * (1 - entry), scale: 0.96 + 0.04 * entry,
                anchor: .init(b.from == .me ? bubble.x + bubble.width : bubble.x, bubble.y + bubble.height),
                opacity: threadOpacity * (b.status == .sending ? 0.6 : 1) * min(1, max(0, entry)), clip: g.log,
                into: &list)
        }
        if isTyping || typingExit != nil {
            let y = g.log.y + threadHeight - 42 - threadOffset
            let alpha =
                typingExit.map { max(0, 1 - (lastTime - $0) / 0.1) } ?? typingEntry.map {
                    min(1, (lastTime - $0) / 0.3)
                } ?? 1
            list.commands.append(.rounded(Rect(g.log.x + 12, y, 52, 28), 12, .raised.opacity(alpha)))
            for i in 0..<3 {
                let phase = reducedMotion ? 0 : sin(lastTime * 7 - Double(i) * 0.7)
                list.commands.append(
                    .ellipse(Rect(g.log.x + 24 + Double(i) * 9, y + 12 - phase * 2, 4, 4), .muted.opacity(alpha)))
            }
            let typing = ControlRegion<L.Action>(
                Rect(g.log.x + 12, y, 52, 28).clipped(to: g.log), .choose, id + ".typing",
                accessibility: .init(
                    label: (c.name.split(separator: " ").first.map(String.init) ?? c.name) + " is typing",
                    role: .staticText, only: true))
            list.hits.append(typing)
        }
        list.commands.append(.unclip)
        list.commands.append(.rounded(g.composer, g.composer.height / 2, .panel))
        list.commands.append(
            .roundedStroke(g.composer, g.composer.height / 2, 1, focused == id + ".composer" ? .muted : .line))
        if !nativeEditor {
            list.text(
                draft.isEmpty ? "Write a message" : draft, g.composerEditor.x,
                g.composerEditor.y + (g.composerEditor.height - 20) / 2, g.composerEditor.width, size: coarse ? 16 : 13,
                ink: draft.isEmpty ? .muted : .text)
        }
        let editor = ControlRegion<L.Action>(
            g.composerEditor, .choose, id + ".composer",
            accessibility: .init(label: UIStrings.Accessibility.message, hidden: nativeEditor))
        list.hits.append(editor)
        list.commands.append(.rounded(g.send, g.send.width / 2, .text.opacity(canSend ? 1 : 0.4)))
        list.commands.append(.icon(g.send.inset((g.send.width - 15) / 2), .send, .onPrimary))
        let send = ControlRegion<L.Action>(
            g.send, .choose, id + ".send",
            accessibility: .init(label: UIStrings.Action.send, role: .button, enabled: canSend))
        list.hits.append(send)
    }
    private func drawDetails<L: ControlDrawing>(id: String, in bounds: Rect, into list: inout L) {
        guard let c = current else { return }
        let group = ControlRegion<L.Action>(
            bounds, .choose, id + ".details.content",
            accessibility: .init(
                label:
                    "Details for \(c.name), \(c.role), \(c.location), Local time \(localTime), \(c.files.count) shared files",
                role: .group, only: true))
        list.hits.append(group)
        let first = list.hits.count
        list.commands.append(.clip(bounds))
        var y = bounds.y + 16 - detailsOffset
        UIAvatar.draw(
            .init(c.name, presence: c.online ? .online : nil), id: id + ".details.avatar",
            in: Rect(bounds.x + (bounds.width - 64) / 2, y, 64, 64), into: &list)
        y += 74
        list.commands.append(
            .centerText(Rect(bounds.x + 12, y, max(0, bounds.width - 24), 20), c.name, 14, .text, false))
        y += 26
        list.commands.append(
            .centerText(Rect(bounds.x + 12, y, max(0, bounds.width - 24), 18), c.role, 12, .muted, false))
        y += 18
        if allowsCall || allowsProfile {
            y += 8
            let n = (allowsCall ? 1 : 0) + (allowsProfile ? 1 : 0)
            let w = min(96, (bounds.width - 32) / Double(n))
            var x = bounds.x + (bounds.width - (Double(n) * w + Double(n - 1) * 8)) / 2
            if allowsCall {
                UIControls.button(
                    "Call", in: Rect(x, y, w, 32), icon: .phone, action: .choose, value: id + ".call", into: &list)
                x += w + 8
            }
            if allowsProfile {
                UIControls.button(
                    "Profile", in: Rect(x, y, w, 32), icon: .person, action: .choose, value: id + ".profile",
                    into: &list)
            }
            y += 36
        }
        y += 12
        for (label, value) in [
            ("Location", c.location), ("Local time", localTime), ("Shared files", String(c.files.count)),
        ] {
            list.text(label, bounds.x + 12, y + 8, max(0, bounds.width / 2 - 12), size: 12, ink: .muted)
            list.commands.append(
                .rightText(
                    Rect(bounds.x + bounds.width / 2, y + 8, max(0, bounds.width / 2 - 12), 18), value, 12, .text, false
                ))
            list.commands.append(.line(bounds.x + 12, y + 32, bounds.x + bounds.width - 12, y + 32, 1, .line))
            y += 32
        }
        y += 8
        for file in c.files {
            list.commands.append(.icon(Rect(bounds.x + 18, y + 4, 13, 13), .artifact, .muted))
            list.text(file, bounds.x + 39, y + 2, max(0, bounds.width - 51), size: 12)
            let hit = ControlRegion<L.Action>(
                Rect(bounds.x + 12, y, bounds.width - 24, 24), .choose, id + ".file." + file,
                accessibility: .init(label: file, role: .staticText, only: true))
            list.hits.append(hit)
            y += 24
        }
        for i in first..<list.hits.count where list.hits[i].accessibility.parentID == nil {
            list.hits[i].accessibility.parentID = id + ".details.content"
        }
        list.commands.append(.unclip)
        UIFeedbackText.clipHits(from: first, to: bounds, into: &list)
    }
}
