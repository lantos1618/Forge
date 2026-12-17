import Foundation

extension UIGantt {
    public func id(for control: Control, prefix: String = "diagrams.gantt") -> String {
        switch control {
        case .overlay(let view): return prefix + ".view." + view.rawValue
        case .reset: return prefix + ".reset"
        case .phase(let phase): return prefix + ".phase." + phase
        case .task(let task): return prefix + ".task." + task
        case .resize(let task): return prefix + ".resize." + task
        }
    }
    public func control(for value: String, prefix: String = "diagrams.gantt") -> Control? {
        for view in Overlay.allCases where value == id(for: .overlay(view), prefix: prefix) { return .overlay(view) }
        if value == id(for: .reset, prefix: prefix) { return .reset }
        for phase in phases {
            if value == id(for: .phase(phase.id), prefix: prefix) { return .phase(phase.id) }
            if !closed.contains(phase.id) {
                for task in phase.tasks {
                    if value == id(for: .task(task.id), prefix: prefix) { return .task(task.id) }
                    if task.duration > 0, value == id(for: .resize(task.id), prefix: prefix) { return .resize(task.id) }
                }
            }
        }
        return nil
    }
    @discardableResult public mutating func activate(_ control: Control, at now: Double) -> Bool {
        guard now.isFinite, now >= lastTime else { return false }
        switch control {
        case .overlay(let overlay):
            toggle(overlay, at: now)
            return true
        case .reset:
            reset(at: now)
            return true
        case .phase(let phase):
            guard phases.contains(where: { $0.id == phase }) else { return false }
            togglePhase(phase, at: now)
            return true
        case .task(let task), .resize(let task):
            guard byID[task] != nil else { return false }
            focus(task, at: now)
            return true
        }
    }
    /// The task slider remains discoverable when scrolled out of the lane.
    /// Hosts use these actual IDs for Tab/AX entry, focus(), then reveal().
    public func navigationOrder(prefix: String = "diagrams.gantt") -> [String] {
        orderedControls(includeResize: false).map { id(for: $0, prefix: prefix) }
    }
    private func orderedControls(includeResize: Bool) -> [Control] {
        var controls = Overlay.allCases.map(Control.overlay) + [.reset]
        for phase in phases {
            controls.append(.phase(phase.id))
            if closed.contains(phase.id) { continue }
            for task in phase.tasks {
                controls.append(.task(task.id))
                if includeResize, task.duration > 0 { controls.append(.resize(task.id)) }
            }
        }
        return controls
    }
    public func navigationCandidates<Action: UIControlAction>(
        _ hits: [ControlRegion<Action>], prefix: String = "diagrams.gantt"
    ) -> [ControlRegion<Action>] {
        let allowed = Set(navigationOrder(prefix: prefix))
        let taskPrefix = prefix + ".task."
        return hits.compactMap { hit in
            if hit.value.hasPrefix(prefix + ".resize.") { return nil }
            guard hit.value.hasPrefix(taskPrefix), allowed.contains(hit.value) else { return hit }
            var copy = hit
            copy.accessibility.only = false
            copy.accessibility.enabled = true
            copy.accessibility.hidden = false
            return copy
        }
    }
    public func draw<L: ControlDrawing>(
        id prefix: String = "diagrams.gantt", in rect: Rect, focused: String? = nil, hovered: String? = nil,
        into list: inout L
    ) {
        guard let p = prepared, let g = layout(in: rect) else { return }
        let firstHit = list.hits.count
        for overlay in Overlay.allCases {
            guard let r = g.controls[.overlay(overlay)] else { continue }
            let id = id(for: .overlay(overlay), prefix: prefix)
            let on = overlays.contains(overlay)
            let amount = min(1, max(0, viewMotion[overlay]?.value ?? (on ? 1 : 0)))
            list.commands.append(.rounded(r, r.height / 2, hovered == id ? .raised : .panel))
            list.commands.append(.rounded(r, r.height / 2, .accent.opacity(amount)))
            list.commands.append(.roundedStroke(r.inset(0.5), r.height / 2, 1, .line))
            list.commands.append(.roundedStroke(r.inset(0.5), r.height / 2, 1, .accent.opacity(amount)))
            list.commands.append(.centerText(r, overlay.label, 12, .muted.opacity(1 - amount), false))
            list.commands.append(.centerText(r, overlay.label, 12, .onPrimary.opacity(amount), false))
            UIControls.focus(r, state: focused == id ? .focused : .normal, into: &list)
            let hit = ControlRegion<L.Action>(
                r, .toggle, id, accessibility: .init(label: overlay.label, role: .toggleButton, pressed: on))
            list.hits.append(hit)
        }
        if let r = g.controls[.reset] {
            UIControls.button(
                UIStrings.Action.reset, in: r, state: focused == id(for: .reset, prefix: prefix) ? .focused : .normal,
                action: .reset, value: id(for: .reset, prefix: prefix), into: &list)
        }
        list.commands.append(.rounded(g.chart, 8, .panel))
        list.commands.append(.roundedStroke(g.chart.inset(0.5), 8, 1, .line))
        list.commands.append(.clipRounded(g.chart, 8))
        let lane = Rect(g.laneViewport.x, g.header.y, g.laneViewport.width, g.header.height + g.body.height)
        let origin = g.laneViewport.x - horizontalScroll
        list.commands.append(.clip(lane))
        for range in p.weekends {
            let x = origin + Double(range.lowerBound) / Double(days) * p.laneWidth
            let w = Double(range.count) / Double(days) * p.laneWidth
            list.commands.append(.fill(Rect(x, g.body.y, w, g.body.height), .raised.opacity(0.7)))
        }
        for tick in p.ticks {
            let x = origin + Double(tick.day) / Double(days) * p.laneWidth
            list.text(tick.label, x + 6, g.header.y + 6, 80, size: 11, ink: .muted)
            if tick.day > 0 { list.commands.append(.line(x, g.body.y, x, g.body.y + g.body.height, 1, .line)) }
        }
        for row in g.rows {
            list.commands.append(.clip(row.clip))
            switch row.kind {
            case .phase(let phase):
                list.commands.append(.fill(row.lane, .raised.opacity(0.55)))
                if let bar = row.bar, let phase = phases.first(where: { $0.id == phase }) {
                    let total = phase.tasks.reduce(0.0) { $0 + (schedule[$1.id]?.duration ?? 0) }
                    let progress =
                        phase.tasks.reduce(0.0) { $0 + (schedule[$1.id]?.duration ?? 0) * $1.progress }
                        / (total == 0 ? 1 : total)
                    list.commands.append(.rounded(bar, 3, .muted.opacity(0.25)))
                    list.commands.append(
                        .rounded(
                            Rect(bar.x, bar.y, max(0, bar.width * min(1, max(0, progress))), bar.height), 3,
                            .muted.opacity(0.6)))
                    for x in [bar.x, bar.x + bar.width - 2] {
                        list.commands.append(.rounded(Rect(x, bar.y - 3, 2, 10), 1, .muted))
                    }
                }
            case .task(let taskID):
                guard let task = byID[taskID], let bar = row.bar, let slot = schedule[taskID] else { break }
                let criticalAmount = viewMotion[.critical]?.value ?? 0
                let dim = task.duration == 0 || critical.contains(taskID) ? 1 : 1 - 0.55 * criticalAmount
                let baseline = viewMotion[.baseline]?.value ?? 0
                let baselineRect = Rect(
                    origin + task.start / Double(days) * p.laneWidth, row.bounds.y + 32,
                    max(0.4, task.duration) / Double(days) * p.laneWidth, 4)
                list.commands.append(.rounded(baselineRect, 2, .muted.opacity(0.45 * baseline * row.opacity)))
                if !critical.contains(taskID), let pos = positions[taskID] {
                    let end = pos.start.value + pos.duration.value
                    let start = origin + end / Double(days) * p.laneWidth
                    let w = (slackMotion[taskID]?.value ?? slack(of: taskID)) / Double(days) * p.laneWidth
                    var x = start
                    while x < start + w {
                        list.commands.append(
                            .fill(
                                Rect(x, row.bounds.y + 18, min(3, start + w - x), 2),
                                .muted.opacity(0.8 * criticalAmount * row.opacity)))
                        x += 6
                    }
                }
                var body = DrawingList<L.Action>(width: rect.width, height: rect.height)
                if task.duration == 0 {
                    let color = (overlays.contains(.critical) && critical.contains(taskID) ? Ink.danger : .syntaxNumber)
                        .opacity(row.opacity)
                    let cx = bar.x + bar.width / 2
                    let cy = bar.y + bar.height / 2
                    let r = bar.width * 0.7071067812 * row.entrance
                    body.commands.append(.triangle(cx, cy - r, cx + r, cy, cx, cy + r, color))
                    body.commands.append(.triangle(cx, cy - r, cx, cy + r, cx - r, cy, color))
                } else {
                    body.commands.append(.rounded(bar, 6, task.color.opacity(0.22)))
                    body.commands.append(
                        .roundedStroke(
                            bar.inset(0.5), 6, overlays.contains(.critical) && critical.contains(taskID) ? 1.5 : 1,
                            overlays.contains(.critical) && critical.contains(taskID)
                                ? .danger : task.color.opacity(0.5)))
                    body.commands.append(.clipRounded(bar, 6))
                    body.commands.append(
                        .fill(
                            Rect(bar.x, bar.y, max(0, bar.width * min(1, max(0, task.progress))), bar.height),
                            task.color.opacity(0.85)))
                    body.text(
                        p.barLabels[taskID] ?? task.name, bar.x + 10, bar.y + (bar.height - 18) / 2,
                        max(0, bar.width - 20), size: 12, ink: .text)
                    body.commands.append(.unclip)
                    if let grip = row.grip, p.coarse || hovered == id(for: .resize(taskID), prefix: prefix) {
                        body.commands.append(
                            .rounded(
                                Rect(
                                    grip.x + grip.width - (p.coarse ? 8 : 5), grip.y + 4, p.coarse ? 3 : 2,
                                    max(0, grip.height - 8)), 1, task.color.opacity(0.8)))
                    }
                }
                if focused == id(for: .task(taskID), prefix: prefix) {
                    body.commands.append(.roundedStroke(bar.inset(-2), 6, 1.5, .accent))
                }
                if task.duration == 0 {
                    UIFeedbackDrawing.append(
                        body, scale: row.entrance, anchor: .init(bar.x + bar.width / 2, bar.y + bar.height / 2),
                        opacity: dim * row.opacity, clip: lane, into: &list)
                } else {
                    Self.revealBar(
                        body, progress: row.entrance, bar: bar, opacity: dim * row.opacity, clip: lane, into: &list)
                }
                if task.duration == 0 {
                    let label = task.name + " · " + dateLabel(slot.start)
                    let flipped = slot.start > Double(days) - 7
                    let x = flipped ? bar.x - 14 : bar.x + bar.width + 7
                    let w = p.milestoneWidths[taskID] ?? 180
                    list.commands.append(
                        .text(
                            Rect(flipped ? x - w : x, row.bounds.y + 12, w, 18), label, 11, .muted.opacity(row.opacity),
                            false))
                } else if baseline > 0 {
                    let difference = slot.end - task.start - task.duration
                    if difference != 0 {
                        list.text(
                            (difference > 0 ? "+" : "") + number(difference) + "d", bar.x + bar.width + 14,
                            row.bounds.y + 12, 60, size: 11,
                            ink: (difference > 0 ? Ink.danger : .success).opacity(baseline * row.opacity))
                    }
                }
                if row.interactive {
                    let shown =
                        task.duration == 0
                        ? Rect(
                            bar.x + bar.width * (1 - row.entrance) / 2, bar.y + bar.height * (1 - row.entrance) / 2,
                            bar.width * row.entrance, bar.height * row.entrance)
                        : Rect(bar.x, bar.y, bar.width * row.entrance, bar.height)
                    let target = task.duration == 0 && row.entrance > 0 ? shown.inset(p.coarse ? -4 : -6) : shown
                    let clipped = target.clipped(to: row.clip).clipped(to: lane)
                    let id = id(for: .task(taskID), prefix: prefix)
                    var hit = ControlRegion<L.Action>(
                        clipped, .choose, id,
                        accessibility: .init(
                            label: task.name
                                + (task.duration == 0
                                    ? " milestone, " + dateLabel(slot.start)
                                    : ", " + dateLabel(slot.start) + " to " + dateLabel(slot.end - 1) + ", "
                                        + number(slot.duration) + " days. Arrow keys move, Shift + arrows resize"),
                            help: dateLabel(slot.start)
                                + (task.duration == 0 ? "" : ", " + number(slot.duration) + " days")), keyboardID: id,
                        slider: .init(slot.start, range: 0...Double(days), step: 1))
                    if clipped.width <= 0 || clipped.height <= 0 {
                        hit.accessibility.only = true
                        hit.accessibility.hidden = false
                    }
                    list.hits.append(hit)
                    if let grip = row.grip, row.entrance > 0 {
                        let shownGrip = Rect(
                            bar.x + (grip.x - bar.x) * row.entrance, grip.y, grip.width * row.entrance, grip.height)
                        var resize = ControlRegion<L.Action>(
                            shownGrip.clipped(to: row.clip).clipped(to: lane), .choose,
                            self.id(for: .resize(taskID), prefix: prefix),
                            accessibility: .init(label: "Resize " + task.name, hidden: true), keyboardID: id)
                        if resize.rect.width <= 0 || resize.rect.height <= 0 { resize.accessibility.only = true }
                        list.hits.append(resize)
                    }
                }
            case .workload: list.commands.append(.fill(row.lane, .raised.opacity(0.55)))
            case .owner(let owner):
                let cells = p.workload[owner] ?? []
                let ownerIndex = owners.firstIndex(of: owner) ?? 0
                for (day, n) in cells.enumerated() where n > 0 {
                    let delay = min(0.5, Double(ownerIndex * days + day) * 0.006)
                    let progress = workloadAt.map { min(1, max(0, (lastTime - $0 - delay) / 0.25)) } ?? 1
                    let scale = 0.6 + 0.4 * progress
                    let cell = Rect(
                        origin + Double(day) / Double(days) * p.laneWidth + 1, row.bounds.y + 9,
                        max(0, p.laneWidth / Double(days) - 2), 20)
                    let color: Ink = n == 1 ? .success : n == 2 ? .warning : .danger
                    var cellBody = DrawingList<L.Action>(width: rect.width, height: rect.height)
                    cellBody.commands.append(.rounded(cell, 3, color.opacity(n == 1 ? 0.22 : n == 2 ? 0.35 : 0.4)))
                    if n > 1 { cellBody.commands.append(.centerText(cell, String(n), 11, .text, true)) }
                    UIFeedbackDrawing.append(
                        cellBody, scale: scale, anchor: .init(cell.x + cell.width / 2, cell.y + cell.height / 2),
                        opacity: progress, clip: lane, into: &list)
                }
            }
            list.commands.append(.unclip)
        }
        // Connections use separate source soft-spring flights. Dragging snaps
        // them immediately while non-dragged task bars retain their CSS move.
        for t in tasks {
            guard let c = connections["spawn." + t.id] else { continue }
            let alpha = spawnAlpha[t.id]?.value ?? 0
            let ink: Ink = alpha > 0 ? .accent.opacity(0.5 + 0.25 * alpha) : .muted.opacity(0.5)
            Self.spawn(c, x: origin, y: g.body.y, ink: ink, into: &list)
        }
        for (i, edge) in dependencies.enumerated() {
            guard let c = connections["edge.\(i)"], let alpha = edgeAlpha[i]?.value, alpha > 0 else { continue }
            let red = overlays.contains(.critical) && critical.contains(edge.before) && critical.contains(edge.after)
            Self.connection(
                c, x: origin, y: g.body.y, ink: (red ? Ink.danger : .muted).opacity(min(1, max(0, alpha))),
                width: red ? 1.8 : 1.3, into: &list)
        }
        if let guide, draggingID != nil {
            let x = origin + guide / Double(days) * p.laneWidth
            var y = g.body.y
            while y < g.body.y + g.body.height {
                list.commands.append(.line(x, y, x, min(y + 4, g.body.y + g.body.height), 1, .accent))
                y += 7
            }
        }
        if let today {
            let x = origin + today / Double(days) * p.laneWidth
            list.commands.append(.line(x, g.body.y, x, g.body.y + g.body.height, 1.5, .accent))
            list.commands.append(.rounded(Rect(x - 20, g.header.y + 18, 40, 17), 8, .accent))
            list.commands.append(
                .centerText(Rect(x - 20, g.header.y + 18, 40, 17), UIStrings.Action.today, 11, .onPrimary, false))
        }
        list.commands.append(.unclip)
        // Pinned cells paint last over moving lane content, and never scroll.
        for row in g.rows {
            var pinned = DrawingList<L.Action>(width: rect.width, height: rect.height)
            pinned.commands.append(.clip(row.clip))
            pinned.commands.append(
                .fill(
                    row.label,
                    {
                        if case .phase = row.kind { return Ink.raised }
                        if case .workload = row.kind { return Ink.raised }
                        return Ink.panel
                    }()))
            pinned.commands.append(.clip(row.label))
            switch row.kind {
            case .phase(let phase):
                if let p = phases.first(where: { $0.id == phase }), let toggle = g.controls[.phase(phase)] {
                    pinned.commands.append(
                        .rotatedIcon(
                            toggle.inset((toggle.height - 11) / 2), .chevronRight, .muted,
                            (phaseOpen[phase]?.value ?? 1) * Double.pi / 2))
                    pinned.commands.append(
                        .styledText(
                            Rect(row.label.x + 38, row.label.y + 9, max(0, row.label.width - 46), 21),
                            [StyledTextRun(p.name, .text, style: TextStyle(bold: true))], 13, false))
                    if self.prepared!.viewportWidth >= 640 {
                        let nameWidth = self.prepared!.phaseNameWidths[phase] ?? 0
                        pinned.text(
                            self.prepared!.phaseSummaries[phase] ?? "", row.label.x + 46 + nameWidth, row.label.y + 10,
                            max(0, row.label.width - 54 - nameWidth), size: 12, ink: .muted)
                    }
                    UIControls.focus(
                        toggle, state: focused == id(for: .phase(phase), prefix: prefix) ? .focused : .normal,
                        into: &pinned)
                    let hit = ControlRegion<L.Action>(
                        toggle, .toggle, id(for: .phase(phase), prefix: prefix),
                        accessibility: .init(
                            label: "Toggle " + p.name, role: .button, expanded: !closed.contains(phase)))
                    pinned.hits.append(hit)
                }
            case .task(let task):
                pinned.text(
                    p.rowLabels[task] ?? "", row.label.x + (p.viewportWidth < 640 ? 32 : 40), row.label.y + 9,
                    max(0, row.label.width - (p.viewportWidth < 640 ? 40 : 48) - (p.viewportWidth <= 700 ? 0 : 30)),
                    size: 13)
                if p.viewportWidth > 700, let t = byID[task] {
                    let count = pinned.hits.count
                    UIAvatar.draw(
                        UIAvatarPerson(people[t.owner] ?? t.owner), id: prefix + ".owner." + t.owner,
                        in: Rect(row.label.x + row.label.width - 32, row.label.y + 8, 22, 22), into: &pinned)
                    pinned.hits.removeSubrange(count..<pinned.hits.count)
                }
            case .workload:
                pinned.commands.append(
                    .styledText(
                        Rect(row.label.x + 12, row.label.y + 9, max(0, row.label.width - 20), 21),
                        [StyledTextRun("Workload", .text, style: TextStyle(bold: true))], 13, false))
                pinned.text(
                    "tasks per day", row.label.x + 78, row.label.y + 10, max(0, row.label.width - 86), size: 12,
                    ink: .muted)
            case .owner(let owner):
                let count = pinned.hits.count
                UIAvatar.draw(
                    UIAvatarPerson(people[owner] ?? owner), id: prefix + ".workload.owner." + owner,
                    in: Rect(row.label.x + (p.viewportWidth < 640 ? 12 : 40), row.label.y + 8, 22, 22), into: &pinned)
                pinned.hits.removeSubrange(count..<pinned.hits.count)
                pinned.text(
                    people[owner] ?? owner, row.label.x + (p.viewportWidth < 640 ? 42 : 70), row.label.y + 9,
                    max(0, row.label.width - (p.viewportWidth < 640 ? 48 : 78)), size: 13)
            }
            pinned.commands.append(.unclip)
            pinned.commands.append(.unclip)
            pinned.commands.append(
                .line(
                    row.label.x + row.label.width, row.label.y, row.label.x + row.label.width, row.label.y + 38, 1,
                    .line))
            UIFeedbackDrawing.append(
                pinned, opacity: row.opacity, interactive: row.interactive, clip: g.chart, into: &list)
        }
        list.commands.append(.fill(Rect(g.header.x, g.header.y, p.gutter, g.header.height), .panel))
        list.text("Task", g.header.x + 12, g.header.y + 13, max(0, p.gutter - 20), size: 12, ink: .muted)
        list.commands.append(.line(g.chart.x, g.header.y + 44, g.chart.x + g.chart.width, g.header.y + 44, 1, .line))
        list.commands.append(.unclip)
        if horizontalScroll < horizontalMaximum - 2 {
            for i in 0..<12 {
                list.commands.append(
                    .fill(
                        Rect(g.chart.x + g.chart.width - 24 + Double(i) * 2, g.chart.y + 1, 2, g.chart.height - 2),
                        .panel.opacity(Double(i) / 12 * 0.8)))
            }
            if horizontalScroll == 0 {
                list.commands.append(
                    .rounded(
                        Rect(g.chart.x + g.chart.width - 132, g.chart.y + g.chart.height - 24, 124, 18), 5,
                        .panel.opacity(0.9)))
                list.commands.append(
                    .centerText(
                        Rect(g.chart.x + g.chart.width - 132, g.chart.y + g.chart.height - 24, 124, 18),
                        "Swipe for more days", 11, .muted, false))
            }
        }
        for item in p.footer {
            let r = Rect(g.footer.x + item.frame.x, g.footer.y + item.frame.y, item.frame.width, item.frame.height)
            if item.kind == 7 {
                list.text(item.text, r.x, r.y, r.width, size: 12, ink: late > 0 ? .danger : .muted)
            } else {
                if item.kind != 3 { Self.legend(item.kind, in: Rect(r.x, r.y + 4, 16, 10), into: &list) }
                list.text(
                    item.text, r.x + (item.kind == 3 ? 0 : 24), r.y, max(0, r.width - (item.kind == 3 ? 0 : 24)),
                    size: 12, ink: .muted)
            }
        }
        if !p.problemLines.isEmpty {
            list.text(
                "\(problems.count) " + (problems.count == 1 ? "dependency ignored" : "dependencies ignored"),
                g.problems.x, g.problems.y + 8, g.problems.width, size: 12, ink: .danger)
            for (i, line) in p.problemLines.enumerated() {
                list.text(
                    line, g.problems.x, g.problems.y + 30 + Double(i) * 18, g.problems.width, size: 12, ink: .danger)
            }
            let status = ControlRegion<L.Action>(
                g.problems, .choose, prefix + ".problems",
                accessibility: .init(label: problems.joined(separator: ". "), role: .staticText, only: true))
            list.hits.append(status)
        }
        let order = Dictionary(
            uniqueKeysWithValues: orderedControls(includeResize: true).enumerated().map {
                (id(for: $0.element, prefix: prefix), $0.offset)
            })
        let produced = Array(list.hits.dropFirst(firstHit)).enumerated().sorted { a, b in
            let x = order[a.element.value] ?? Int.max
            let y = order[b.element.value] ?? Int.max
            return x == y ? a.offset < b.offset : x < y
        }.map(\.element)
        list.hits.removeSubrange(firstHit..<list.hits.count)
        list.hits.append(contentsOf: produced)

    }
    public func drawTooltip<L: ControlDrawing>(viewport: Rect, into list: inout L) {
        guard let p = prepared, tooltipID != nil, tooltipMotion.value > 0, !p.tipLines.isEmpty else { return }
        let width = min(p.tipWidth, max(0, viewport.width - 16))
        let x = min(
            viewport.x + viewport.width - width - 8,
            max(
                viewport.x + 8,
                tooltipPoint.x + 14 + width <= viewport.x + viewport.width - 8
                    ? tooltipPoint.x + 14 : tooltipPoint.x - 14 - width))
        let y = max(viewport.y + 8, tooltipPoint.y - (tooltipPoint.touch ? p.tipHeight + 30 : 44))
        let r = Rect(x, y, width, p.tipHeight)
        var body = DrawingList<L.Action>(width: viewport.width, height: viewport.height)
        body.commands.append(.backdrop(r, 6, 1))
        body.commands.append(.rounded(r, 6, .panel))
        body.commands.append(.roundedStroke(r.inset(0.5), 6, 1, .line))
        for (i, line) in p.tipLines.enumerated() {
            let area = Rect(r.x + 8, r.y + 6 + Double(i) * 17, max(0, r.width - 16), 20)
            if i < p.tipBoldLines {
                body.commands.append(
                    .styledText(area, [StyledTextRun(line, .text, style: TextStyle(bold: true))], 12, false))
            } else {
                body.text(line, area.x, area.y, area.width, size: 12, ink: .muted)
            }
        }
        UIFeedbackDrawing.append(body, opacity: tooltipMotion.value, interactive: false, clip: viewport, into: &list)
    }
}

extension UIGantt {
    /// Display-list text atoms have uniform font scale. Reveal bar geometry
    /// horizontally while clipping its cached label; do not stretch native fonts.
    fileprivate static func revealBar<L: ControlDrawing>(
        _ source: DrawingList<L.Action>, progress: Double, bar: Rect, opacity: Double, clip: Rect, into list: inout L
    ) {
        let progress = max(0, progress)
        let shown = Rect(bar.x, bar.y, bar.width * progress, bar.height)
        var transformed = source
        func x(_ x: Double) -> Double { bar.x + (x - bar.x) * progress }
        transformed.commands = source.commands.map { command in
            switch command {
            case .text, .rightText, .centerText, .styledText, .wordmark: return command
            default:
                return command.mapRects(
                    { Rect(x($0.x), $0.y, $0.width * progress, $0.height) }, point: { .init(x($0.x), $0.y) },
                    length: { $0 })
            }
        }
        list.commands.append(.clip(shown))
        UIFeedbackDrawing.append(transformed, opacity: opacity, interactive: false, clip: clip, into: &list)
        list.commands.append(.unclip)
    }
    fileprivate static func connection<L: ControlDrawing>(
        _ c: ConnectionFlight, x: Double, y: Double, ink: Ink, width: Double, into list: inout L
    ) {
        let a = x + c.x1.value
        let b = y + c.y1.value
        let d = x + c.x2.value
        let e = y + c.y2.value
        let sign = e >= b ? 1.0 : -1.0
        var points: [(Double, Double)] = [(a, b)]
        if d - a >= 14 {
            points.append((a + 6, b))
            points += corner(from: (a + 6, b), through: (a + 10, b), to: (a + 10, b + sign * 4))
            points.append((a + 10, e - sign * 4))
            points += corner(from: (a + 10, e - sign * 4), through: (a + 10, e), to: (a + 14, e))
            points.append((d - 2, e))
        } else {
            points += [(a + 8, b), (a + 8, (b + e) / 2), (d - 10, (b + e) / 2), (d - 10, e), (d - 2, e)]
        }
        for pair in zip(points, points.dropFirst()) {
            list.commands.append(.line(pair.0.0, pair.0.1, pair.1.0, pair.1.1, width, ink))
        }
        list.commands.append(.line(d - 7, e - 3, d - 2, e, width, ink))
        list.commands.append(.line(d - 7, e + 3, d - 2, e, width, ink))
    }
    private static func corner(
        from: (Double, Double), through: (Double, Double), to: (Double, Double)
    ) -> [(Double, Double)] {
        (1...4).map { step in
            let t = Double(step) / 4
            let u = 1 - t
            let start = u * u
            let control = 2 * u * t
            let end = t * t
            return (
                start * from.0 + control * through.0 + end * to.0, start * from.1 + control * through.1 + end * to.1
            )
        }
    }
    fileprivate static func spawn<L: ControlDrawing>(
        _ c: ConnectionFlight, x: Double, y: Double, ink: Ink, into list: inout L
    ) {
        let a = x + c.x1.value
        let b = y + c.y1.value
        let d = x + c.x2.value
        let e = y + c.y2.value
        list.commands.append(.line(a, b, a, e - 4, 1, ink))
        var previous = (a, e - 4)
        for point in corner(from: previous, through: (a, e), to: (a + 4, e)) {
            list.commands.append(.line(previous.0, previous.1, point.0, point.1, 1, ink))
            previous = point
        }
        list.commands.append(.line(a + 4, e, d, e, 1, ink))
    }
    fileprivate static func legend<L: ControlDrawing>(_ kind: Int, in r: Rect, into list: inout L) {
        switch kind {
        case 1:
            list.commands.append(.triangle(r.x + 8, r.y - 1, r.x + 13, r.y + 5, r.x + 8, r.y + 11, .syntaxNumber))
            list.commands.append(.triangle(r.x + 8, r.y - 1, r.x + 8, r.y + 11, r.x + 3, r.y + 5, .syntaxNumber))
        case 2: list.commands.append(.fill(Rect(r.x + 7, r.y - 1, 2, 12), .accent))
        case 4: list.commands.append(.roundedStroke(r, 2, 1.5, .danger))
        case 5: for i in 0..<3 { list.commands.append(.fill(Rect(r.x + Double(i) * 6, r.y + 4, 3, 2), .muted)) }
        default: list.commands.append(.rounded(Rect(r.x, r.y + 3, r.width, kind == 6 ? 4 : 8), 2, .muted.opacity(0.6)))
        }
    }
}
