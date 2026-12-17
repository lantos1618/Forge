import Foundation

extension UIAgentComposer {
    public struct Layout: Sendable {
        public let bounds, workspace, main, hero, log, composer, input, bar, send: Rect
        public let narrow, stacked: Bool
        public let workspaceToggle: Rect, workspaceItems: [Rect], document: Rect, selection: Rect
        public let tools: [Panel: Rect], context: [Rect], clearContext: Rect, attachments: [Rect], queued: [Rect]
        public let panel: Rect?, panelBody: Rect?, search: Rect?
    }
    public static func measuredHeight(width: Double, viewportWidth: Double, coarse: Bool = false) -> Double {
        guard width.isFinite, width >= 0, viewportWidth.isFinite, viewportWidth >= 0 else { return 0 }
        return viewportWidth < 768 ? 620 : 440
    }
    public func recommendedHeight(width: Double, viewportWidth: Double, coarse: Bool = false) -> Double {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, width <= 16384, viewportWidth >= 0 else { return 0 }
        let mainWidth = viewportWidth < 768 ? width : max(0, width - 256)
        let columns = max(1, Int(max(0, mainWidth - 24) / 170))
        let fileRows = Int(ceil(Double(files.count) / Double(columns)))
        let contextHeight =
            context.isEmpty
            ? 0 : Double(max(1, Int(ceil(Double(context.count) * 145 / max(1, mainWidth - 24))))) * (coarse ? 38 : 30)
        let workspaceExpanded =
            viewportWidth < 768 && (!items.isEmpty || !document.isEmpty) && (viewportWidth >= 640 || workspaceOpen)
        let workspaceHeight =
            workspaceExpanded
            ? 64 + Double(items.count) * 56
                + (document.isEmpty ? 0 : Double(Self.wrap(document, width: width - 40).count) * 20 + 28) : 0
        let base =
            workspaceExpanded
            ? 440 + workspaceHeight + 16
            : Self.measuredHeight(width: width, viewportWidth: viewportWidth, coarse: coarse)
        return base + Double(fileRows) * (coarse ? 42 : 34) + Double(queue.count) * (coarse ? 38 : 30) + contextHeight
    }
    public mutating func prepare(
        id: String = "ai.composer", in bounds: Rect, viewport: Rect, viewportWidth: Double? = nil, at time: Double,
        available: Bool = true, reducedMotion: Bool = false, coarse: Bool = false
    ) {
        guard accepts(time), Self.valid(bounds), Self.valid(viewport), bounds.width <= 16384, bounds.height <= 65536
        else { return }
        prefix = id
        let visible = available && bounds.clipped(to: viewport).height > 0 && bounds.clipped(to: viewport).width > 0
        advance(at: time, visible: visible, reducedMotion: reducedMotion, coarse: coarse)
        lastViewport = viewport
        if !visible {
            panel = nil
            panelSide = nil
            panelStarted = nil
            selectionText = ""
            hoveredID = nil
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
        }
        let vw = viewportWidth ?? viewport.width
        let narrow = vw < 640
        let stacked = vw < 768
        let workspacePresent = !items.isEmpty || !document.isEmpty
        let workspaceHeight: Double
        if !workspacePresent {
            workspaceHeight = 0
        } else if stacked {
            workspaceHeight =
                narrow && !workspaceOpen
                ? 44
                : min(
                    max(0, bounds.height - 200),
                    64 + Double(items.count) * 56
                        + (document.isEmpty ? 0 : Double(Self.wrap(document, width: bounds.width - 40).count) * 20 + 28)
                )
        } else {
            workspaceHeight = bounds.height
        }
        let workspaceWidth = workspacePresent ? (stacked ? bounds.width : min(240, max(0, bounds.width * 0.34))) : 0
        let workspace = Rect(bounds.x, bounds.y, workspaceWidth, workspaceHeight)
        let main = Rect(
            bounds.x + (workspacePresent && !stacked ? workspaceWidth + 16 : 0),
            bounds.y + (workspacePresent && stacked ? workspaceHeight + 16 : 0),
            max(0, bounds.width - (workspacePresent && !stacked ? workspaceWidth + 16 : 0)),
            max(0, bounds.height - (workspacePresent && stacked ? workspaceHeight + 16 : 0)))
        var itemFrames: [Rect] = []
        var wy = workspace.y + (narrow ? 46 : 64)
        if workspacePresent, !narrow || workspaceOpen {
            for _ in items {
                itemFrames.append(Rect(workspace.x + 12, wy, max(0, workspace.width - 24), 52))
                wy += 56
            }
        }
        let doc = Rect(
            workspace.x + 20, wy + 8, max(0, workspace.width - 40), max(0, workspace.y + workspace.height - wy - 20))
        let selection =
            selectionText.isEmpty
            ? Rect(0, 0, 0, 0)
            : Rect(
                doc.x + max(0, (doc.width - 110) / 2),
                min(viewport.y + viewport.height - 44, doc.y + min(doc.height, 40)), min(110, doc.width),
                coarse ? 40 : 30)
        let width = conversationStarted ? main.width : min(600, main.width)
        let x = main.x + (main.width - width) / 2
        let gap = coarse ? 6.0 : 5.0
        let chipHeight = coarse ? 32.0 : 24.0
        var chipX = x + 12
        var chipY = 0.0
        var chipRects: [Rect] = []
        for context in context {
            let w = min(max(0, width - 24), max(56, Self.textWidth(Self.short(context, limit: 38), size: 12) + 30))
            if chipX > x + 12, chipX + w > x + width - 12 {
                chipX = x + 12
                chipY += chipHeight + gap
            }
            chipRects.append(Rect(chipX, chipY, w, chipHeight))
            chipX += w + gap
        }
        let clearWidth = context.count > 1 ? min(45, max(0, width - 24)) : 0
        if clearWidth > 0, chipX + clearWidth > x + width - 12 {
            chipX = x + 12
            chipY += chipHeight + gap
        }
        let contextHeight = context.isEmpty ? 0 : chipY + chipHeight + 8
        let clearRelative = Rect(chipX, chipY, clearWidth, chipHeight)
        let fileRows =
            files.isEmpty ? 0 : Int(ceil(Double(files.count) / Double(max(1, Int(max(0, width - 24) / 170)))))
        let fileHeight = Double(fileRows) * (coarse ? 42 : 34)
        let lineCount = max(
            1,
            min(
                5,
                TextTypography.chunks(
                    draft.isEmpty ? " " : draft, width: max(1, width - 32), size: coarse ? 16 : 13, mono: false
                ).count))
        let inputHeight = max(42, Double(lineCount) * (coarse ? 24 : 20))
        let barHeight = coarse ? 40.0 : 32.0
        let composerHeight = 12 + contextHeight + fileHeight + inputHeight + 8 + barHeight + 10
        let queueHeight = Double(queue.count) * (coarse ? 38 : 30)
        let docked = main.y + max(0, main.height - composerHeight)
        let center = main.y + max(58, (main.height - composerHeight + 46) / 2)
        let glide = dockingStarted.map { min(1, max(0, (time - $0) / 0.4)) } ?? 1
        let p = 1 - pow(1 - glide, 3)
        let composerY = conversationStarted ? center + (docked - center) * p : center
        let composer = Rect(x, composerY, width, min(composerHeight, max(0, main.y + main.height - composerY)))
        let contextRects = chipRects.map { Rect($0.x, composerY + 12 + $0.y, $0.width, $0.height) }
        let clear = Rect(clearRelative.x, composerY + 12 + clearRelative.y, clearRelative.width, clearRelative.height)
        var attachmentRects: [Rect] = []
        var fx = x + 12
        var fy = composerY + 12 + contextHeight
        for _ in files {
            let w = min(164, max(0, width - 24))
            if fx > x + 12, fx + w > x + width - 12 {
                fx = x + 12
                fy += coarse ? 42 : 34
            }
            attachmentRects.append(Rect(fx, fy, w, coarse ? 36 : 28))
            fx += w + 6
        }
        let input = Rect(x + 16, composerY + 12 + contextHeight + fileHeight, max(0, width - 32), inputHeight)
        let bar = Rect(x + 10, input.y + input.height + 8, max(0, width - 20), barHeight)
        let send = Rect(bar.x + max(0, bar.width - barHeight), bar.y, barHeight, barHeight)
        retargetLabels(at: time, narrow: narrow)
        let toolsCount = connectors.isEmpty ? 3 : 4
        let extra = ([Panel.add, .mode, .connectors, .settings].filter { $0 != .connectors || !connectors.isEmpty })
            .reduce(0.0) { $0 + min(180, Self.textWidth(toolLabel($1), size: 12) + 6) * (labelValues[$1] ?? 0) }
        let room = max(0, bar.width - barHeight - Double(toolsCount) * barHeight - 8)
        let labelScale = extra > room ? room / max(1, extra) : 1
        var tools: [Panel: Rect] = [:]
        var tx = bar.x
        for tool in [Panel.add, .mode, .connectors, .settings] {
            if tool == .connectors, connectors.isEmpty { continue }
            let toolWidth =
                barHeight
                + (narrow
                    ? 0
                    : min(180, Self.textWidth(toolLabel(tool), size: 12) + 6) * (labelValues[tool] ?? 0) * labelScale)
            tools[tool] = Rect(tx, bar.y, toolWidth, barHeight)
            tx += toolWidth
        }
        let log = Rect(main.x, main.y, main.width, max(0, composerY - main.y - queueHeight - 12))
        var queued: [Rect] = []
        for index in queue.indices {
            queued.append(
                Rect(x, composerY - queueHeight - 8 + Double(index) * (coarse ? 38 : 30), width, coarse ? 34 : 26))
        }
        let hero = Rect(main.x, composerY - 78, main.width, 64)
        if live != nil {
            prepareLive(in: log)
        } else {
            prepareLog(in: log)
            logMaximum = max(0, (logRows.last.map { $0.frame.y + $0.frame.height + 8 } ?? 0) - log.height)
            logVertical = followLatest ? logMaximum : min(logMaximum, max(0, logVertical))
        }
        var panelRect: Rect?
        var panelBody: Rect?
        var search: Rect?
        if visible, let panel {
            preparePanelRows(width: narrow ? width : 300)
            let collapseProgress = advancedStarted.map { 1 - pow(1 - min(1, max(0, (time - $0) / 0.3)), 3) } ?? 1
            let presentedHeight =
                panel == .settings
                ? advancedFromHeight + (panelContentHeight - advancedFromHeight) * collapseProgress : panelContentHeight
            let anchor = tools[panel] ?? bar
            let w = narrow ? width : (panel == .add || panel == .mode ? 280 : 300)
            let h = min(440, min(viewport.height * 0.7, presentedHeight + (panel == .connectors ? 48 : 0) + 12))
            let placement = UIOverlayParts.Placement(
                anchor: narrow ? bar : anchor, width: w, height: max(40, h), viewport: viewport,
                side: panelSide ?? .top, align: .start, gap: 8, lock: panelSide != nil)
            panelSide = placement.side
            panelRect = placement.rect
            let base = placement.rect
            let rect = Rect(
                base.x, base.y + (panelSide == .top ? 6 : -6) * (1 - panelProgress), base.width, base.height)
            panelRect = rect
            search =
                panel == .connectors ? Rect(rect.x + 8, rect.y + 8, max(0, rect.width - 16), coarse ? 40 : 32) : nil
            let top = search.map { $0.y + $0.height + 6 } ?? rect.y + 6
            panelBody = Rect(rect.x + 6, top, max(0, rect.width - 12), max(0, rect.y + rect.height - 6 - top))
            panelMaximum = max(0, panelContentHeight - (panelBody?.height ?? 0))
            panelVertical = min(panelMaximum, max(0, panelVertical))
        } else {
            panelRows = []
            panelMaximum = 0
        }
        layout = .init(
            bounds: bounds, workspace: workspace, main: main, hero: hero, log: log, composer: composer, input: input,
            bar: bar, send: send, narrow: narrow, stacked: stacked,
            workspaceToggle: Rect(workspace.x, workspace.y, workspace.width, 44), workspaceItems: itemFrames,
            document: doc, selection: selection, tools: tools, context: contextRects, clearContext: clear,
            attachments: attachmentRects, queued: queued, panel: panelRect, panelBody: panelBody, search: search)
    }
    public mutating func advance(
        at time: Double, visible: Bool = true, reducedMotion: Bool = false, coarse: Bool = false,
        randomSample: () -> Double = { 0.5 }
    ) {
        guard accepts(time) else { return }
        let wasVisible = self.visible
        lastTime = time
        self.visible = visible
        self.reducedMotion = reducedMotion
        self.coarse = coarse
        if let deadline = noteDeadline, time >= deadline {
            note = ""
            noteDeadline = nil
        }
        if let deadline = copyDeadline, time >= deadline {
            if let id = copyMessageID { liveActions[id]?.copied = false }
            copyDeadline = nil
            copyMessageID = nil
        }
        if reducedMotion || !visible {
            dockingStarted = nil
            modeStarted = nil
            panelStarted = nil
            advancedStarted = nil
        } else {
            if let start = dockingStarted, time - start >= 0.4 { dockingStarted = nil }
            if let start = modeStarted, time - start >= 0.45 { modeStarted = nil }
            if let start = panelStarted, time - start >= 0.2 { panelStarted = nil }
            if let start = advancedStarted, time - start >= 0.3 { advancedStarted = nil }
        }
        for tool in Array(labelStarts.keys) {
            guard let start = labelStarts[tool] else { continue }
            let p = !visible || reducedMotion ? 1 : min(1, max(0, (time - start) / 0.3))
            let target = labelTargets[tool] == true ? 1.0 : 0.0
            let from = labelFrom[tool] ?? 0
            labelValues[tool] = from + (target - from) * (1 - pow(1 - p, 3))
            if p >= 1 { labelStarts[tool] = nil }
        }
        if let index = messages.firstIndex(where: { $0.phase == .streaming }) {
            if reducedMotion {
                finishMessage(index, at: time)
            } else if visible {
                if !wasVisible { streamNext = time + wordDelay }
                if let next = streamNext, time >= next {
                    streamNext = time + wordDelay
                    if randomSample() >= 0.2 {
                        messages[index].shownWords += 1
                        if messages[index].shownWords >= messages[index].text.components(separatedBy: " ").count {
                            finishMessage(index, at: time)
                        }
                    }
                }
            }
        }
    }
    @discardableResult public mutating func scroll(
        by delta: Double, horizontal dx: Double = 0, x: Double, y: Double, at time: Double
    ) -> ScrollResult {
        guard accepts(time), visible, delta.isFinite, dx.isFinite, x.isFinite, y.isFinite, let g = layout else {
            return .init(remainderVertical: delta.isFinite ? delta : 0, remainderHorizontal: dx.isFinite ? dx : 0)
        }
        tick(time)
        func contains(_ r: Rect) -> Bool { x >= r.x && x < r.x + r.width && y >= r.y && y < r.y + r.height }
        if let panel = g.panel, contains(panel) {
            let transfer = UIScrollTransfer(delta: delta, offset: panelVertical, maximum: panelMaximum)
            let consumed = delta - transfer.remainder
            panelVertical = transfer.offset
            return .init(consumedVertical: consumed, remainderVertical: transfer.remainder, remainderHorizontal: dx)
        }
        guard conversationStarted, contains(g.log) else {
            return .init(remainderVertical: delta, remainderHorizontal: dx)
        }
        if live != nil {
            let transfer = liveConversation.scroll(delta: delta)
            logVertical = transfer.offset
            followLatest = liveConversation.pinned
            return .init(
                consumedVertical: delta - transfer.remainder, remainderVertical: transfer.remainder,
                remainderHorizontal: dx)
        }
        let transfer = UIScrollTransfer(delta: delta, offset: logVertical, maximum: logMaximum)
        let consumed = delta - transfer.remainder
        logVertical = transfer.offset
        followLatest = logMaximum - logVertical < 24
        return .init(consumedVertical: consumed, remainderVertical: transfer.remainder, remainderHorizontal: dx)
    }
}

extension UIAgentComposer {
    mutating func retargetLabels(at time: Double, narrow: Bool) {
        for tool in [Panel.add, .mode, .connectors, .settings] {
            let target =
                !narrow
                && (panel == tool || focusedID == prefix + "." + tool.rawValue
                    || hoveredID == prefix + "." + tool.rawValue)
            guard labelTargets[tool] != target else { continue }
            labelTargets[tool] = target
            let from = labelValues[tool] ?? 0
            labelFrom[tool] = from
            if visible && !reducedMotion && abs(from - (target ? 1 : 0)) > 0.0001 {
                labelStarts[tool] = time
            } else {
                labelValues[tool] = target ? 1 : 0
                labelStarts[tool] = nil
            }
        }
    }
    struct LogRow: Sendable {
        let id: UInt64, frame: Rect, lines, metadata, actionLines: [String], approvalTop: Double, height: Double
    }
    struct PanelRow: Sendable { let id, title, subtitle: String, kind: RowKind, top, height: Double, checked: Bool }
    enum RowKind: Sendable {
        case action, radio, toggle, heading
        case steps([String], String)
        case temperature
    }
    static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy { $0.isFinite } && r.width >= 0
            && r.height >= 0
    }
    static func textWidth(_ text: String, size: Double = 13) -> Double { UIToolbarDrawing.width(text, size: size) }
    static func short(_ text: String, limit: Int) -> String {
        text.count > limit ? String(text.prefix(max(0, limit - 2))) + "…" : text
    }
    static func wrap(_ text: String, width: Double, size: Double = 13) -> [String] {
        TextTypography.chunks(text, width: max(1, width), size: size, mono: false).map(\.text)
    }
    mutating func prepareLog(in rect: Rect) {
        var rows: [LogRow] = []
        var y = 4.0
        for message in messages {
            let w = max(0, rect.width * 0.82)
            let lines = Self.wrap(message.error ?? message.shownText, width: w - 24)
            let metadata =
                message.isUser
                ? message.draft.context + message.draft.files.map(\.name) : [message.model, message.mode.label]
            let metaHeight =
                metadata.isEmpty
                ? 0
                : Double(
                    max(
                        1,
                        Int(
                            ceil(Double(metadata.reduce(0) { $0 + Int(Self.textWidth($1, size: 11)) + 20 }) / max(1, w))
                        ))) * 24
            var actionLines: [String] = []
            if let action = message.action, message.phase == .approval {
                actionLines =
                    [action.tool] + Self.wrap(action.summary, width: w - 24)
                    + action.recipients.flatMap { Self.wrap($0, width: w - 24, size: 12) }
                    + action.args.keys.sorted().flatMap {
                        Self.wrap($0 + ": " + (action.args[$0]?.display() ?? ""), width: w - 24, size: 12)
                    }
            }
            let textHeight =
                message.phase == .waiting
                ? 24 : max(message.phase == .error ? 42 : 20, Double(max(1, lines.count)) * 20)
            let approvalTop = metaHeight + textHeight + 12
            let actionHeight = actionLines.isEmpty ? 0 : Double(actionLines.count) * 19 + 64
            let outcomeHeight = message.approval.map { Double(Self.wrap($0.text, width: w - 24).count) * 20 + 20 } ?? 0
            let h =
                metaHeight + textHeight + (message.isUser ? 16 : 0) + actionHeight + outcomeHeight
                + (message.phase == .error ? 36 : 0) + 12
            rows.append(
                .init(
                    id: message.id, frame: Rect(message.isUser ? rect.width - w : 0, y, w, h), lines: lines,
                    metadata: metadata, actionLines: actionLines, approvalTop: approvalTop, height: actionHeight))
            y += h + 12
        }
        logRows = rows
    }
    mutating func preparePanelRows(width: Double) {
        var rows: [PanelRow] = []
        var top = 0.0
        func add(
            _ id: String, _ title: String, _ subtitle: String = "", kind: RowKind = .action, checked: Bool = false,
            height: Double? = nil
        ) {
            let h = height ?? (subtitle.isEmpty ? (coarse ? 44 : 36) : (coarse ? 68 : 60))
            rows.append(
                .init(
                    id: prefix + "." + id, title: title, subtitle: subtitle, kind: kind, top: top, height: h,
                    checked: checked))
            top += h
        }
        switch panel {
        case .add:
            add("upload", "Upload files", "From your computer")
            add("photos", "Add photos", "Images and screenshots")
            for (i, sample) in samples.enumerated() { add("sample.\(i)", sample.title, sample.description) }
        case .mode:
            for (i, mode) in modes.enumerated() {
                let lines = Self.wrap(mode.description, width: width - 64, size: 11)
                add(
                    "modeChoice.\(i)", mode.label, mode.description, kind: .radio, checked: mode.id == modeID,
                    height: Double(max(2, lines.count)) * 16 + 30)
            }
        case .connectors:
            for connector in shownConnectors {
                if let i = connectors.firstIndex(where: { $0.name == connector.name }) {
                    add(
                        "connector.\(i)", connector.name, connector.description, kind: .toggle, checked: connector.on,
                        height: coarse ? 58 : 50)
                }
            }
            if shownConnectors.isEmpty { add("empty", "No connectors match", kind: .heading) }
            add(
                "connectorCount", "\(connectors.filter(\.on).count) of \(connectors.count) on", kind: .heading,
                height: 28)
            if canAddConnector { add("addConnector", "+ Add connector") }
        case .settings:
            add("models", "Model: \(settings.model)", model.vendor)
            if settingsModelsOpen {
                for (i, m) in models.enumerated() {
                    add(
                        "modelChoice.\(i)", m.name, m.vendor, kind: .radio, checked: m.name == settings.model,
                        height: 44)
                }
            }
            add("speed", "Speed", kind: .steps(model.speeds, settings.speed), height: model.speeds.count > 1 ? 70 : 56)
            add(
                "effort", "Effort", kind: .steps(model.efforts, settings.effort),
                height: model.efforts.count > 1 ? 70 : 56)
            add("vendor", "\(model.vendor) options for \(model.name)", kind: .heading, height: 28)
            if !connectors.isEmpty {
                add("manageConnectors", "Tools: \(connectors.filter(\.on).count) connected · Manage")
            }
            add("advanced", "Advanced settings" + (advanced ? " ▴" : " ▾"))
            if advanced {
                add("temperature", "Creativity", kind: .temperature, height: 76)
                add(
                    "memory", "Use memory", "Remember preferences across chats", kind: .toggle, checked: settings.memory
                )
                add("cites", "Show citations", "Link claims to sources", kind: .toggle, checked: settings.cites)
                add("web", "Web search", "Search when it helps", kind: .toggle, checked: settings.web)
            }
        case nil: break
        }
        panelRows = rows
        panelContentHeight = top
    }
}
