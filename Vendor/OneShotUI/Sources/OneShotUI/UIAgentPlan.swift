import Foundation

/// Controlled AgentPlan readout from OneShot UI 0.13.0, src/lib/ai.tsx,
/// commit 83a885a0c3893547752ca8f33aea8c3add2ede92. The host supplies each
/// step's status and optional displayed progress for its own spring animation.
public struct UIAgentPlan: Sendable {
    public enum Status: String, Sendable { case pending, active, done, failed }

    public struct Step: Sendable {
        public var label: String
        public var status: Status

        public init(_ label: String, status: Status = .pending) {
            self.label = label
            self.status = status
        }
    }

    public struct Row: Sendable {
        public let index: Int
        public let bounds, marker, text: Rect
        public let lines: [String]
    }

    public struct Layout: Sendable {
        public let bounds, heading, progress: Rect
        public let rows: [Row]
    }

    public var steps: [Step]
    public var completedCount: Int { steps.filter { $0.status == .done }.count }
    public var progress: Double { steps.isEmpty ? 0 : Double(completedCount) / Double(steps.count) }
    public var hasActiveStep: Bool { steps.contains { $0.status == .active } }

    public init(steps: [Step]) { self.steps = steps }
    public init(_ labels: [String]) { steps = labels.map { Step($0) } }

    public var summary: String {
        let progress = "Plan. \(completedCount) of \(steps.count) steps done."
        let rows = steps.map { $0.label + ", " + $0.status.rawValue }.joined(separator: ". ")
        return rows.isEmpty ? progress : progress + " " + rows + "."
    }

    public func height(width: Double) -> Double {
        layout(in: Rect(0, 0, width, 0)).bounds.height
    }

    public func layout(in rect: Rect) -> Layout {
        guard rect.isFinite, rect.width > 0 else {
            let empty = Rect(0, 0, 0, 0)
            return Layout(bounds: empty, heading: empty, progress: empty, rows: [])
        }
        let heading = Rect(rect.x, rect.y, rect.width, 16)
        let progress = Rect(rect.x, rect.y + 26, rect.width, 6)
        let textWidth = max(0, rect.width - 26)
        var y = rect.y + 42
        let rows = steps.enumerated().map { index, step in
            let lines = TextTypography.chunks(step.label, width: max(1, textWidth), size: 13, mono: false).map(\.text)
            let rowHeight = Double(max(1, lines.count)) * 20
            let row = Row(
                index: index, bounds: Rect(rect.x, y, rect.width, rowHeight),
                marker: Rect(rect.x, y + 3, 14, 14),
                text: Rect(rect.x + 26, y, textWidth, rowHeight), lines: lines)
            y += rowHeight + 8
            return row
        }
        let height = steps.isEmpty ? 32 : y - rect.y - 8
        return Layout(
            bounds: Rect(rect.x, rect.y, rect.width, height),
            heading: heading, progress: progress, rows: rows)
    }

    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, at time: Double = 0,
        displayedProgress: Double? = nil, reducedMotion: Bool = false,
        into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let geometry = layout(in: rect)
        let desired = displayedProgress.flatMap { $0.isFinite ? $0 : nil } ?? progress
        let fraction = reducedMotion ? progress : min(1, max(0, desired))
        list.commands.append(.clip(rect))
        list.text(
            "Plan", geometry.heading.x, geometry.heading.y, max(0, geometry.heading.width - 68), size: 12, ink: .muted)
        list.commands.append(.rightText(geometry.heading, "\(completedCount)/\(steps.count)", 12, .muted, false))
        list.commands.append(.rounded(geometry.progress, 3, .raised))
        if fraction > 0 {
            list.commands.append(
                .rounded(
                    Rect(geometry.progress.x, geometry.progress.y, geometry.progress.width * fraction, 6), 3, .success))
        }
        for row in geometry.rows where row.bounds.y < rect.y + rect.height && row.bounds.y + row.bounds.height > rect.y
        {
            let step = steps[row.index]
            switch step.status {
            case .pending:
                list.commands.append(.ellipse(row.marker.inset(4), .muted.opacity(0.55)))
            case .active:
                if reducedMotion {
                    list.commands.append(.icon(row.marker, .spinner, .accent))
                } else {
                    let angle = time.isFinite ? time.truncatingRemainder(dividingBy: 0.9) / 0.9 * 2 * Double.pi : 0
                    list.commands.append(.rotatedIcon(row.marker, .spinner, .accent, angle))
                }
            case .done:
                list.commands.append(.icon(row.marker, .check, .success))
            case .failed:
                list.commands.append(.icon(row.marker, .warning, .danger))
            }
            let ink: Ink = step.status == .pending || step.status == .done ? .muted : .text
            for (index, line) in row.lines.enumerated() {
                list.text(line, row.text.x, row.text.y + Double(index) * 20, row.text.width, size: 13, ink: ink)
            }
        }
        list.commands.append(.unclip)
        let visible = geometry.bounds.clipped(to: rect)
        if visible.width > 0, visible.height > 0 {
            list.hits.append(
                ControlRegion(visible, .choose, id, accessibility: .init(label: summary, role: .staticText)))
        }
    }
}

/// The four-step AiPlanDemo fixture in src/showcase/AISection.tsx at the same
/// reference revision. It opens midway through the plan and Replay starts over.
/// A hidden view discards its pending step timeout, exactly as the source does.
public struct UIAgentPlanDemo: Sendable {
    public static let labels = ["Read the brief", "Search 12 sources", "Compare findings", "Write summary"]
    public private(set) var current = 2
    private(set) var isVisible = false
    private var stepStartedAt: Double?
    private var lastTime: Double?

    public init() {}

    public var isFinished: Bool { current >= Self.labels.count }
    public var plan: UIAgentPlan {
        UIAgentPlan(
            steps: Self.labels.enumerated().map { index, label in
                .init(label, status: index < current ? .done : (index == current ? .active : .pending))
            })
    }
    public var statusText: String {
        guard !isFinished else { return "Done · summary ready" }
        return "Step \(current+1) of \(Self.labels.count): " + Self.labels[current].lowercased() + "…"
    }
    public var nextDeadline: Double? {
        guard isVisible, !isFinished, let stepStartedAt else { return nil }
        return stepStartedAt + stepDuration
    }
    private var stepDuration: Double { current.isMultiple(of: 2) ? 1.4 : 1.9 }

    public func isAnimating(reducedMotion: Bool = false) -> Bool {
        isVisible && !isFinished && !reducedMotion
    }

    public mutating func replay(at time: Double) {
        guard time.isFinite else { return }
        current = 0
        lastTime = time
        stepStartedAt = isVisible ? time : nil
    }

    /// Advances at most one step per call. The next step's delay begins when
    /// its state is presented, so delayed or hidden frames cannot skip steps.
    @discardableResult public mutating func advance(at time: Double, visible: Bool) -> Bool {
        guard time.isFinite, lastTime.map({ time >= $0 }) ?? true else { return false }
        lastTime = time
        isVisible = visible
        guard visible, !isFinished else {
            stepStartedAt = nil
            return false
        }
        guard let stepStartedAt else {
            self.stepStartedAt = time
            return false
        }
        guard time >= stepStartedAt + stepDuration else { return false }
        current += 1
        self.stepStartedAt = isFinished ? nil : time
        return true
    }
}
