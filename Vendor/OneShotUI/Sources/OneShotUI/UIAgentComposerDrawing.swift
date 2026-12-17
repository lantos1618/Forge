import Foundation

extension UIAgentComposer {
    public func draw<L: ControlDrawing>(
        id: String = "ai.composer", focused: String? = nil, hovered: String? = nil, nativeInputs: Set<String> = [],
        into list: inout L
    ) {
        guard visible, !disposed, let g = layout else { return }
        let hitStart = list.hits.count
        let clip = g.bounds.clipped(to: lastViewport)
        list.commands.append(.clip(g.bounds))
        drawWorkspace(id: id, focused: focused, nativeInputs: nativeInputs, into: &list)
        if conversationStarted {
            if live != nil {
                drawLive(id: id, focused: focused, into: &list)
            } else {
                drawLog(id: id, focused: focused, into: &list)
            }
        } else {
            list.commands.append(
                .centerText(Rect(g.hero.x, g.hero.y, g.hero.width, 32), hero, g.narrow ? 18 : 22, .text, false))
            if !hint.isEmpty {
                list.commands.append(
                    .centerText(Rect(g.hero.x, g.hero.y + 34, g.hero.width, 22), hint, 12, .muted, false))
            }
        }
        for (index, frame) in g.queued.enumerated() where queue.indices.contains(index) {
            list.commands.append(.roundedStroke(frame, 7, 1, .line))
            list.text("Queued", frame.x + 10, frame.y + 5, 48, size: 11, ink: .muted)
            let draft = queue[index]
            let text =
                draft.text.isEmpty
                ? (draft.files.isEmpty
                    ? "Context only" : "\(draft.files.count) \(draft.files.count==1 ? "file":"files")") : draft.text
            list.text(
                Self.short(text, limit: max(1, Int((frame.width - 100) / 6))), frame.x + 62, frame.y + 5,
                max(0, frame.width - 98), size: 12, ink: .muted)
            UIControls.button(
                "", in: Rect(frame.x + max(0, frame.width - 30), frame.y, 30, frame.height), variant: .ghost,
                state: focused == id + ".queue.\(index)" ? .focused : .normal, icon: .close, action: .choose,
                value: id + ".queue.\(index)", accessibilityLabel: "Remove queued message", into: &list)
        }
        list.commands.append(.rounded(g.composer, 16, .panel))
        list.commands.append(
            .roundedStroke(g.composer.inset(0.5), 16, 1, focused == id + ".input" ? .accent.opacity(0.6) : .line))
        for (index, frame) in g.context.enumerated() where context.indices.contains(index) {
            list.commands.append(.rounded(frame, frame.height / 2, .accent.opacity(0.12)))
            list.text(
                Self.short(context[index], limit: 38), frame.x + 8, frame.y + (frame.height - 18) / 2,
                max(0, frame.width - 30), size: 12, ink: .accent)
            UIControls.button(
                "", in: Rect(frame.x + max(0, frame.width - 24), frame.y, 24, frame.height), variant: .ghost,
                state: focused == id + ".removeContext.\(index)" ? .focused : .normal, icon: .close, action: .choose,
                value: id + ".removeContext.\(index)",
                accessibilityLabel: UIStrings.Accessibility.remove(context[index]), into: &list)
        }
        if g.clearContext.width > 0 {
            UIControls.button(
                UIStrings.Action.clear, in: g.clearContext, variant: .ghost, action: .choose,
                value: id + ".clearContext", into: &list)
        }
        for (index, frame) in g.attachments.enumerated() where files.indices.contains(index) {
            list.commands.append(.rounded(frame, 7, .raised))
            let iconRect = Rect(frame.x + 7, frame.y + (frame.height - 18) / 2, 18, 18)
            if let key = files[index].previewKey {
                list.commands.append(.preparedImage(iconRect, key, 1))
            } else {
                list.commands.append(
                    .icon(iconRect, files[index].mimeType.hasPrefix("image/") ? .image : .artifact, .muted))
            }
            list.text(
                Self.short(files[index].name, limit: 22), frame.x + 30, frame.y + (frame.height - 18) / 2,
                max(0, frame.width - 58), size: 12)
            UIControls.button(
                "", in: Rect(frame.x + max(0, frame.width - 26), frame.y, 26, frame.height), variant: .ghost,
                icon: .close, action: .choose, value: id + ".file.\(index)",
                accessibilityLabel: UIStrings.Accessibility.remove(files[index].name), into: &list)
        }
        if !nativeInputs.contains(id + ".input") {
            UIChatMessageDrawing.drawLines(
                draft.isEmpty ? placeholder : draft, in: g.input, ink: draft.isEmpty ? .muted : .text, into: &list)
        }
        let input = ControlRegion<L.Action>(
            g.input, .choose, id + ".input", accessibility: .init(label: UIStrings.Accessibility.message, role: .group),
            keyboardID: id + ".input")
        list.hits.append(input)
        for tool in [Panel.add, .mode, .connectors, .settings] {
            guard let frame = g.tools[tool] else { continue }
            let value = id + "." + tool.rawValue
            let label = toolLabel(tool)
            let expanded = panel == tool
            let labelAlpha = labelValues[tool] ?? 0
            let showLabel = !g.narrow && labelAlpha > 0
            let icon: IconName =
                switch tool {
                case .add: .add
                case .mode: mode.icon
                case .connectors: .webhook
                case .settings: .sliders
                }
            let selected = expanded || focused == value || hovered == value
            let ink: Ink =
                tool == .mode
                ? mode.tone.ink : (tool == .connectors && connectors.contains(where: { $0.on }) ? .accent : .muted)
            if selected { list.commands.append(.rounded(frame, frame.height / 2, .raised)) }
            let iconRect = Rect(frame.x + 8, frame.y + (frame.height - 16) / 2, 16, 16)
            let pulse: Double =
                tool == .mode
                ? (modeStarted.map {
                    let p = min(1, max(0, (lastTime - $0) / 0.45))
                    return 0.6 + 0.4 * p + sin(p * .pi) * 0.22
                } ?? 1.0) : 1.0
            list.commands.append(
                .icon(Rect(iconRect.x + 8 - 8 * pulse, iconRect.y + 8 - 8 * pulse, 16 * pulse, 16 * pulse), icon, ink))
            if showLabel {
                list.commands.append(.clip(frame))
                list.text(
                    label, frame.x + 30 - 4 * (1 - labelAlpha), frame.y + (frame.height - 18) / 2,
                    max(0, frame.width - 34), size: 12, ink: ink.opacity(labelAlpha))
                list.commands.append(.unclip)
            }
            let hit = ControlRegion<L.Action>(
                frame, .choose, value,
                accessibility: .init(
                    label: tool == .mode
                        ? "Permission mode: " + mode.label : tool == .settings ? "Model settings" : label,
                    help: tool == .settings || tool == .connectors
                        ? "Nonmodal settings dialog" : "Menu. Arrow keys move; Escape returns to this button.",
                    role: .popup, controlsID: id + ".panel", expanded: expanded), keyboardID: value)
            list.hits.append(hit)
            if focused == value { list.commands.append(.roundedStroke(frame.inset(1), frame.height / 2, 1.5, .accent)) }
        }
        let sendState: UIControls.State =
            (!canSend && !stopAvailable) ? .disabled : (focused == id + ".send" ? .focused : .normal)
        UIControls.button(
            "", in: g.send, variant: .primary, state: sendState,
            icon: stopAvailable ? .stop : (busy && canSend ? .clock : .send), action: .choose, value: id + ".send",
            accessibilityLabel: stopAvailable
                ? UIStrings.Action.stop : busy && canSend ? "Queue follow-up" : UIStrings.Action.send, into: &list)
        if !status.isEmpty {
            let width = min(150, max(0, g.bar.width - g.send.width - g.tools.values.reduce(0) { $0 + $1.width } - 8))
            if width > 12 {
                let r = Rect(g.send.x - width - 4, g.send.y, width, g.send.height)
                list.commands.append(
                    .ellipse(
                        Rect(r.x, r.y + r.height / 2 - 3, 6, 6), waiting ? .danger : queue.isEmpty ? .warning : .accent)
                )
                list.text(status, r.x + 10, r.y + (r.height - 18) / 2, max(0, r.width - 10), size: 11, ink: .muted)
            }
        }
        if !status.isEmpty {
            let hit = ControlRegion<L.Action>(
                g.composer, .choose, id + ".status", accessibility: .init(label: status, role: .staticText, only: true))
            list.hits.append(hit)
        }
        if dropActive {
            list.commands.append(.rounded(g.composer, 16, .accent.opacity(0.12)))
            list.commands.append(.roundedStroke(g.composer.inset(1), 16, 2, .accent))
            list.commands.append(.centerText(g.composer, "Drop files to attach", 13, .accent, false))
        }
        list.commands.append(.unclip)
        for index in list.hits.indices.reversed() where index >= hitStart {
            list.hits[index].rect = list.hits[index].rect.clipped(to: clip)
            if list.hits[index].rect.width <= 0 || list.hits[index].rect.height <= 0 { list.hits.remove(at: index) }
        }
    }
    public func drawOverlays<L: ControlDrawing>(
        id: String = "ai.composer", focused: String? = nil, hovered: String? = nil, nativeInputs: Set<String> = [],
        into list: inout L
    ) {
        guard visible, !disposed, let g = layout else { return }
        if let panelRect = g.panel, let body = g.panelBody, let panel {
            let hitStart = list.hits.count
            let commandStart = list.commands.count
            list.commands.append(.backdrop(panelRect, 14, 1))
            list.commands.append(.rounded(panelRect, 14, .panel))
            list.commands.append(.roundedStroke(panelRect.inset(0.5), 14, 1, .line))
            let surface = ControlRegion<L.Action>(
                panelRect, .choose, id + ".panel",
                accessibility: .init(
                    label: toolLabel(panel), role: panel == .add || panel == .mode ? .group : .dialog, only: true,
                    modal: false))
            list.hits.append(surface)
            if let search = g.search {
                list.commands.append(.rounded(search, 7, .background))
                list.commands.append(
                    .roundedStroke(search.inset(0.5), 7, 1, focused == id + ".connectorSearch" ? .accent : .line))
                if !nativeInputs.contains(id + ".connectorSearch") {
                    list.text(
                        connectorQuery.isEmpty ? "Search connectors and MCP servers" : connectorQuery, search.x + 7,
                        search.y + (search.height - 18) / 2, max(0, search.width - 14), size: 12,
                        ink: connectorQuery.isEmpty ? .muted : .text)
                }
                let input = ControlRegion<L.Action>(
                    search, .choose, id + ".connectorSearch",
                    accessibility: .init(label: "Search connectors", parentID: id + ".panel", role: .group),
                    keyboardID: id + ".connectorSearch")
                list.hits.append(input)
            }
            list.commands.append(.clip(body))
            for (index, row) in panelRows.enumerated() {
                let r = Rect(body.x, body.y + row.top - panelVertical, body.width, row.height)
                let value = row.id
                let selected =
                    focused == value || hovered == value || (panel == .add || panel == .mode) && index == panelSelection
                guard r.clipped(to: body).height > 0 else { continue }
                switch row.kind {
                case .heading: list.text(row.title, r.x + 8, r.y + 6, max(0, r.width - 16), size: 11, ink: .muted)
                case .steps(let steps, let value):
                    list.text(row.title, r.x + 8, r.y + 6, r.width - 16, size: 13)
                    list.commands.append(.rightText(Rect(r.x + 8, r.y + 6, r.width - 16, 20), value, 12, .muted, false))
                    if steps.count > 1 {
                        let slider = UISliderValue(
                            Double(steps.firstIndex(of: value) ?? 0), range: 0...Double(steps.count - 1))
                        drawSlider(
                            slider, label: row.title, labels: steps,
                            in: Rect(r.x + 8, r.y + 28, max(0, r.width - 16), 36), id: row.id, focused: focused,
                            into: &list)
                    } else {
                        list.text(
                            "\(model.name) has one \(row.title.lowercased()) setting", r.x + 8, r.y + 30, r.width - 16,
                            size: 11, ink: .muted)
                    }
                case .temperature:
                    list.text("Creativity", r.x + 8, r.y + 6, r.width - 16, size: 13)
                    list.commands.append(
                        .rightText(
                            Rect(r.x + 8, r.y + 6, r.width - 16, 20), String(format: "%.1f", settings.temp), 12, .muted,
                            false))
                    drawSlider(
                        .init(settings.temp, range: 0...1, step: 0.1), label: "Creativity", labels: [],
                        in: Rect(r.x + 8, r.y + 30, max(0, r.width - 16), 36), id: row.id, focused: focused, into: &list
                    )
                case .toggle:
                    if selected { list.commands.append(.rounded(r.inset(1), 7, .raised)) }
                    let connector = panel == .connectors ? connectors.first { $0.name == row.title } : nil
                    let leading = connector == nil ? 8.0 : 44.0
                    if let connector {
                        let color = Int(connector.color.dropFirst(), radix: 16).map { Ink.hex($0) } ?? .muted
                        list.commands.append(.rounded(Rect(r.x + 7, r.y + 10, 28, 28), 7, color))
                        list.commands.append(
                            .centerText(
                                Rect(r.x + 7, r.y + 10, 28, 28), String(connector.name.prefix(2)), 11, Ink(1, 1, 1),
                                false))
                    }
                    let toggleRect = Rect(
                        r.x + leading, r.y, max(0, r.width - leading - 8), row.height - (row.subtitle.isEmpty ? 0 : 18))
                    UIControls.toggle(
                        row.title, on: row.checked, in: toggleRect, state: focused == value ? .focused : .normal,
                        value: value, into: &list)
                    if !row.subtitle.isEmpty {
                        list.text(
                            Self.short(row.subtitle, limit: max(1, Int((r.width - leading - 56) / 5.5))), r.x + leading,
                            r.y + row.height - 22, max(0, r.width - leading - 54), size: 11, ink: .muted)
                    }
                    if let last = list.hits.indices.last {
                        list.hits[last].rect = r
                        list.hits[last].accessibility.role = .checkbox
                        list.hits[last].accessibility.checked = row.checked
                    }
                case .action, .radio:
                    if selected { list.commands.append(.rounded(r.inset(1), 7, .raised)) }
                    let warn =
                        panel == .mode && value == id + ".modeChoice.\(modes.firstIndex(where:{$0.id=="yolo"}) ?? -1)"
                    let ink: Ink = warn ? .warning : .text
                    list.text(row.title, r.x + 10, r.y + 8, max(0, r.width - 36), size: 13, ink: ink)
                    for (i, line) in Self.wrap(row.subtitle, width: r.width - 40, size: 11).enumerated() {
                        list.text(line, r.x + 10, r.y + 28 + Double(i) * 16, r.width - 40, size: 11, ink: .muted)
                    }
                    if row.checked {
                        list.commands.append(.icon(Rect(r.x + r.width - 24, r.y + 10, 14, 14), .check, .text))
                    }
                    var hit = ControlRegion<L.Action>(
                        r, .choose, value,
                        accessibility: .init(
                            label: row.title + (row.subtitle.isEmpty ? "" : ", " + row.subtitle),
                            role: panel == .mode || value.contains(".modelChoice.")
                                ? .radio : panel == .add ? .menuItem : .button))
                    if case .radio = row.kind { hit.accessibility.checked = row.checked }
                    hit.keyboardID = value
                    list.hits.append(hit)
                }
            }
            list.commands.append(.unclip)
            if panelProgress < 1 {
                for index in commandStart..<list.commands.count {
                    list.commands[index] = list.commands[index].opacity(panelProgress)
                }
            }
            for index in list.hits.indices.reversed() where index >= hitStart {
                list.hits[index].accessibility.parentID = id + ".panel"
                if list.hits[index].value != id + ".panel" && list.hits[index].value != id + ".connectorSearch" {
                    list.hits[index].rect = list.hits[index].rect.clipped(to: body)
                }
                if list.hits[index].rect.width <= 0 || list.hits[index].rect.height <= 0 { list.hits.remove(at: index) }
            }
        }
        if g.selection.width > 0 {
            UIControls.button(
                "Add to chat", in: g.selection, variant: .primary,
                state: focused == id + ".addSelection" ? .focused : .normal, action: .choose,
                value: id + ".addSelection", into: &list)
        }
    }
}

extension UIAgentComposer {
    func toolLabel(_ panel: Panel) -> String {
        switch panel {
        case .add: "Add files"
        case .mode: mode.label
        case .connectors: "Connectors"
        case .settings: settings.model + " · " + settings.speed + " · " + settings.effort
        }
    }
    func drawWorkspace<L: ControlDrawing>(id: String, focused: String?, nativeInputs: Set<String>, into list: inout L) {
        guard let g = layout, g.workspace.width > 0 else { return }
        let r = g.workspace
        list.commands.append(.rounded(r, 12, .background))
        list.commands.append(.roundedStroke(r.inset(0.5), 12, 1, .line))
        if g.narrow {
            UIControls.button(
                "Workspace", in: g.workspaceToggle, variant: .ghost,
                state: focused == id + ".workspace" ? .focused : .normal, icon: .artifact, action: .choose,
                value: id + ".workspace", into: &list)
            if let last = list.hits.indices.last { list.hits[last].accessibility.expanded = workspaceOpen }
        } else {
            list.text("Workspace", r.x + 12, r.y + 13, r.width - 24, size: 13)
            for (i, line) in Self.wrap(
                "Click an item or select text to add it as context", width: r.width - 24, size: 11
            ).enumerated() { list.text(line, r.x + 12, r.y + 34 + Double(i) * 14, r.width - 24, size: 11, ink: .muted) }
        }
        for (index, frame) in g.workspaceItems.enumerated() where items.indices.contains(index) {
            let item = items[index]
            let on = context.contains(item.label)
            if on {
                list.commands.append(.rounded(frame, 7, .accent.opacity(0.1)))
                list.commands.append(.roundedStroke(frame.inset(0.5), 7, 1, .accent))
            }
            list.commands.append(.rounded(Rect(frame.x + 8, frame.y + 11, 28, 28), 6, .panel))
            list.commands.append(.centerText(Rect(frame.x + 8, frame.y + 11, 28, 28), item.icon, 13, .text, false))
            list.text(item.title, frame.x + 46, frame.y + 8, max(0, frame.width - 50), size: 13)
            list.text(
                Self.short(item.subtitle, limit: max(1, Int((frame.width - 50) / 5.5))), frame.x + 46, frame.y + 28,
                max(0, frame.width - 50), size: 11, ink: .muted)
            var hit = ControlRegion<L.Action>(
                frame, .choose, id + ".context.\(index)",
                accessibility: .init(label: item.title + ", " + item.subtitle, role: .toggleButton, pressed: on))
            hit.keyboardID = hit.value
            list.hits.append(hit)
            if focused == hit.value { list.commands.append(.roundedStroke(frame.inset(1), 7, 1.5, .accent)) }
        }
        if !document.isEmpty, !g.narrow || workspaceOpen, g.document.height > 0 {
            if !nativeInputs.contains(id + ".document") {
                UIChatMessageDrawing.drawLines(document, in: g.document, ink: .muted, into: &list)
            }
            let hit = ControlRegion<L.Action>(
                g.document, .choose, id + ".document",
                accessibility: .init(
                    label: document, help: "Select text and choose Add to chat", role: .staticText, only: true))
            list.hits.append(hit)
        }
    }
    func drawLog<L: ControlDrawing>(id: String, focused: String?, into list: inout L) {
        guard let g = layout else { return }
        let hitStart = list.hits.count
        list.commands.append(.clip(g.log))
        for row in logRows {
            guard let message = messages.first(where: { $0.id == row.id }) else { continue }
            let r = Rect(g.log.x + row.frame.x, g.log.y + row.frame.y - logVertical, row.frame.width, row.frame.height)
            guard r.clipped(to: g.log).height > 0 else { continue }
            var mx = r.x
            var my = r.y
            for metadata in row.metadata {
                let width = min(r.width, Self.textWidth(metadata, size: 11) + 16)
                if mx > r.x, mx + width > r.x + r.width {
                    mx = r.x
                    my += 24
                }
                UIControls.badge(
                    Self.short(metadata, limit: 60),
                    tone: message.isUser ? .information : metadata == message.mode.label ? message.mode.tone : .neutral,
                    in: Rect(mx, my, width, 20), into: &list)
                mx += width + 4
            }
            let textY = row.metadata.isEmpty ? r.y : my + 26
            let textRect = Rect(
                r.x, textY, r.width,
                max(message.phase == .error ? 42 : 20, Double(max(1, row.lines.count)) * 20) + (message.isUser ? 16 : 0)
            )
            if message.isUser {
                list.commands.append(.rounded(textRect, 14, .raised))
                UIChatMessageDrawing.drawLines(message.text, in: textRect.inset(10), into: &list)
            } else if message.phase == .waiting {
                for index in 0..<3 {
                    let alpha = reducedMotion ? 0.6 : 0.35 + 0.65 * (sin(lastTime * 6 - Double(index) * 0.8) + 1) / 2
                    list.commands.append(
                        .ellipse(Rect(textRect.x + Double(index) * 8, textRect.y + 8, 4, 4), .muted.opacity(alpha)))
                }
            } else if message.phase == .error {
                list.commands.append(.rounded(textRect, 7, .danger.opacity(0.09)))
                UIChatMessageDrawing.drawLines(
                    message.error ?? UIStrings.Status.somethingWentWrong, in: textRect.inset(6), ink: .danger,
                    into: &list)
                UIControls.button(
                    UIStrings.Action.retry, in: Rect(r.x, textRect.y + textRect.height + 4, 60, 30),
                    variant: .secondary, state: busy ? .disabled : .normal, action: .choose,
                    value: id + ".retry.\(message.id)", into: &list)
            } else {
                UIChatMessageDrawing.drawLines(message.shownText, in: textRect, into: &list)
            }
            if !row.actionLines.isEmpty, let action = message.action {
                let card = Rect(r.x, r.y + row.approvalTop, r.width, row.height)
                list.commands.append(.rounded(card, 9, .warning.opacity(0.06)))
                list.commands.append(.roundedStroke(card.inset(0.5), 9, 1, .warning.opacity(0.35)))
                var y = card.y + 10
                for (index, line) in row.actionLines.enumerated() {
                    list.text(
                        line, card.x + 12, y, max(0, card.width - 24), size: index == 0 ? 12 : 13,
                        ink: index == 0 ? .muted : .text,
                        mono: index >= 1 + Self.wrap(action.summary, width: card.width - 24).count
                            + action.recipients.count)
                    y += 19
                }
                let buttonY = card.y + card.height - 40
                let disabled = message.deciding
                UIControls.button(
                    UIStrings.Action.deny, in: Rect(card.x + 12, buttonY, 70, 30), variant: .secondary,
                    state: disabled ? .disabled : focused == id + ".deny.\(message.id)" ? .focused : .normal,
                    action: .choose, value: id + ".deny.\(message.id)", into: &list)
                UIControls.button(
                    disabled ? "Working…" : UIStrings.Action.approve,
                    in: Rect(card.x + max(90, card.width - 100), buttonY, min(88, max(0, card.width - 102)), 30),
                    variant: .primary,
                    state: disabled ? .disabled : focused == id + ".approve.\(message.id)" ? .focused : .normal,
                    action: .choose, value: id + ".approve.\(message.id)", into: &list)
                if message.demo {
                    list.text("Demo", card.x + 90, buttonY + 8, max(0, card.width - 200), size: 11, ink: .muted)
                }
            }
            if let approval = message.approval {
                let lines = Self.wrap(approval.text, width: r.width - 24)
                let outcome = Rect(r.x, textRect.y + textRect.height + 8, r.width, Double(lines.count) * 20 + 20)
                list.commands.append(
                    .rounded(outcome, 7, approval.approved && approval.confirmed ? .success.opacity(0.09) : .raised))
                UIChatMessageDrawing.drawLines(
                    approval.text, in: outcome.inset(10),
                    ink: approval.approved && approval.confirmed ? .success : .muted, into: &list)
            }
        }
        list.commands.append(.unclip)
        for index in list.hits.indices.reversed() where index >= hitStart {
            list.hits[index].rect = list.hits[index].rect.clipped(to: g.log)
            if list.hits[index].rect.width <= 0 || list.hits[index].rect.height <= 0 { list.hits.remove(at: index) }
        }
        if !followLatest, logMaximum > 0 {
            UIControls.button(
                "Jump to latest",
                in: Rect(
                    g.log.x + max(0, (g.log.width - 130) / 2), g.log.y + max(0, g.log.height - 38),
                    min(130, g.log.width), 32), variant: .secondary, icon: .arrowDown, action: .choose,
                value: id + ".latest", into: &list)
        }
    }
    func drawSlider<L: ControlDrawing>(
        _ value: UISliderValue, label: String, labels: [String], in rect: Rect, id: String, focused: String?,
        into list: inout L
    ) {
        let layout = UISliderLayout(in: rect)
        let x = layout.x(for: value.fraction)
        list.commands.append(.rounded(layout.track, 3, .line))
        list.commands.append(
            .rounded(Rect(layout.track.x, layout.track.y, max(0, x - layout.track.x), layout.track.height), 3, .text))
        if labels.count > 1 {
            for index in labels.indices {
                let markX = layout.x(for: Double(index) / Double(labels.count - 1))
                list.commands.append(.ellipse(Rect(markX - 2, layout.track.y + 1, 4, 4), .muted))
            }
        }
        let thumb = Rect(x - 8, rect.y + rect.height / 2 - 8, 16, 16)
        list.commands.append(.ellipse(thumb, .panel))
        list.commands.append(.roundedStroke(thumb, 8, 1, .line))
        if focused == "slider:" + id { list.commands.append(.roundedStroke(thumb.inset(-3), 11, 2, .accent)) }
        let hit = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: label, role: .spinbutton, value: value.value, minimum: value.minimum, maximum: value.maximum,
                valueDescription: labels.indices.contains(Int(value.value))
                    ? labels[Int(value.value)] : String(format: "%.1f", value.value)), keyboardID: "slider:" + id,
            slider: value)
        list.hits.append(hit)
    }
}
