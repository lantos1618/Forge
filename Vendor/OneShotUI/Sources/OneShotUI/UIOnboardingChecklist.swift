import Foundation

/// Source-compatible done-ID ownership: unknown IDs and duplicate IDs in value
/// survive; removing an ID removes every occurrence, and duplicate tasks each
/// contribute to the displayed completed count.
public struct UIOnboardingChecklist: Sendable {
    public struct Task: Sendable, Equatable {
        public let id, label: String, estimate: String?
        public init(_ id: String, _ label: String, estimate: String? = nil) {
            self.id = id
            self.label = label
            self.estimate = estimate
        }
    }
    public enum Effect: Sendable, Equatable {
        case change([String])
        case complete
    }
    public private(set) var tasks: [Task], title: String
    private(set) var controlledValue: [String]?
    private var inner: [String]
    public var done: [String] { controlledValue ?? inner }
    public private(set) var completedCount = 0, percentage = 0, all = false, progress = 0.0
    public private(set) var contentHeight = 0.0
    private(set) var metricRevision = 0, lastTime = 0.0
    public var height: Double { contentHeight }
    private(set) var countText: String
    public var statusText: String { all ? "All done. Nice work! 🎉" : countText }
    private(set) var displayedStatus: String
    public var ringProgress: Double {
        guard let at = ringAt else { return progress }
        return ringFrom + (progress - ringFrom)
            * UIProfileChecklistMetrics.sample(UIProfileChecklistMetrics.ring, (lastTime - at) / 0.55)
    }
    public var ringScale: Double {
        completionAt.map {
            0.85 + 0.15 * UIProfileChecklistMetrics.sample(UIProfileChecklistMetrics.completion, (lastTime - $0) / 0.5)
        } ?? 1
    }
    public var statusOpacity: Double {
        guard let at = statusAt else { return 1 }
        let p = UIProfileChecklistMetrics.sample(UIProfileChecklistMetrics.easeOut, (lastTime - at) / 0.15)
        return statusPhase == .exiting ? statusFromOpacity * (1 - p) : statusFromOpacity + (1 - statusFromOpacity) * p
    }
    public var statusY: Double {
        guard !reducedMotion, let at = statusAt else { return 0 }
        let p = UIProfileChecklistMetrics.sample(UIProfileChecklistMetrics.easeOut, (lastTime - at) / 0.15)
        return statusPhase == .exiting ? statusFromY + (-3 - statusFromY) * p : statusFromY * (1 - p)
    }
    public var isAnimating: Bool {
        visible
            && (roller.isAnimating || ringAt != nil || completionAt != nil || statusAt != nil || !checkboxAt.isEmpty
                || confettiAt != nil)
    }
    public var nextDeadline: Double? { nil }
    private enum StatusPhase: Sendable { case exiting, entering }
    private var statusPhase: StatusPhase = .entering, statusFromOpacity = 1.0, statusFromY = 0.0
    private var visible = false, reducedMotion = false, coarse = false, displayedAll = false, hasPresented = false
    private var roller: UIAnimatedNumber, ringFrom = 0.0, ringAt: Double?, completionAt: Double?, statusAt: Double?,
        confettiAt: Double?, confettiSeed: UInt64 = 0
    private var checkboxAt: [String: Double] = [:], effects: [Effect] = [], confettiCommands: [DrawCommand] = []
    private var preparedWidth = -1.0, rows: [Row] = [], titleLines: [String] = [], headerHeight = 56.0,
        confettiTime: Double?
    private var preparedRingOrigin: UIChartVertex?, preparedBurstViewport: Rect?, burstOrigin: UIChartVertex?,
        burstViewport: Rect?
    private struct Row: Sendable {
        let task: Task, frame: Rect, lines: [String], lineWidths: [Double], estimateWidth: Double
    }
    public init(tasks: [Task], value: [String]? = nil, defaultValue: [String] = [], title: String = "Get set up") {
        self.tasks = tasks
        self.title = title
        controlledValue = value
        inner = defaultValue
        let done = value ?? defaultValue
        let n = tasks.filter { done.contains($0.id) }.count
        let p = tasks.isEmpty ? 0 : Double(n) / Double(tasks.count)
        countText = "\(n) of \(tasks.count) complete"
        displayedStatus = n == tasks.count && n > 0 ? "All done. Nice work! 🎉" : countText
        completedCount = n
        progress = p
        percentage = Int((p * 100).rounded())
        all = n == tasks.count && n > 0
        displayedAll = all
        roller = UIAnimatedNumber("\(percentage)%")
        ringFrom = p
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    /// External controlled changes update presentation only; completion belongs
    /// exclusively to the user's toggle proposal, even if the parent rejects it.
    public mutating func synchronize(value: [String]?, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let before = done
        controlledValue = value
        refresh(previous: before, at: now)
    }
    public mutating func configure(tasks: [Task], title: String? = nil, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let before = done
        self.tasks = tasks
        if let title { self.title = title }
        preparedWidth = -1
        refresh(previous: before, at: now)
    }
    @discardableResult public mutating func toggle(_ id: String, at now: Double) -> Bool {
        guard accepts(now), tasks.contains(where: { $0.id == id }) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let before = done
        let next = before.contains(id) ? before.filter { $0 != id } : before + [id]
        if controlledValue == nil {
            inner = next
            refresh(previous: before, at: now)
        }
        effects.append(.change(next))
        if tasks.allSatisfy({ next.contains($0.id) }) {
            effects.append(.complete)
            if visible && !reducedMotion, let origin = preparedRingOrigin, let viewport = preparedBurstViewport {
                // The source captures the ring's client rect at the click,
                // then its fixed canvas owns that origin and viewport.
                burstOrigin = origin
                burstViewport = viewport
                confettiAt = now
                confettiSeed &+= 1
                confettiTime = nil
                confettiCommands = []
            }
        }
        return true
    }
    @discardableResult public mutating func key(_ key: String, id: String, at now: Double) -> Bool {
        guard key == .space || key == .enter else { return false }
        return toggle(id, at: now)
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    private mutating func refresh(previous: [String], at now: Double) {
        let oldRing = ringProgress
        let wasAll = all
        let oldProgress = progress
        let oldOpacity = statusOpacity
        let oldY = statusY
        completedCount = tasks.filter { done.contains($0.id) }.count
        progress = tasks.isEmpty ? 0 : Double(completedCount) / Double(tasks.count)
        percentage = Int((progress * 100).rounded())
        all = completedCount == tasks.count && completedCount > 0
        countText = "\(completedCount) of \(tasks.count) complete"
        roller.setText("\(percentage)%", at: now)
        if progress != oldProgress {
            ringFrom = oldRing
            ringAt = visible && !reducedMotion ? now : nil
        }
        if wasAll != all {
            if !visible {
                statusAt = nil
                displayedAll = all
                displayedStatus = statusText
            } else if displayedAll == all {
                // AnimatePresence reuses a returning key. Keep the text that
                // was actually painted and reverse from its current frame.
                displayedStatus = statusText
                statusPhase = .entering
                statusAt = now
                statusFromOpacity = oldOpacity
                statusFromY = oldY
            } else if statusAt == nil || statusPhase == .entering {
                statusPhase = .exiting
                statusAt = now
                statusFromOpacity = oldOpacity
                statusFromY = oldY
            }
            completionAt = all && visible && !reducedMotion ? now : nil
        } else if displayedAll == all {
            displayedStatus = statusText
        }
        let changed = tasks.filter { previous.contains($0.id) != done.contains($0.id) }
        if !changed.isEmpty { preparedWidth = -1 }
        if visible && !reducedMotion { for task in changed { checkboxAt[task.id] = now } }
    }
    @discardableResult public mutating func measure(width: Double, coarse: Bool = false) -> Double {
        guard width.isFinite, width >= 0 else { return contentHeight }
        guard width != preparedWidth || self.coarse != coarse else { return contentHeight }
        preparedWidth = width
        self.coarse = coarse
        metricRevision += 1
        titleLines = UIProfileChecklistMetrics.lines(title, width: max(1, width - 68), size: 14)
        headerHeight = max(56, Double(titleLines.count) * 21 + 18)
        rows = []
        var y = headerHeight + 12
        for task in tasks {
            let trailing = UIProfileChecklistMetrics.width(
                done.contains(task.id) ? UIStrings.Status.done : task.estimate ?? "", size: 12)
            let lines = UIProfileChecklistMetrics.lines(
                task.label, width: max(1, width - 24 - 18 - 20 - trailing), size: 13)
            let height = max(41.5, Double(lines.count) * 19.5 + 22)
            rows.append(
                Row(
                    task: task, frame: Rect(0, y, width, height), lines: lines,
                    lineWidths: lines.map { UIProfileChecklistMetrics.width($0, size: 13) }, estimateWidth: trailing))
            y += height + 8
        }
        contentHeight = tasks.isEmpty ? headerHeight : y - 8
        roller.prepare(fontSize: 12, mono: true, style: TextStyle(bold: true))
        return contentHeight
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(now) else { return }
        if visible && !hasPresented {
            hasPresented = true
            if all && !reducedMotion { completionAt = now }
        }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        roller.advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if !visible || reducedMotion {
            ringAt = nil
            completionAt = nil
            checkboxAt.removeAll()
            confettiAt = nil
            confettiCommands = []
            burstOrigin = nil
            burstViewport = nil
            confettiTime = nil
        }
        if !visible {
            statusAt = nil
            displayedAll = all
            displayedStatus = statusText
        }
        if let at = ringAt, now - at >= 0.55 { ringAt = nil }
        if let at = completionAt, now - at >= 0.5 { completionAt = nil }
        while let at = statusAt, now >= at + 0.15 {
            if statusPhase == .exiting {
                displayedAll = all
                displayedStatus = statusText
                statusPhase = .entering
                statusAt = at + 0.15
                statusFromOpacity = 0
                statusFromY = 3
            } else {
                statusAt = nil
            }
        }
        checkboxAt = checkboxAt.filter { now - $0.value < 0.3 }
        if let at = confettiAt, now - at >= UIConfetti.duration {
            confettiAt = nil
            confettiCommands = []
            burstOrigin = nil
            burstViewport = nil
            confettiTime = nil
        }
    }
    public mutating func prepare(
        in rect: Rect, viewport: Rect, at now: Double, visible: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false
    ) {
        guard accepts(now), UIProfileChecklistMetrics.valid(rect), UIProfileChecklistMetrics.valid(viewport) else {
            return
        }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        _ = measure(width: rect.width, coarse: coarse)
        preparedRingOrigin = UIChartVertex(rect.x + 28, rect.y + 28)
        preparedBurstViewport = viewport
        if confettiAt != nil, confettiTime != now, let origin = burstOrigin, let capturedViewport = burstViewport {
            var buffer = DrawingList<ControlAction>(width: capturedViewport.width, height: capturedViewport.height)
            UIConfetti.draw(
                x: origin.x, y: origin.y, began: confettiAt, at: now, seed: confettiSeed, viewport: capturedViewport,
                reduceMotion: reducedMotion, count: 100, into: &buffer)
            confettiCommands = buffer.commands
            confettiTime = now
        }
    }
    public func taskID(for value: String, prefix: String) -> String? {
        guard value.hasPrefix(prefix + ".task."), let i = Int(value.dropFirst(prefix.count + 6)),
            tasks.indices.contains(i)
        else { return nil }
        return tasks[i].id
    }
    public func draw<List: ControlDrawing>(
        id: String, in rect: Rect, focused: String? = nil, hovered: String? = nil, into list: inout List
    ) {
        guard rect.width == preparedWidth, rect.width > 0 else { return }
        let s = ringScale
        let ring = Rect(rect.x + 28 - 28 * s, rect.y + 28 - 28 * s, 56 * s, 56 * s)
        let arc = ring.inset(6 * s)
        let p = min(1, max(0, ringProgress))
        list.commands.append(.arc(arc, -Double.pi / 2, Double.pi * 1.5, 6 * s, .raised))
        if p > 0 {
            list.commands.append(.arc(arc, -Double.pi / 2, -Double.pi / 2 + p * 2 * Double.pi, 6 * s, .success))
        }
        roller.draw(in: Rect(rect.x + 4, rect.y + 22, 48, 14), ink: .text, alignment: .center, into: &list)
        let progressHit = ControlRegion<List.Action>(
            Rect(rect.x, rect.y, 56, 56), .choose, id + ".progress",
            accessibility: .init(
                label: title, role: .progressbar, value: Double(percentage), minimum: 0, maximum: 100, only: true))
        list.hits.append(progressHit)
        for (i, line) in titleLines.enumerated() {
            list.commands.append(
                .styledText(
                    Rect(rect.x + 68, rect.y + 8 + Double(i) * 21, max(0, rect.width - 68), 21),
                    [StyledTextRun(line, .text, style: TextStyle(bold: true))], 14, false))
        }
        let statusY = rect.y + 8 + Double(titleLines.count) * 21
        list.text(
            displayedStatus, rect.x + 68, statusY + self.statusY, max(0, rect.width - 68), size: 12,
            ink: (displayedAll ? Ink.success : .muted).opacity(statusOpacity))
        let status = ControlRegion<List.Action>(
            Rect(rect.x + 68, statusY, max(0, rect.width - 68), 18), .choose, id + ".status",
            accessibility: .init(label: statusText, role: .staticText, only: true))
        list.hits.append(status)
        for (i, row) in rows.enumerated() {
            let r = Rect(rect.x + row.frame.x, rect.y + row.frame.y, row.frame.width, row.frame.height)
            let task = row.task
            let on = done.contains(task.id)
            let value = id + ".task.\(i)"
            if hovered == value { list.commands.append(.rounded(r, 8, .raised)) }
            list.commands.append(.roundedStroke(r, 8, 1, .line))
            if focused == value { list.commands.append(.roundedStroke(r.inset(-2), 9, 2, .accent)) }
            let age = checkboxAt[task.id].map { max(0, lastTime - $0) }
            let pulse = age.map { UIProfileChecklistMetrics.checkboxPulse($0 / 0.3) } ?? 1
            let box = Rect(r.x + 12 + 9 * (1 - pulse), r.y + (r.height - 18 * pulse) / 2, 18 * pulse, 18 * pulse)
            if on { list.commands.append(.rounded(box, 4, .success)) }
            list.commands.append(.roundedStroke(box, 4, 1.5, on ? .success : .line))
            let mark =
                on
                ? UIProfileChecklistMetrics.sample(UIProfileChecklistMetrics.easeOut, (age ?? 0.3) / 0.3)
                : 1 - UIProfileChecklistMetrics.sample(UIProfileChecklistMetrics.easeOut, (age ?? 0.15) / 0.15)
            if mark > 0 {
                let first = min(1, mark / 0.35)
                let second = max(0, (mark - 0.35) / 0.65)
                let cx = box.x + 4 * pulse
                let cy = box.y + 9 * pulse
                list.commands.append(.line(cx, cy, cx + 3 * pulse * first, cy + 3 * pulse * first, 1.8, .panel))
                if second > 0 {
                    list.commands.append(
                        .line(
                            cx + 3 * pulse, cy + 3 * pulse, cx + 3 * pulse + 7 * pulse * second,
                            cy + 3 * pulse - 7 * pulse * second, 1.8, .panel))
                }
            }
            for (j, line) in row.lines.enumerated() {
                let y = r.y + 10 + Double(j) * 19.5
                list.text(
                    line, r.x + 40, y, max(0, r.width - 52 - row.estimateWidth - 10), size: 13, ink: on ? .muted : .text
                )
                if on {
                    list.commands.append(
                        .line(
                            r.x + 40, y + 9,
                            r.x + 40 + min(row.lineWidths[j], max(0, r.width - 52 - row.estimateWidth - 10)), y + 9, 1,
                            .muted))
                }
            }
            list.commands.append(
                .rightText(
                    Rect(r.x + r.width - 12 - row.estimateWidth, r.y + (r.height - 18) / 2, row.estimateWidth, 18),
                    on ? UIStrings.Status.done : task.estimate ?? "", 12, on ? .success : .muted, false))
            list.hits.append(
                ControlRegion(
                    r, .toggle, value,
                    accessibility: .init(
                        label: task.label + ", " + (on ? UIStrings.Status.done : task.estimate ?? ""), role: .checkbox,
                        checked: on)))
        }
    }
    /// The source appends a viewport-fixed canvas. Hosts paint this after any
    /// specimen or content clipping, independently from the checklist body.
    public func drawConfetti<List: ControlDrawing>(into list: inout List) { list.commands += confettiCommands }
}
