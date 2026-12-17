import CoreText
import Foundation

public enum UIThinkingStatus: String, Sendable {
    case pending, active, done, failed
}

public struct UIThinkingStep: Sendable {
    public let title, detail: String
    public let sources: [String]
    public let duration: Double
    public var status: UIThinkingStatus

    public init(
        _ title: String, detail: String = "", sources: [String] = [], duration: Double = 1.2,
        status: UIThinkingStatus = .pending
    ) {
        self.title = title
        self.detail = detail
        self.sources = sources
        self.duration = duration.isFinite ? max(0, duration) : 1.2
        self.status = status
    }
}

/// Native ThinkingSteps from OneShot UI 0.13.0, src/lib/ai.tsx,
/// commit 83a885a0c3893547752ca8f33aea8c3add2ede92.
/// A host advances the clock only while visible and schedules animation frames.
public struct UIThinkingSteps: Sendable {
    public private(set) var steps: [UIThinkingStep]
    public let autoPlay, autoCollapse: Bool
    public let summary: String?
    public private(set) var current: Int
    public private(set) var elapsed = 0.0
    public private(set) var times: [Double] = []
    public private(set) var selectedIndex: Int?
    public private(set) var isOpen: Bool
    public private(set) var hasStarted = false
    public private(set) var isRunning = false
    public var completed: Bool { autoPlay && hasStarted && current >= steps.count }
    public var isAnimating: Bool {
        if !autoPlay { return isOpen && steps.contains { $0.status == .active } }
        return isRunning || (completed && autoCollapse && isOpen && tailElapsed < 1.4)
    }
    private var lastTime: Double?
    private var wasVisible = false
    private var tailElapsed = 0.0
    private let words: [[String]]
    private let durations: [Double]
    private let ends: [Double]
    private var preparedWidth: Double?
    private var prepared: [PreparedStep] = []
    private static let chipTextInset = 26.0  // 22 leading (including icon), 4 trailing
    private static let chipEntranceScale = 0.85

    private struct Chip: Sendable {
        let index: Int
        let rect: Rect
        let lines: [String]
    }
    private struct PreparedStep: Sendable {
        let lines: [(text: String, start: Int)]
        let chips: [Chip]
        let width, detailHeight: Double
    }
    public struct Layout: Sendable {
        public let bounds, header: Rect
        public let rows: [Rect]
        public let detail: Rect?
    }

    public init(
        steps: [UIThinkingStep], summary: String? = nil, defaultOpen: Bool = true,
        autoPlay: Bool = false, autoCollapse: Bool = false
    ) {
        self.steps = steps
        self.summary = summary
        self.autoPlay = autoPlay
        self.autoCollapse = autoCollapse
        isOpen = defaultOpen
        current = autoPlay ? -1 : steps.count
        words = steps.map { $0.detail.split(separator: " ").map(String.init) }
        durations = zip(steps, words).map {
            max($0.0.duration, Double($0.1.count) * 0.035 + Double($0.0.sources.count) * 0.22)
        }
        var total = 0.0
        ends = durations.map { duration in
            let next = total + duration
            total = next.isFinite ? next : Double.greatestFiniteMagnitude
            return total
        }
    }

    public var headerTitle: String {
        guard autoPlay else { return summary ?? "Thinking steps" }
        if isRunning { return "Thinking… " + seconds(elapsed, digits: 1) }
        if completed {
            return summary ?? "Thought for " + seconds(elapsed, digits: 0) + " · \(steps.count) "
                + (steps.count == 1 ? "step" : "steps")
        }
        return UIStrings.Status.thinking
    }

    public func status(at index: Int) -> UIThinkingStatus {
        guard steps.indices.contains(index) else { return .pending }
        if !autoPlay { return steps[index].status }
        if index < current { return .done }
        return index == current ? .active : .pending
    }

    public mutating func setStatus(_ status: UIThinkingStatus, at index: Int) {
        guard !autoPlay, steps.indices.contains(index) else { return }
        steps[index].status = status
    }

    public mutating func toggleOpen() { isOpen.toggle() }

    /// Completed steps remain inspectable while later work is still running.
    @discardableResult public mutating func selectCompleted(_ index: Int) -> Bool {
        guard autoPlay, steps.indices.contains(index), status(at: index) == .done,
            !steps[index].detail.isEmpty || !steps[index].sources.isEmpty
        else { return false }
        selectedIndex = selectedIndex == index ? nil : index
        return true
    }

    public mutating func replay(at time: Double, reducedMotion: Bool = false) {
        guard autoPlay, time.isFinite else { return }
        hasStarted = true
        current = 0
        elapsed = 0
        times = []
        selectedIndex = nil
        isOpen = true
        tailElapsed = 0
        lastTime = time
        wasVisible = true
        isRunning = !steps.isEmpty
        if reducedMotion || steps.isEmpty || ends.last == 0 { finishReducedMotion() }
    }

    /// Hidden intervals and the first frame after returning consume no run time.
    public mutating func advance(at time: Double, visible: Bool = true, reducedMotion: Bool = false) {
        guard time.isFinite, lastTime.map({ time >= $0 }) ?? true else { return }
        if autoPlay, !hasStarted, visible {
            replay(at: time, reducedMotion: reducedMotion)
            return
        }
        let difference = lastTime.map { time - $0 } ?? 0
        let delta = visible && wasVisible && difference.isFinite ? difference : 0
        lastTime = time
        wasVisible = visible
        guard autoPlay, hasStarted, visible else { return }
        if reducedMotion {
            if isRunning { finishReducedMotion() }
            if completed, autoCollapse { isOpen = false }
            return
        }
        if isRunning {
            let total = ends.last ?? 0
            let next = elapsed + delta
            let nextElapsed = min(total, next.isFinite ? next : total)
            let overflow = max(0, delta - (nextElapsed - elapsed))
            elapsed = nextElapsed
            current = ends.firstIndex(where: { $0 > elapsed }) ?? steps.count
            times = Array(durations.prefix(current))
            if current == steps.count {
                isRunning = false
                tailElapsed = overflow
            }
        } else if completed {
            tailElapsed += delta
        }
        if completed, autoCollapse, tailElapsed >= 1.4 { isOpen = false }
    }

    private mutating func finishReducedMotion() {
        current = steps.count
        times += Array(repeating: 0, count: max(0, steps.count - times.count))
        isRunning = false
        if autoCollapse {
            isOpen = false
            tailElapsed = 1.4
        }
    }

    private var shownIndex: Int? {
        if let selectedIndex { return selectedIndex }
        if steps.indices.contains(current) { return current }
        return completed && !steps.isEmpty ? steps.count - 1 : nil
    }

    public var visibleWordCount: Int {
        guard isRunning, let index = shownIndex, index == current else {
            return shownIndex.map { words[$0].count } ?? 0
        }
        return min(words[index].count, Int(min(Double(words[index].count), floor(stepElapsed / 0.035))))
    }

    public var visibleSourceCount: Int {
        guard let index = shownIndex else { return 0 }
        guard isRunning, index == current else { return steps[index].sources.count }
        let sourceTime = max(0, stepElapsed - Double(words[index].count) * 0.035)
        return min(steps[index].sources.count, Int(min(Double(steps[index].sources.count), floor(sourceTime / 0.22))))
    }

    private var stepElapsed: Double {
        guard steps.indices.contains(current) else { return 0 }
        return max(0, elapsed - (current > 0 ? ends[current - 1] : 0))
    }

    private func seconds(_ value: Double, digits: Int = 1) -> String {
        value.formatted(.number.precision(.fractionLength(digits))) + "s"
    }

    /// Prepare once after a width change so typing and spinner frames reuse
    /// measured wrapping and source-chip positions.
    public mutating func prepare(width: Double) {
        guard width.isFinite, width > 0, preparedWidth != width else { return }
        prepared = measure(width: width)
        preparedWidth = width
    }

    private func measured(width: Double) -> [PreparedStep] {
        preparedWidth == width ? prepared : measure(width: width)
    }

    private static func chipNaturalWidth(_ text: String) -> Double {
        let runs = [StyledTextRun(text, .muted)]
        func width(size: Double) -> Double {
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(TextTypography.attributed(runs, size: size, mono: false)), nil, nil,
                nil)
        }
        let normalizedEntrance = width(size: 11 * chipEntranceScale) / chipEntranceScale
        return ceil(max(width(size: 11), normalizedEntrance)) + chipTextInset
    }

    private func measure(width: Double) -> [PreparedStep] {
        let contentWidth = max(1, width - (autoPlay ? 44 : 54))
        return steps.enumerated().map { index, step in
            let detail = autoPlay ? words[index].joined(separator: " ") : step.detail
            let lines = detail.isEmpty ? [] : TextTypography.chunks(detail, width: contentWidth, size: 12, mono: false)
            var chips: [Chip] = []
            var x = 0.0
            var y = 0.0
            var rowHeight = 0.0
            for (sourceIndex, source) in step.sources.enumerated() {
                let chipWidth = min(contentWidth, Self.chipNaturalWidth(source))
                let textWidth = max(1, chipWidth - Self.chipTextInset)
                let smallScale = Self.chipEntranceScale
                // The system font's optical sizing is not a linear transform:
                // smaller point sizes can have wider glyphs after normalization.
                // Prepare stable breaks against both actual entrance and settled
                // faces, then retain those breaks throughout the uniform pop.
                let entranceLines = TextTypography.chunks(
                    source, width: textWidth * smallScale, size: 11 * smallScale, mono: false)
                let chipLines = entranceLines.flatMap {
                    TextTypography.chunks($0.text, width: textWidth, size: 11, mono: false).map(\.text)
                }
                let chipHeight = max(22, Double(chipLines.count) * 14 + 8)
                if x > 0, x + chipWidth > contentWidth {
                    x = 0
                    y += rowHeight + 4
                    rowHeight = 0
                }
                chips.append(Chip(index: sourceIndex, rect: Rect(x, y, chipWidth, chipHeight), lines: chipLines))
                x += chipWidth + 4
                rowHeight = max(rowHeight, chipHeight)
            }
            let chipHeight = chips.isEmpty ? 0 : y + rowHeight
            let detailHeight = Double(lines.count) * 17 + (chips.isEmpty ? 0 : 6 + chipHeight)
            return PreparedStep(lines: lines, chips: chips, width: contentWidth, detailHeight: detailHeight)
        }
    }

    public func expandedHeight(width: Double) -> Double {
        guard width.isFinite, width > 0 else { return 40 }
        let content = measured(width: width)
        if autoPlay {
            let maximumDetail: Double = content.map(\.detailHeight).max() ?? 0
            let detailSection: Double = max(36, maximumDetail + 38)
            return 40 + Double(steps.count) * 34 + detailSection + 12
        }
        return 40 + content.reduce(0) { $0 + 34 + $1.detailHeight } + 12
    }

    public func height(width: Double) -> Double { isOpen ? expandedHeight(width: width) : 40 }

    public func layout(in rect: Rect) -> Layout {
        guard rect.isFiniteAndNonEmpty else {
            let zero = Rect(0, 0, 0, 0)
            return Layout(bounds: zero, header: zero, rows: [], detail: nil)
        }
        let content = measured(width: rect.width)
        var y = rect.y + 40
        let rows = content.map { step in
            let height = 34 + (autoPlay ? 0 : step.detailHeight)
            defer { y += height }
            return Rect(rect.x + 12, y, max(0, rect.width - 24), height)
        }
        let panel =
            autoPlay
            ? Rect(rect.x + 12, y, max(0, rect.width - 24), max(36, (content.map(\.detailHeight).max() ?? 0) + 38))
            : nil
        return Layout(
            bounds: Rect(rect.x, rect.y, rect.width, expandedHeight(width: rect.width)),
            header: Rect(rect.x, rect.y, rect.width, 40), rows: rows, detail: panel)
    }

    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, at time: Double = 0,
        reducedMotion: Bool = false, focused: String? = nil,
        openProgress: Double? = nil, into list: inout L
    ) {
        let geometry = layout(in: rect)
        guard geometry.bounds.width > 0, geometry.bounds.height > 0 else { return }
        let supplied = openProgress ?? (isOpen ? 1 : 0)
        let progress = supplied.isFinite ? min(1, max(0, supplied)) : (isOpen ? 1 : 0)
        let content = measured(width: rect.width)
        let body = Rect(rect.x, rect.y + 40, rect.width, max(0, geometry.bounds.height - 40) * progress).clipped(
            to: rect)
        let bounds = Rect(rect.x, rect.y, rect.width, min(rect.height, 40 + body.height))
        list.commands.append(.clip(rect))
        list.commands.append(.rounded(bounds, 8, .raised.opacity(0.5)))
        list.commands.append(.roundedStroke(bounds.inset(0.5), 8, 1, .line))
        let headerID = id + ".header"
        list.commands.append(.icon(Rect(rect.x + 12, rect.y + 13, 14, 14), .star, .muted))
        list.text(headerTitle, rect.x + 34, rect.y + 12, max(0, rect.width - 64), size: 12, ink: .muted)
        if isRunning, !reducedMotion, time.isFinite {
            let shimmerWidth = 56.0
            let travel = max(0, rect.width - 64) + shimmerWidth
            let x = rect.x + 34 + time.truncatingRemainder(dividingBy: 2) / 2 * travel - shimmerWidth
            list.commands.append(.clip(Rect(x, rect.y + 10, shimmerWidth, 22)))
            list.text(
                headerTitle, rect.x + 34, rect.y + 12, max(0, rect.width - 64), size: 12, ink: .text.opacity(0.75))
            list.commands.append(.unclip)
        }
        list.commands.append(
            .rotatedIcon(
                Rect(rect.x + rect.width - 24, rect.y + 14, 12, 12), .chevronDown, .muted,
                -Double.pi / 2 * (1 - progress)))
        UIControls.focus(geometry.header, state: focused == headerID ? .focused : .normal, into: &list)
        let header = ControlRegion<L.Action>(
            geometry.header.clipped(to: rect), .choose, headerID,
            accessibility: .init(label: headerTitle, expanded: isOpen))
        list.hits.append(header)
        guard body.width > 0, body.height > 0 else {
            list.commands.append(.unclip)
            return
        }
        list.commands.append(.clip(body))
        for (index, row) in geometry.rows.enumerated() where row.y + row.height > body.y && row.y < body.y + body.height
        {
            let step = steps[index]
            let status = status(at: index)
            let marker = Rect(row.x + 1, row.y + 8, 16, 16)
            if index + 1 < steps.count {
                let start = row.y + 26
                let end = row.y + row.height + 8
                list.commands.append(.line(row.x + 9, start, row.x + 9, end, 1.5, .line))
                if status == .done {
                    let finishedAt = index < ends.count ? ends[index] : 0
                    let fill =
                        autoPlay && !reducedMotion && isRunning ? min(1, max(0, (elapsed - finishedAt) / 0.3)) : 1
                    list.commands.append(.line(row.x + 9, start, row.x + 9, start + (end - start) * fill, 1.5, .muted))
                }
            }
            switch status {
            case .done: list.commands.append(.icon(marker, .check, .success))
            case .failed: list.commands.append(.icon(marker, .warning, .danger))
            case .active:
                let angle =
                    reducedMotion || !time.isFinite
                    ? 0 : time.truncatingRemainder(dividingBy: 0.9) / 0.9 * 2 * Double.pi
                list.commands.append(.rotatedIcon(marker, .spinner, .accent, angle))
            case .pending: list.commands.append(.ellipse(marker.inset(4), .muted.opacity(0.55)))
            }
            let title = Rect(row.x + 30, row.y + 8, max(0, row.width - 72), 20)
            list.text(step.title, title.x, title.y, title.width, size: 12, ink: status == .pending ? .muted : .text)
            if times.indices.contains(index) {
                list.commands.append(
                    .rightText(
                        Rect(row.x + row.width - 38, row.y + 9, 38, 18), seconds(times[index]), 10, .muted, false))
            }
            let button = Rect(row.x + 26, row.y, max(0, row.width - 26), 34)
            let value = id + ".step.\(index)"
            if autoPlay, status == .done, body.contains(button) {
                UIControls.focus(button, state: focused == value ? .focused : .normal, into: &list)
                let hit = ControlRegion<L.Action>(
                    button, .choose, value,
                    accessibility: .init(
                        label: step.title, help: "Show completed step details.", expanded: shownIndex == index))
                list.hits.append(hit)
            } else if body.contains(button) {
                let state =
                    status == .active
                    ? "In progress"
                    : (status == .done ? "Completed" : (status == .failed ? UIStrings.Status.failed : "Upcoming"))
                let hit = ControlRegion<L.Action>(
                    button, .choose, state,
                    accessibility: .init(label: step.title, help: step.detail, role: .staticText))
                list.hits.append(hit)
            }
            if !autoPlay {
                drawDetail(
                    content[index], step: step, origin: UIChartVertex(row.x + 30, row.y + 31),
                    visibleCharacters: nil, sourceCount: step.sources.count, sourceProgress: 1, visibleIn: body,
                    into: &list)
            }
        }
        if let panel = geometry.detail, panel.y + panel.height > body.y, panel.y < body.y + body.height {
            list.commands.append(.rounded(panel, 6, .panel))
            if let index = shownIndex {
                let step = steps[index]
                let prepared = content[index]
                list.text(step.title, panel.x + 10, panel.y + 8, max(0, panel.width - 20), size: 11, ink: .muted)
                let live = isRunning && index == current
                let prefix = live ? words[index].prefix(visibleWordCount).joined(separator: " ") : nil
                let sourceProgress =
                    live && !reducedMotion
                    ? min(
                        1,
                        max(
                            0,
                            (stepElapsed - Double(words[index].count) * 0.035 - Double(max(0, visibleSourceCount))
                                * 0.22) / 0.22)) : 1
                drawDetail(
                    prepared, step: step, origin: UIChartVertex(panel.x + 10, panel.y + 28),
                    visibleCharacters: prefix.map { ($0 as NSString).length }, sourceCount: visibleSourceCount,
                    sourceProgress: sourceProgress, visibleIn: body, into: &list)
                let detail = prefix ?? step.detail
                let detailRegion = Rect(panel.x + 10, panel.y + 28, max(0, panel.width - 20), max(0, panel.height - 38))
                if !detail.isEmpty, body.contains(detailRegion) {
                    list.hits.append(
                        ControlRegion(
                            detailRegion, .choose, id + ".detail",
                            accessibility: .init(label: step.title + ", " + detail, role: .staticText)))
                }
            } else {
                let message = steps.isEmpty ? "No reasoning steps." : "Starts when it scrolls into view."
                list.text(message, panel.x + 10, panel.y + 10, max(0, panel.width - 20), size: 12, ink: .muted)
            }
        }
        list.commands.append(.unclip)
        list.commands.append(.unclip)
    }

    private func drawDetail<L: ControlDrawing>(
        _ prepared: PreparedStep, step: UIThinkingStep, origin: UIChartVertex,
        visibleCharacters: Int?, sourceCount: Int, sourceProgress: Double,
        visibleIn viewport: Rect,
        into list: inout L
    ) {
        for (index, line) in prepared.lines.enumerated() {
            let y = origin.y + Double(index) * 17
            guard y + 20 > viewport.y, y < viewport.y + viewport.height else { continue }
            let text: String
            if let visibleCharacters {
                let source = line.text as NSString
                let length = min(source.length, max(0, visibleCharacters - line.start))
                text = source.substring(to: length)
            } else {
                text = line.text
            }
            if !text.isEmpty { list.text(text, origin.x, y, prepared.width, size: 12, ink: .muted) }
        }
        let sourceY = origin.y + Double(prepared.lines.count) * 17 + 6
        for chip in prepared.chips where chip.index < sourceCount {
            let alpha = chip.index == sourceCount - 1 ? sourceProgress : 1
            let scale = Self.chipEntranceScale + (1 - Self.chipEntranceScale) * alpha
            let base = Rect(origin.x + chip.rect.x, sourceY + chip.rect.y, chip.rect.width, chip.rect.height)
            guard base.y + base.height > viewport.y, base.y < viewport.y + viewport.height else { continue }
            let box = Rect(
                base.x + (base.width - base.width * scale) / 2, base.y + (base.height - base.height * scale) / 2,
                base.width * scale, base.height * scale)
            list.commands.append(.roundedStroke(box, box.height / 2, scale, .line.opacity(alpha)))
            list.commands.append(
                .icon(Rect(box.x + 7 * scale, box.y + 6 * scale, 10 * scale, 10 * scale), .note, .muted.opacity(alpha)))
            for (index, line) in chip.lines.enumerated() {
                list.text(
                    line, box.x + 22 * scale, box.y + (4 + Double(index) * 14) * scale,
                    max(0, (chip.rect.width - Self.chipTextInset) * scale), size: 11 * scale, ink: .muted.opacity(alpha)
                )
            }
            if viewport.contains(base) {
                list.hits.append(
                    ControlRegion(
                        base, .choose, step.sources[chip.index],
                        accessibility: .init(label: "Source, " + step.sources[chip.index], role: .staticText)))
            }
        }
    }
}
