import CoreText
import Foundation

private enum Metrics {
    static let rowHeight = 38.0
}

extension UIGantt {
    struct ConnectionFlight: Sendable {
        var x1, y1, x2, y2: UIFeedbackValue
        var isAnimating: Bool { x1.isAnimating || y1.isAnimating || x2.isAnimating || y2.isAnimating }
        init(_ a: Double, _ b: Double, _ c: Double, _ d: Double) {
            x1 = UIFeedbackValue(a)
            y1 = UIFeedbackValue(b)
            x2 = UIFeedbackValue(c)
            y2 = UIFeedbackValue(d)
        }
        mutating func retarget(_ a: Double, _ b: Double, _ c: Double, _ d: Double, at now: Double, snap: Bool) {
            x1.retarget(a, at: now, duration: 0.35, curve: .soft, snap: snap)
            y1.retarget(b, at: now, duration: 0.35, curve: .soft, snap: snap)
            x2.retarget(c, at: now, duration: 0.35, curve: .soft, snap: snap)
            y2.retarget(d, at: now, duration: 0.35, curve: .soft, snap: snap)
        }
        mutating func advance(at now: Double, snap: Bool) {
            x1.advance(at: now, snap: snap)
            y1.advance(at: now, snap: snap)
            x2.advance(at: now, snap: snap)
            y2.advance(at: now, snap: snap)
        }
    }
    struct Footer: Sendable { let text: String, frame: Rect, kind: Int }
    struct Prepared: Sendable {
        let width, viewportWidth: Double, coarse: Bool, revision: Int, gutter, laneWidth, contentWidth, toolbarHeight,
            footerHeight, problemHeight: Double
        let controls: [Control: Rect], footer: [Footer], summary: String, summaryWidth: Double, problemLines: [String],
            ticks: [(day: Int, label: String)], rowLabels: [String: String], barLabels: [String: String],
            phaseSummaries: [String: String]
        var tipKey: String, tipLines: [String], tipWidth, tipHeight: Double, tipBoldLines: Int
        let workload: [String: [Int]], weekends: [Range<Int>], milestoneWidths, phaseNameWidths: [String: Double]
    }
    public struct Row: Sendable {
        public enum Kind: Sendable {
            case phase(String)
            case task(String)
            case workload
            case owner(String)
        }
        public let kind: Kind, bounds, label, lane, clip: Rect, bar, grip: Rect?, entrance, opacity: Double,
            interactive: Bool
    }
    public struct Layout: Sendable {
        public let bounds, toolbar, chart, header, body, laneViewport, footer, problems: Rect
        public let gutter, laneWidth, contentWidth, horizontalMaximum: Double
        public let controls: [Control: Rect], rows: [Row]
    }
    public var horizontalMaximum: Double {
        guard let p = prepared else { return 0 }
        return max(0, p.contentWidth - p.width)
    }
    public var contentHeight: Double {
        guard let p = prepared else { return 0 }
        return p.toolbarHeight + 8 + 44 + bodyHeight + 8 + p.footerHeight + p.problemHeight
    }
    var bodyHeight: Double {
        let rows = phases.reduce(0.0) {
            $0 + Metrics.rowHeight + Double($1.tasks.count) * Metrics.rowHeight
                * max(0, phaseOpen[$1.id]?.value ?? (closed.contains($1.id) ? 0 : 1))
        }
        return rows + (overlays.contains(.workload) ? Double(owners.count + 1) * Metrics.rowHeight : 0)
    }
    private mutating func measure(_ text: String, size: Double, bold: Bool = false) -> Double {
        let key = "\(size)|\(bold)|" + text
        if let cached = measuredWidths[key] { return cached }
        let width = ceil(
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(
                    TextTypography.attributed(
                        [StyledTextRun(text, .text, style: bold ? TextStyle(bold: true) : nil)], size: size)), nil, nil,
                nil))
        if measuredWidths.count >= 2048 { measuredWidths.removeAll(keepingCapacity: true) }
        measuredWidths[key] = width
        metricRevision += 1
        return width
    }
    private mutating func measuredLines(_ text: String, width: Double, size: Double, bold: Bool = false) -> [String] {
        let key = "\(width)|\(size)|\(bold)|" + text
        if let cached = measuredWraps[key] { return cached }
        let lines = UIFeedbackText.lines(text, width: width, size: size, bold: bold)
        if measuredWraps.count >= 256 { measuredWraps.removeAll(keepingCapacity: true) }
        measuredWraps[key] = lines
        metricRevision += 1
        return lines
    }
    private mutating func truncated(_ text: String, width: Double, size: Double) -> String {
        let key = "\(width)|\(size)|" + text
        if let cached = fittedTexts[key] { return cached }
        guard width > 0 else { return "" }
        var result = text
        if measure(text, size: size) > width {
            var s = text
            result = ""
            while !s.isEmpty {
                s.removeLast()
                if measure(s + "…", size: size) <= width {
                    result = s + "…"
                    break
                }
            }
        }
        if fittedTexts.count >= 512 { fittedTexts.removeAll(keepingCapacity: true) }
        fittedTexts[key] = result
        return result
    }
    /// Rebuild target geometry only when data/view/dimensions change. Sampling
    /// finite presentation values and scrolling never measures text.
    public mutating func prepare(
        width: Double, viewportWidth: Double, coarse: Bool = false, at now: Double, visible: Bool = true,
        reducedMotion: Bool = false
    ) {
        guard width.isFinite, viewportWidth.isFinite, width >= 0, viewportWidth >= 0, now.isFinite, now >= lastTime
        else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let needs =
            prepared == nil || prepared!.width != width || prepared!.viewportWidth != viewportWidth
            || prepared!.coarse != coarse || prepared!.revision != revision
        if needs {
            let fixed = viewportWidth < 640
            let ratio = viewportWidth <= 700 ? 0.38 : 0.30
            let minimum = (fixed ? 118 : width * ratio) + Double(days) * (fixed ? 15 : 10)
            let total = max(width, minimum)
            let gutter = fixed ? 118 : total * ratio
            let lane = max(1, total - gutter)
            let buttonHeight = coarse ? 36.0 : 30.0
            var controls: [Control: Rect] = [:]
            var lines: [[(Control, Double)]] = [[]]
            var lineWidth = 0.0
            for (control, label) in Overlay.allCases.map { (Control.overlay($0), $0.label) } + [
                (.reset, UIStrings.Action.reset)
            ] {
                let w = measure(label, size: 12) + 24
                if lineWidth > 0, lineWidth + 8 + w > width {
                    lines.append([])
                    lineWidth = 0
                }
                lines[lines.count - 1].append((control, min(width, w)))
                lineWidth += (lineWidth > 0 ? 8 : 0) + min(width, w)
            }
            for (i, line) in lines.enumerated() {
                let w = line.map(\.1).reduce(0, +) + Double(max(0, line.count - 1)) * 8
                var x = max(0, width - w)
                for (control, w) in line {
                    controls[control] = Rect(x, Double(i) * (buttonHeight + 8), w, buttonHeight)
                    x += w + 8
                }
            }
            let toolbarHeight = Double(lines.count) * buttonHeight + Double(max(0, lines.count - 1)) * 8
            var footer: [Footer] = []
            var fx = 0.0
            var fy = 0.0
            let legend: [(String, Int)] =
                [
                    ("Phase", 0), ("Milestone", 1), (UIStrings.Action.today, 2),
                    (
                        coarse
                            ? "Tap a task for its links · hold a bar to move it, drag its grip to resize"
                            : "Hover a task to see its links", 3
                    ),
                ] + (overlays.contains(.critical) ? [("Critical path", 4), ("Slack", 5)] : [])
                + (overlays.contains(.baseline) ? [("Baseline", 6)] : [])
            for (text, kind) in legend {
                let wrapped = measuredLines(text, width: max(1, width - (kind == 3 ? 0 : 24)), size: 12)
                for (i, line) in wrapped.enumerated() {
                    let w = min(width, measure(line, size: 12) + (kind == 3 ? 0 : 24))
                    if fx > 0, fx + w > width {
                        fx = 0
                        fy += 24
                    }
                    footer.append(.init(text: line, frame: Rect(fx, fy, w, 18), kind: i == 0 ? kind : 3))
                    fx += w + 16
                }
            }
            let summary = summaryText
            let summaryWidth = min(width, measure(summary, size: 12))
            let summaryLines = measuredLines(summary, width: max(1, width), size: 12)
            if fx > 0, summaryLines.count > 1 || fx + summaryWidth > width { fy += 24 }
            for (index, line) in summaryLines.enumerated() {
                let lineWidth = min(width, measure(line, size: 12))
                footer.append(
                    .init(
                        text: line, frame: Rect(max(0, width - lineWidth), fy + Double(index) * 18, lineWidth, 18),
                        kind: 7))
            }
            let footerHeight = fy + Double(max(0, summaryLines.count - 1)) * 18 + 20
            let problemLines = problems.flatMap { measuredLines($0, width: max(1, width), size: 12) }
            let problemHeight = problemLines.isEmpty ? 0 : 32 + Double(problemLines.count) * 18
            var workload: [String: [Int]] = [:]
            if overlays.contains(.workload) {
                for owner in owners {
                    workload[owner] = (0..<days).map { day in
                        weekend(day)
                            ? 0
                            : tasks.filter {
                                $0.owner == owner && $0.duration > 0 && Double(day) >= (schedule[$0.id]?.start ?? 0)
                                    && Double(day) < (schedule[$0.id]?.end ?? 0)
                            }.count
                    }
                }
            }
            var weekends: [Range<Int>] = []
            for day in 0..<days where weekend(day) {
                if let last = weekends.last, last.upperBound == day {
                    weekends[weekends.count - 1] = last.lowerBound..<(day + 1)
                } else {
                    weekends.append(day..<(day + 1))
                }
            }
            var rowLabels: [String: String] = [:]
            var barLabels: [String: String] = [:]
            var phaseSummaries: [String: String] = [:]
            var milestoneWidths: [String: Double] = [:]
            var phaseNameWidths: [String: Double] = [:]
            for t in tasks {
                if t.duration == 0 {
                    milestoneWidths[t.id] = measure(
                        t.name + " · " + dateLabel(schedule[t.id]?.start ?? t.start), size: 11)
                }
                rowLabels[t.id] = truncated(
                    t.name, width: max(0, gutter - (viewportWidth < 640 ? 42 : 50) - (viewportWidth <= 700 ? 0 : 30)),
                    size: 13)
                barLabels[t.id] = truncated(
                    (t.progress >= 1 ? "✓ " : "") + t.name,
                    width: max(0, (schedule[t.id]?.duration ?? 0) / Double(days) * lane - 20), size: 12)
            }
            for phase in phases {
                phaseNameWidths[phase.id] = measure(phase.name, size: 13, bold: true)
                let slots = phase.tasks.compactMap { schedule[$0.id] }
                let s = slots.map(\.start).min() ?? 0
                let e = slots.map(\.end).max() ?? s
                let total = slots.map(\.duration).reduce(0, +)
                let progress =
                    phase.tasks.reduce(0.0) { $0 + (schedule[$1.id]?.duration ?? 0) * $1.progress }
                    / (total == 0 ? 1 : total)
                phaseSummaries[phase.id] = truncated(
                    dateLabel(s) + " to " + dateLabel(e) + " · " + String(format: "%.0f%%", progress * 100),
                    width: max(0, gutter - 38 - (phaseNameWidths[phase.id] ?? 0) - 16), size: 12)
            }
            let old = prepared
            prepared = Prepared(
                width: width, viewportWidth: viewportWidth, coarse: coarse, revision: revision, gutter: gutter,
                laneWidth: lane, contentWidth: total, toolbarHeight: toolbarHeight, footerHeight: footerHeight,
                problemHeight: problemHeight, controls: controls, footer: footer, summary: summary,
                summaryWidth: summaryWidth, problemLines: problemLines,
                ticks: (0..<days).filter { ($0 + start.weekdayMonday) % 7 == 0 }.map { ($0, dateLabel(Double($0))) },
                rowLabels: rowLabels, barLabels: barLabels, phaseSummaries: phaseSummaries, tipKey: old?.tipKey ?? "",
                tipLines: old?.tipLines ?? [], tipWidth: old?.tipWidth ?? 0, tipHeight: old?.tipHeight ?? 0,
                tipBoldLines: old?.tipBoldLines ?? 0, workload: workload, weekends: weekends,
                milestoneWidths: milestoneWidths, phaseNameWidths: phaseNameWidths)
            layoutRevision += 1
            horizontalScroll = min(horizontalMaximum, max(0, horizontalScroll))
            prepareConnections(at: now)
            if !didInitialReveal {
                didInitialReveal = true
                if let today, horizontalMaximum > 1 {
                    horizontalScroll = min(horizontalMaximum, max(0, (today - 7) / Double(days) * lane))
                }
            }
        }
        if let id = tooltipID {
            let key = id + "|" + String(revision) + "|" + String(min(width, 360))
            if prepared?.tipKey != key {
                let title = byID[id]?.name ?? ""
                let full = details(id)
                let detail = String(full.dropFirst(title.count + 1))
                let tipAvailable = max(1, min(width, 360) - 16)
                let titleLines = measuredLines(title, width: tipAvailable, size: 12, bold: true)
                let detailLines = measuredLines(detail, width: tipAvailable, size: 12)
                let lines = titleLines + detailLines
                let titleWidth = titleLines.map { measure($0, size: 12, bold: true) }.max() ?? 0
                let detailWidth = detailLines.map { measure($0, size: 12) }.max() ?? 0
                let tipWidth = min(max(80, max(titleWidth, detailWidth) + 16), max(1, min(width, 360)))
                prepared?.tipKey = key
                prepared?.tipLines = lines
                prepared?.tipWidth = tipWidth
                prepared?.tipHeight = Double(lines.count) * 17 + 12
                prepared?.tipBoldLines = titleLines.count
            }
        }
    }
    var summaryText: String {
        guard let id = finalID, let phase = phases.first(where: { $0.id == phaseFor[id] }), let slot = schedule[id]
        else { return "" }
        let late = self.late
        let when =
            late > 0
            ? number(late) + " " + (late == 1 ? "day later than planned" : "days later than planned")
            : late < 0 ? number(-late) + " " + (late == -1 ? "day early" : "days early") : "on plan"
        return phase.name + " " + dateLabel(slot.start) + " · " + when
    }
    func number(_ value: Double) -> String {
        value.rounded() == value ? String(format: "%.0f", value) : String(format: "%.1f", value)
    }
    public func details(_ id: String) -> String {
        guard let t = byID[id], let s = schedule[id] else { return "" }
        var text = t.name + "\n"
        if t.duration == 0 {
            text += dateLabel(s.start)
        } else {
            text +=
                dateLabel(s.start) + " to " + dateLabel(s.end - 1) + " · " + number(s.duration)
                + (s.duration == 1 ? " day" : " days") + " · " + String(format: "%.0f%%", t.progress * 100)
        }
        let slack = slack(of: id)
        if slack > 0 { text += " · " + number(slack) + (slack == 1 ? " day of slack" : " days of slack") }
        return text
    }
    private mutating func prepareConnections(at now: Double) {
        guard let p = prepared else { return }
        var row = 0.0
        var taskY: [String: Double] = [:]
        var phaseY: [String: Double] = [:]
        for phase in phases {
            phaseY[phase.id] = row
            row += Metrics.rowHeight
            if !closed.contains(phase.id) {
                for t in phase.tasks {
                    taskY[t.id] = row
                    row += Metrics.rowHeight
                }
            }
        }
        let taskMap = byID
        let baseline = overlays.contains(.baseline)
        let dayCount = Double(days)
        let schedule = self.schedule
        let phaseFor = self.phaseFor
        func mid(_ id: String) -> Double { (taskY[id] ?? 0) + (taskMap[id]?.duration == 0 ? 20 : baseline ? 17 : 19) }
        var active = Set<String>()
        var flights = connections
        let snap = !visible || reducedMotion || draggingID != nil
        func x(_ day: Double) -> Double { day / dayCount * p.laneWidth }
        func set(_ key: String, _ a: Double, _ b: Double, _ c: Double, _ d: Double) {
            active.insert(key)
            var flight = flights[key] ?? ConnectionFlight(a, b, c, d)
            flight.retarget(a, b, c, d, at: now, snap: snap)
            flights[key] = flight
        }
        for (i, e) in dependencies.enumerated() where taskY[e.before] != nil && taskY[e.after] != nil {
            let a = schedule[e.before]!
            let b = schedule[e.after]!
            set(
                "edge.\(i)", x(taskMap[e.before]!.duration == 0 ? a.start : a.end), mid(e.before),
                x(b.start) - (taskMap[e.after]!.duration == 0 ? 9 : 0), mid(e.after))
        }
        for t in tasks where taskY[t.id] != nil {
            let a = x(schedule[t.id]!.start) - (t.duration == 0 ? 9 : 0) - 6
            set("spawn." + t.id, a, (phaseY[phaseFor[t.id]!] ?? 0) + 24, a + 7, mid(t.id))
        }
        connections = flights.filter { active.contains($0.key) }
    }
    @discardableResult public mutating func scroll(by delta: Double) -> Bool {
        guard delta.isFinite else { return false }
        let next = min(horizontalMaximum, max(0, horizontalScroll + delta))
        guard next != horizontalScroll else { return false }
        horizontalScroll = next
        hideTooltip(at: lastTime)
        return true
    }
    public mutating func reveal(_ id: String) {
        guard let p = prepared, let s = schedule[id] else { return }
        let left = s.start / Double(days) * p.laneWidth
        let right = max(s.end / Double(days) * p.laneWidth, left + 24)
        let view = max(0, p.width - p.gutter)
        if left - horizontalScroll < 4 {
            horizontalScroll = max(0, left - 4)
        } else if right - horizontalScroll > view - 4 {
            horizontalScroll = min(horizontalMaximum, max(0, right - view + 4))
        }
    }
    public func layout(in rect: Rect) -> Layout? {
        guard let p = prepared, p.width == rect.width else { return nil }
        let chartY = rect.y + p.toolbarHeight + 8
        let bodyY = chartY + 44
        let bodyH = bodyHeight
        let lane = Rect(rect.x + p.gutter, bodyY, max(0, rect.width - p.gutter), bodyH)
        var rows: [Row] = []
        var y = bodyY
        var order = 0
        func row(
            _ kind: Row.Kind, _ y: Double, _ clip: Rect, bar: Rect? = nil, grip: Rect? = nil, scale: Double = 1,
            opacity: Double = 1, interactive: Bool = true
        ) -> Row {
            .init(
                kind: kind, bounds: Rect(rect.x, y, rect.width, Metrics.rowHeight),
                label: Rect(rect.x, y, p.gutter, Metrics.rowHeight),
                lane: Rect(rect.x + p.gutter, y, max(0, rect.width - p.gutter), Metrics.rowHeight), clip: clip,
                bar: bar, grip: grip, entrance: scale, opacity: opacity, interactive: interactive)
        }
        let baseline = viewMotion[.baseline]?.value ?? 0
        func x(_ day: Double) -> Double { rect.x + p.gutter + day / Double(days) * p.laneWidth - horizontalScroll }
        for phase in phases {
            let slot = phasePositions[phase.id]?.slot ?? phaseSlot(for: phase)
            let phaseRect = Rect(
                x(slot.start), y + 14, max(0.5, slot.duration) / Double(days) * p.laneWidth, 10)
            rows.append(row(.phase(phase.id), y, Rect(rect.x, y, rect.width, Metrics.rowHeight), bar: phaseRect))
            y += Metrics.rowHeight
            let expansion = max(0, phaseOpen[phase.id]?.value ?? 1)
            let clip = Rect(rect.x, y, rect.width, Double(phase.tasks.count) * Metrics.rowHeight * expansion)
            for t in phase.tasks {
                if expansion > 0 {
                    let pos = positions[t.id]
                    let s = pos?.start.value ?? t.start
                    let d = pos?.duration.value ?? t.duration
                    let ms = t.duration == 0
                    let bh = p.coarse ? 32.0 : 18 + 6 * baseline
                    let by = p.coarse ? 3.0 : 10.5 - 5.5 * baseline
                    let size = p.coarse ? 23.0 : 14.0
                    let bar =
                        ms
                        ? Rect(x(s) - size / 2, y + (p.coarse ? 8 : 13), size, size)
                        : Rect(x(s), y + by, max(0, d) / Double(days) * p.laneWidth, bh)
                    let grip =
                        ms
                        ? nil
                        : Rect(
                            bar.x + max(0, bar.width - (p.coarse ? 20 : 8)), bar.y, min(bar.width, p.coarse ? 20 : 8),
                            bar.height)
                    let born = taskBirth[t.id] ?? entranceAt
                    let scale =
                        born.map {
                            reducedMotion
                                ? 1 : UIFeedbackCurve.easeOut.value((lastTime - $0 - Double(order) * 0.05) / 0.45)
                        } ?? (entered ? 1 : 0)
                    rows.append(
                        row(
                            .task(t.id), y, clip, bar: bar, grip: grip, scale: scale,
                            opacity: min(1, max(0, expansion)), interactive: !closed.contains(phase.id)))
                    order += 1
                }
                y += Metrics.rowHeight
            }
            y = clip.y + clip.height
        }
        if overlays.contains(.workload) {
            rows.append(row(.workload, y, Rect(rect.x, y, rect.width, Metrics.rowHeight)))
            y += Metrics.rowHeight
            for owner in owners {
                rows.append(row(.owner(owner), y, Rect(rect.x, y, rect.width, Metrics.rowHeight)))
                y += Metrics.rowHeight
            }
        }
        var controls = p.controls.mapValues { Rect(rect.x + $0.x, rect.y + $0.y, $0.width, $0.height) }
        for r in rows {
            switch r.kind {
            case .phase(let id):
                controls[.phase(id)] = Rect(
                    r.label.x + 8, r.label.y + (Metrics.rowHeight - (p.coarse ? 36 : 18)) / 2, p.coarse ? 36 : 18,
                    p.coarse ? 36 : 18)
            case .task(let id):
                if let bar = r.bar { controls[.task(id)] = bar }
                if let grip = r.grip { controls[.resize(id)] = grip }
            default: break
            }
        }
        return Layout(
            bounds: Rect(rect.x, rect.y, rect.width, contentHeight),
            toolbar: Rect(rect.x, rect.y, rect.width, p.toolbarHeight),
            chart: Rect(rect.x, chartY, rect.width, 44 + bodyH), header: Rect(rect.x, chartY, rect.width, 44),
            body: Rect(rect.x, bodyY, rect.width, bodyH), laneViewport: lane,
            footer: Rect(rect.x, bodyY + bodyH + 8, rect.width, p.footerHeight),
            problems: Rect(rect.x, bodyY + bodyH + 8 + p.footerHeight, rect.width, p.problemHeight), gutter: p.gutter,
            laneWidth: p.laneWidth, contentWidth: p.contentWidth, horizontalMaximum: horizontalMaximum,
            controls: controls, rows: rows)
    }
}
