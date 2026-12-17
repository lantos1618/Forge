import Foundation

/// Shared native renderers for generated AssistantChat parts. Each rich part
/// keeps its own interactive state; changing an answer version remounts it.
public struct UIAssistantChatRichContent: Sendable {
    public struct Approval: Sendable {
        public var body = UIAssistantChat.demoResponse("draft").versions[0], phase = "ask", deadline: Double?
    }
    public private(set) var checks: [Int: Set<Int>] = [:], chartSelection: [Int: Int] = [:],
        approvals: [Int: Approval] = [:], codes: [Int: UICodeTabs] = [:],
        code = UICodeTabs(tabs: [.init(label: "retry.js", code: UIAssistantChat.demoRetry, language: .ts)])
    private(set) var lastTime = 0.0, revision: UInt64 = 0
    public var nextDeadline: Double? {
        [approvals.values.compactMap(\.deadline).min(), codes.values.compactMap(\.nextDeadline).min()].compactMap { $0 }
            .min()
    }
    public var isAnimating: Bool {
        visible && !reduced
            && (!bursts.isEmpty || !countAt.isEmpty || !sentAt.isEmpty || codes.values.contains { $0.isAnimating })
    }
    private struct ApprovalMetrics: Sendable { let width: Double, body: String, lines: [String] }
    private struct Height: Sendable { let part: UIAssistantChat.RichPart, width: Double, body: String, height: Double }
    private var codeWidths: [Int: Double] = [:]
    private var approvalMetrics: [Int: ApprovalMetrics] = [:], heightMetrics: [Int: Height] = [:],
        checkLines: [[String]] = [], preparedWidth = -1.0
    private static let mrrSamples = UIStackedAreaChart.monotone(UIAssistantChat.demoMRR, perSegment: 12)
    private static let tableModel = UIDataGrid(
        columns: [
            .init(key: "company", label: "Company", editable: false),
            .init(key: "plan", label: "Plan", editable: false),
            .init(key: "status", label: "Status", editable: false, presentation: .statusBadge),
            .init(key: "mrr", label: "MRR", kind: .number, editable: false, format: .currency("€")),
        ], rows: UIAssistantChat.demoCustomers)
    private var countAt: [Int: Double] = [:], sentAt: [Int: Double] = [:]
    private var visible = false, reduced = false, bursts: [Int: Double] = [:], runs: [Int: Int] = [:]
    public init() {}
    public mutating func prepare(
        turns: [UIAssistantChat.Turn], width: Double, at now: Double, visible: Bool, reducedMotion: Bool
    ) {
        guard now.isFinite, now >= lastTime, width.isFinite, width >= 0, width <= 16384 else { return }
        let ids = Set(turns.map(\.id))
        checks = checks.filter { ids.contains($0.key) }
        chartSelection = chartSelection.filter { ids.contains($0.key) }
        approvals = approvals.filter { ids.contains($0.key) }
        codes = codes.filter { ids.contains($0.key) }
        codeWidths = codeWidths.filter { ids.contains($0.key) }
        runs = runs.filter { ids.contains($0.key) }
        heightMetrics = heightMetrics.filter { ids.contains($0.key) }
        approvalMetrics = approvalMetrics.filter { ids.contains($0.key) }
        lastTime = now
        self.visible = visible
        reduced = reducedMotion
        if preparedWidth != width {
            preparedWidth = width
            code.prepare(width: min(560, width), at: now)
            let labels = ["Legal sign-off on new terms", "Safari payment bug", "Final hero images"]
            checkLines = labels.map {
                TextTypography.chunks($0, width: max(1, width - 160), size: 12, mono: false).map(\.text)
            }
        }
        code.advance(at: now, visible: false, reducedMotion: reducedMotion)
        for turn in turns {
            if let run = runs[turn.id], run != turn.run {
                checks[turn.id] = nil
                chartSelection[turn.id] = nil
                approvals[turn.id] = nil
                codes[turn.id] = nil
                codeWidths[turn.id] = nil
                bursts[turn.id] = nil
                revision &+= 1
            }
            runs[turn.id] = turn.run
            if turn.script.part == .code, turn.phase == .done, !turn.stopped {
                var value = codes[turn.id] ?? code
                if codeWidths[turn.id] != width {
                    value.prepare(width: min(560, width), at: now)
                    codeWidths[turn.id] = width
                }
                value.advance(at: now, visible: visible, reducedMotion: reducedMotion)
                codes[turn.id] = value
            }
            if var a = approvals[turn.id], let deadline = a.deadline, now >= deadline {
                a.phase = "sent"
                a.deadline = nil
                if visible && !reducedMotion { sentAt[turn.id] = now }
                approvals[turn.id] = a
                revision &+= 1
            }
        }
        bursts = bursts.filter { now - $0.value < 1.2 && visible && !reducedMotion }
        countAt = countAt.filter { now - $0.value < 0.3 && visible && !reducedMotion }
        sentAt = sentAt.filter { now - $0.value < 0.35 && visible && !reducedMotion }
    }
    @discardableResult public mutating func selectChart(_ index: Int, turn: Int) -> Bool {
        guard UIAssistantChat.demoMRR.indices.contains(index) else { return false }
        if chartSelection[turn] != index {
            chartSelection[turn] = index
            revision &+= 1
        }
        return true
    }
    @discardableResult public mutating func toggle(_ index: Int, turn: Int) -> Bool {
        guard (0..<3).contains(index) else { return false }
        var set = checks[turn] ?? []
        if set.contains(index) { set.remove(index) } else { set.insert(index) }
        checks[turn] = set
        revision &+= 1
        if visible && !reduced { countAt[turn] = lastTime }
        if set.count == 3, visible, !reduced { bursts[turn] = lastTime }
        return true
    }
    @discardableResult public mutating func approval(_ action: String, turn: Int) -> Bool {
        var a = approvals[turn] ?? Approval()
        switch action {
        case "edit":
            guard a.phase == "ask" || a.phase == "edit" else { return false }
            a.phase = a.phase == "ask" ? "edit" : "ask"
        case "send":
            guard a.phase == "ask" || a.phase == "edit" else { return false }
            a.phase = "sending"
            a.deadline = lastTime + 0.9
        case "deny":
            guard a.phase == "ask" || a.phase == "edit" else { return false }
            a.phase = "declined"
        case "undo":
            guard a.phase == "sent" else { return false }
            a.phase = "unsent"
        default: return false
        }
        approvals[turn] = a
        revision &+= 1
        return true
    }
    public mutating func requestCodeCopy(turn: Int, at now: Double) -> UICodeTabs.CopyRequest? {
        guard var value = codes[turn] else { return nil }
        let request = value.requestCopy(at: now)
        _ = value.drainEffects()
        codes[turn] = value
        return request
    }
    public mutating func acknowledgeCodeCopy(_ generation: UInt64, turn: Int, success: Bool, at now: Double) {
        guard var value = codes[turn] else { return }
        value.acknowledgeCopy(generation, success: success, at: now)
        _ = value.drainEffects()
        codes[turn] = value
        revision &+= 1
    }
    public mutating func scrollCode(turn: Int, dx: Double, dy: Double, in rect: Rect) -> UICodeTabs.ScrollResult {
        var value = codes[turn] ?? code
        let result = value.scrollCode(dx: dx, dy: dy, in: rect)
        codes[turn] = value
        if result.changed { revision &+= 1 }
        return result
    }
    public mutating func updateDraft(_ text: String, turn: Int) {
        var a = approvals[turn] ?? Approval()
        guard a.phase == "edit" else { return }
        let next = String(text.prefix(65536))
        guard next != a.body else { return }
        a.body = next
        approvals[turn] = a
        revision &+= 1
    }
    public mutating func measureHeight(_ part: UIAssistantChat.RichPart, width: Double, turn: Int) -> Double {
        let body = (approvals[turn] ?? Approval()).body
        if let p = heightMetrics[turn], p.part == part, p.width == width, p.body == body { return p.height }
        if part == .approval {
            approvalMetrics[turn] = .init(
                width: width, body: body,
                lines: TextTypography.chunks(body, width: max(1, width - 48), size: 13, mono: false).map(\.text))
        }
        let h = height(part, width: width, turn: turn)
        heightMetrics[turn] = .init(part: part, width: width, body: body, height: h)
        return h
    }
    public func height(_ part: UIAssistantChat.RichPart, width: Double, turn: Int) -> Double {
        switch part {
        case .chart: return 214
        case .table: return 270
        case .code: return min(310, code.preferredHeight)
        case .sources: return width < 400 ? 132 : 58
        case .checklist: return width < 420 ? 212 : 176
        case .approval:
            let a = approvals[turn] ?? Approval()
            return 64
                + max(
                    70,
                    Double(TextTypography.chunks(a.body, width: max(1, width - 48), size: 13, mono: false).count) * 19.5
                        + 20) + 44
        }
    }
    public func draftRect(in rect: Rect) -> Rect {
        Rect(rect.x + 24, rect.y + 49, max(0, rect.width - 48), max(30, rect.height - 108))
    }
    public func draw<L: ControlDrawing>(
        _ part: UIAssistantChat.RichPart, turn: Int, in r: Rect, id: String, focused: String? = nil,
        hovered: String? = nil, nativeInputs: Set<String> = [], into list: inout L
    ) {
        guard r.width > 0, r.height > 0 else { return }
        let start = list.hits.count
        if part == .code {
            (codes[turn] ?? code).draw(id: id + ".code", in: r, focused: focused, hovered: hovered, into: &list)
            for i in list.hits.indices where i >= start && !list.hits[i].value.hasSuffix(".copy") {
                list.hits[i].accessibility.only = true
            }
            return
        }
        list.commands.append(.rounded(r, 8, .panel))
        list.commands.append(.roundedStroke(r.inset(0.5), 8, 1, .line))
        switch part {
        case .chart:
            list.text("MRR", r.x + 12, r.y + 12, 38, size: 13)
            list.text("Jan – Nov 2026", r.x + 54, r.y + 13, max(0, r.width - 130), size: 12, ink: .muted)
            UIControls.badge("+38%", tone: .success, in: Rect(r.x + r.width - 64, r.y + 10, 52, 20), into: &list)
            let plot = Rect(r.x + 52, r.y + 46, max(0, r.width - 65), 130)
            for n in 0...2 {
                let y = plot.y + Double(n) * plot.height / 2
                list.commands.append(.line(plot.x, y, plot.x + plot.width, y, 0.5, .line))
                list.commands.append(
                    .rightText(
                        Rect(r.x + 3, y - 6, 43, 14),
                        "€" + String(format: "%.1f", (42000 - Double(n) * 7000) / 1000) + "k", 10, .muted, false))
            }
            let values = Self.mrrSamples
            let points = values.enumerated().map {
                UIChartVertex(
                    plot.x + Double($0.offset) / Double(max(1, values.count - 1)) * plot.width,
                    plot.y + (1 - (($0.element - 28000) / 14000)) * plot.height)
            }
            list.commands.append(.clip(plot))
            for (a, b) in zip(points, points.dropFirst()) {
                list.commands.append(
                    .triangle(a.x, a.y, a.x, plot.y + plot.height, b.x, plot.y + plot.height, .accent.opacity(0.15)))
                list.commands.append(.triangle(a.x, a.y, b.x, plot.y + plot.height, b.x, b.y, .accent.opacity(0.15)))
                list.commands.append(.line(a.x, a.y, b.x, b.y, 1.6, .accent))
            }
            list.commands.append(.unclip)
            for i in [0, 2, 4, 6, 8, 10] {
                list.commands.append(
                    .centerText(
                        Rect(plot.x + Double(i) / 10 * plot.width - 14, plot.y + plot.height + 8, 28, 14),
                        UIAssistantChat.demoMonths[i], 10, .muted, false))
            }
            for i in 0..<11 {
                let x = plot.x + Double(i) / 10 * plot.width
                let w = plot.width / 10
                let rect = Rect(x - w / 2, plot.y, w, plot.height).clipped(to: plot)
                let hit = ControlRegion<L.Action>(
                    rect, .choose, id + ".chart.\(i)",
                    accessibility: .init(
                        label: UIAssistantChat.demoMonths[i] + ", MRR €"
                            + String(format: "%.1f", UIAssistantChat.demoMRR[i] / 1000) + "k", role: .button,
                        hidden: true))
                list.hits.append(hit)
            }
            if let i = chartSelection[turn] {
                let x = plot.x + Double(i) / 10 * plot.width
                let y = plot.y + (1 - ((UIAssistantChat.demoMRR[i] - 28000) / 14000)) * plot.height
                list.commands.append(.line(x, plot.y, x, plot.y + plot.height, 1, .muted))
                list.commands.append(.ellipse(Rect(x - 3, y - 3, 6, 6), .accent))
                let tip = Rect(
                    min(max(plot.x, x - 60), max(plot.x, plot.x + plot.width - 120)), plot.y + 4, min(120, plot.width),
                    30)
                list.commands.append(.rounded(tip, 6, .raised))
                list.commands.append(
                    .centerText(
                        tip,
                        UIAssistantChat.demoMonths[i] + " · €"
                            + String(format: "%.1f", UIAssistantChat.demoMRR[i] / 1000) + "k", 11, .text, false))
            }
        case .table:
            let columns = [
                UIDataGrid.Column(key: "company", label: "Company", editable: false),
                .init(key: "plan", label: "Plan", editable: false),
                .init(key: "status", label: "Status", editable: false, presentation: .statusBadge),
                .init(key: "mrr", label: "MRR", kind: .number, editable: false, format: .currency("€")),
            ]
            let grid = Self.tableModel
            let weights = [0.32, 0.24, 0.22, 0.22]
            let inner = max(0, r.width - 24)
            var x = r.x + 12
            for (i, c) in columns.enumerated() {
                let w = inner * weights[i]
                list.text(c.label, x + 4, r.y + 12, max(0, w - 8), size: 11, ink: .muted)
                x += w
            }
            for (i, row) in grid.rows.enumerated() {
                let y = r.y + 38 + Double(i) * 36
                list.commands.append(.line(r.x + 12, y - 5, r.x + r.width - 12, y - 5, 0.5, .line))
                x = r.x + 12
                for (j, c) in columns.enumerated() {
                    let w = inner * weights[j]
                    let text = grid.cellText(row, c)
                    if j == 2 {
                        UIControls.badge(
                            text, tone: text == "Active" ? .success : .information,
                            in: Rect(x + 2, y, min(58, max(0, w - 4)), 20), into: &list)
                    } else if j == 3 {
                        list.commands.append(.rightText(Rect(x + 3, y + 3, max(0, w - 6), 20), text, 12, .text, false))
                    } else {
                        list.text(text, x + 4, y + 3, max(0, w - 8), size: 12)
                    }
                    x += w
                }
            }
            UIControls.button(
                "Open in data grid →", in: Rect(r.x + 12, r.y + r.height - 40, min(180, r.width - 24), 30),
                variant: .ghost, action: .choose, value: id + ".data", into: &list)
        case .sources:
            let stacked = r.width < 400
            let gap = 8.0
            let w = stacked ? r.width - 24 : (r.width - 40) / 3
            for (i, source) in UIAssistantChat.demoSources.enumerated() {
                let rect = Rect(
                    r.x + 12 + (stacked ? 0 : Double(i) * (w + gap)), r.y + 10 + (stacked ? Double(i) * 40 : 0), w, 36)
                list.commands.append(.rounded(rect, 6, .raised))
                list.commands.append(.rounded(Rect(rect.x + 6, rect.y + 8, 20, 20), 4, source.color.opacity(0.14)))
                list.commands.append(
                    .centerText(
                        Rect(rect.x + 6, rect.y + 8, 20, 20), String(source.title.prefix(1)), 11, source.color, false))
                list.text(source.title, rect.x + 32, rect.y + 2, max(0, w - 36), size: 12)
                list.text(source.domainLabel, rect.x + 32, rect.y + 18, max(0, w - 36), size: 10, ink: .muted)
                let hit = ControlRegion<L.Action>(
                    rect, .choose, id + ".source.\(i)",
                    accessibility: .init(label: source.title + ", " + source.domainLabel, role: .staticText, only: true)
                )
                list.hits.append(hit)
            }
        case .checklist:
            let done = checks[turn] ?? []
            let labels = ["Legal sign-off on new terms", "Safari payment bug", "Final hero images"]
            let notes = ["Critical path", "In review", "Due Wed"]
            let tones: [UIControls.Tone] = [.danger, .warning, .information]
            let row = (r.height - 44) / 3
            list.text("Blocking launch", r.x + 12, r.y + 12, min(120, r.width - 24), size: 13)
            let countProgress = countAt[turn].map { UIFeedbackCurve.easeOut.value((lastTime - $0) / 0.3) } ?? 1
            list.text(
                done.count == 3 ? "All clear" : "\(3-done.count) open", r.x + 142, r.y + 13 - 3 * (1 - countProgress),
                max(0, r.width - 154), size: 12, ink: .muted.opacity(countProgress))
            for i in 0..<3 {
                let y = r.y + 44 + Double(i) * row
                list.commands.append(.line(r.x + 12, y, r.x + r.width - 12, y, 0.5, .line))
                let target = Rect(r.x + 12, y + 3, max(0, r.width - 24), row - 6)
                let box = Rect(target.x, target.y + 7, 16, 16)
                list.commands.append(.rounded(box, 4, done.contains(i) ? .text : .panel))
                list.commands.append(.roundedStroke(box, 4, 1, .line))
                if done.contains(i) { list.commands.append(.icon(box.inset(3), .check, .onPrimary)) }
                let width = max(1, r.width - 160)
                let lines = checkLines.indices.contains(i) ? checkLines[i] : [labels[i]]
                for (j, line) in lines.enumerated() {
                    list.text(
                        line, target.x + 24, target.y + 7 + Double(j) * 16, width, size: 12,
                        ink: done.contains(i) ? .muted : .text)
                }
                UIControls.badge(
                    notes[i], tone: tones[i], in: Rect(r.x + r.width - 109, target.y + 7, 97, 20), into: &list)
                var hit = ControlRegion<L.Action>(
                    target, .choose, id + ".check.\(i)",
                    accessibility: .init(label: labels[i] + ", " + notes[i], role: .checkbox, checked: done.contains(i))
                )
                hit.keyboardID = hit.value
                list.hits.append(hit)
            }
            if let at = bursts[turn] {
                let t = max(0, lastTime - at)
                for i in 0..<90 {
                    let angle = Double(i) * 2.3999632297
                    let speed = 32 + Double(i % 11) * 5
                    let x = r.x + r.width / 2 + cos(angle) * speed * t
                    let y = r.y + 20 + sin(angle) * speed * t + 85 * t * t
                    let ink: [Ink] = [.accent, .success, .warning, .syntaxNumber]
                    list.commands.append(.rounded(Rect(x, y, 3, 4), 1, ink[i % 4].opacity(max(0, 1 - t / 1.2))))
                }
            }
        case .approval:
            let a = approvals[turn] ?? Approval()
            list.text("Send to Sam?", r.x + 12, r.y + 12, min(120, r.width - 24), size: 13)
            list.text("Email · sam@quill.io", r.x + 12, r.y + 29, max(0, r.width - 24), size: 11, ink: .muted)
            UIControls.badge("demo", in: Rect(r.x + r.width - 55, r.y + 10, 43, 20), into: &list)
            let field = draftRect(in: r)
            let editorID = id + ".draft"
            list.commands.append(.rounded(field.inset(-10), 6, .raised))
            if a.phase != "edit" || !nativeInputs.contains(editorID) {
                let lines = approvalMetrics[turn]?.lines ?? [a.body]
                for (i, line) in lines.enumerated() {
                    list.text(line, field.x, field.y + Double(i) * 19.5, field.width, size: 13)
                }
            }
            if a.phase == "edit" {
                list.hits.append(ControlRegion(field, .choose, editorID, accessibility: .init(label: "Edit message")))
                UIControls.focus(field.inset(-3), state: .focused, into: &list)
            }
            let y = r.y + r.height - 40
            if a.phase == "ask" || a.phase == "edit" {
                let width = min(84, max(0, (r.width - 36) / 3))
                for (i, action) in ["edit", "deny", "send"].enumerated() {
                    let title =
                        action == "edit"
                        ? (a.phase == "edit" ? UIStrings.Action.done : "Edit")
                        : (action == "deny" ? "Don’t send" : UIStrings.Action.send)
                    UIControls.button(
                        title, in: Rect(r.x + r.width - 12 - Double(3 - i) * (width + 6), y, width, 30),
                        variant: action == "send" ? .primary : (action == "edit" ? .ghost : .secondary),
                        action: .choose, value: id + ".approval." + action, into: &list)
                }
            } else {
                let text =
                    a.phase == "sending"
                    ? UIStrings.Status.sending
                    : (a.phase == "sent"
                        ? "Sent · demo"
                        : (a.phase == "unsent" ? "Unsent. Nothing left your outbox." : "Not sent. The draft is saved."))
                if a.phase == "sent" {
                    let p = sentAt[turn].map { UIFeedbackCurve.pop.value((lastTime - $0) / 0.35) } ?? 1
                    let scale = 0.6 + 0.4 * p
                    UIControls.badge(
                        "✓ Sent", tone: .success, in: Rect(r.x + 12, y + 4 + 11 * (1 - scale), 70 * scale, 22 * scale),
                        into: &list)
                } else {
                    list.text(text, r.x + 12, y + 8, max(0, r.width - 24), size: 12, ink: .muted)
                }
                if a.phase == "sent" {
                    UIControls.button(
                        UIStrings.Action.undo, in: Rect(r.x + r.width - 72, y, 60, 30), variant: .ghost,
                        action: .choose, value: id + ".approval.undo", into: &list)
                }
            }
        case .code: break
        }
        for i in list.hits.indices where i >= start { list.hits[i].rect = list.hits[i].rect.clipped(to: r) }
    }
}
