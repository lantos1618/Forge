import Foundation

/// Native value/interaction owner for the pinned Gantt. Dates are civil values;
/// clocks, pointer capture and host focus are explicit inputs/effects.
public struct UIGantt: Sendable {
    public struct Task: Sendable, Equatable {
        public let id, name, owner: String
        public let start, duration, progress: Double
        public let color: Ink
        public init(
            _ id: String, _ name: String, start: Double, duration: Double, progress: Double, owner: String,
            color: Ink = .accent
        ) {
            self.id = id
            self.name = name
            self.start = start
            self.duration = duration
            self.progress = progress
            self.owner = owner
            self.color = color
        }
    }
    public struct Phase: Sendable, Equatable {
        public let id, name: String, tasks: [Task]
        public init(_ id: String, _ name: String, tasks: [Task]) {
            self.id = id
            self.name = name
            self.tasks = tasks
        }
    }
    public struct Dependency: Sendable, Equatable {
        public let before, after: String
        public init(_ before: String, _ after: String) {
            self.before = before
            self.after = after
        }
    }
    public struct Slot: Sendable, Equatable, Codable {
        public var start, duration: Double
        public init(start: Double, duration: Double) {
            self.start = start
            self.duration = duration
        }
        public var end: Double { start + duration }
    }
    struct SlotMotion: Sendable {
        var start, duration: UIFeedbackValue
        var slot: Slot { Slot(start: start.value, duration: duration.value) }
        var isAnimating: Bool { start.isAnimating || duration.isAnimating }

        init(_ slot: Slot) {
            start = UIFeedbackValue(slot.start)
            duration = UIFeedbackValue(slot.duration)
        }
        mutating func retarget(_ slot: Slot, at now: Double, snap: Bool) {
            start.retarget(slot.start, at: now, duration: 0.25, curve: .easeOut, snap: snap)
            duration.retarget(slot.duration, at: now, duration: 0.25, curve: .easeOut, snap: snap)
        }
        mutating func advance(at now: Double, snap: Bool) {
            start.advance(at: now, snap: snap)
            duration.advance(at: now, snap: snap)
        }
    }
    public struct Magnets: Sendable, Equatable {
        public var tasks, today: Bool
        public init(tasks: Bool = true, today: Bool = true) {
            self.tasks = tasks
            self.today = today
        }
    }
    public enum Overlay: String, CaseIterable, Sendable {
        case links, critical, baseline, workload
        public var label: String {
            switch self {
            case .links: return "Links"
            case .critical: return "Critical path"
            case .baseline: return "Baseline"
            case .workload: return "Workload"
            }
        }
    }
    public enum Control: Sendable, Hashable {
        case overlay(Overlay)
        case reset
        case phase(String)
        case task(String)
        case resize(String)
    }
    public enum Key: Sendable { case left, right }
    public enum DragMode: Sendable { case move, size }
    public enum Effect: Sendable {
        case capturePointer(Bool)
        case focus(Control)
        case scheduleChanged([String: Slot])
        case haptic
        case announcement(String)
    }
    public private(set) var phases: [Phase], dependencies: [Dependency], start: UICalendarDate, days: Int,
        today: Double?, people: [String: String], milestone: String?, magnets: Magnets?
    public private(set) var schedule: [String: Slot] = [:], edits: [String: Slot] = [:], problems: [String] = [],
        closed = Set<String>(), overlays = Set<Overlay>()
    private(set) var hoveredID: String?
    public private(set) var focusedID: String?
    private(set) var draggingID: String?
    public private(set) var guide: Double?
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    var horizontalScroll = 0.0, layoutRevision = 0, metricRevision = 0
    private(set) var revision = 0
    var slackMotion: [String: UIFeedbackValue] = [:]
    var phasePositions: [String: SlotMotion] = [:]
    var tasks: [Task] = [], byID: [String: Task] = [:], phaseFor: [String: String] = [:],
        predecessors: [String: [String]] = [:], successors: [String: [String]] = [:], topological: [String] = []
    var critical = Set<String>(), slacks: [String: Double] = [:], finalID: String?
    var effects: [Effect] = [], phaseOpen: [String: UIFeedbackValue] = [:],
        positions: [String: SlotMotion] = [:],
        viewMotion: [Overlay: UIFeedbackValue] = [:], edgeAlpha: [Int: UIFeedbackValue] = [:],
        spawnAlpha: [String: UIFeedbackValue] = [:]
    var taskBirth: [String: Double] = [:], connections: [String: ConnectionFlight] = [:]
    var entered = false, entranceAt: Double?, workloadAt: Double?, tooltipMotion = UIFeedbackValue(0),
        tooltipID: String?, tooltipPoint = (x: 0.0, y: 0.0, touch: false)
    var measuredWidths: [String: Double] = [:], measuredWraps: [String: [String]] = [:],
        fittedTexts: [String: String] = [:]
    var prepared: Prepared?, didInitialReveal = false
    private struct Drag: Sendable {
        let id: String, mode: DragMode, start, duration, dayWidth: Double, originX, originY: Double, at: [String: Slot]
        var magnetState = UIMagnet.State()
        var marks: [UIMagnet.Mark] = [], guides: [Double] = []
    }
    private struct Press: Sendable {
        let id: String, x, y, deadline: Double
        var moved = false, holdCancelled = false
    }
    private var drag: Drag?, press: Press?
    public init(
        phases: [Phase], dependencies: [Dependency], start: UICalendarDate, days: Int = 42, today: Double? = nil,
        people: [String: String] = [:], milestone: String? = nil, magnets: Magnets? = nil
    ) {
        self.phases = phases
        self.dependencies = dependencies
        self.start = start
        self.days = max(1, days)
        self.today = today.flatMap { $0.isFinite ? $0 : nil }
        self.people = people
        self.milestone = milestone
        self.magnets = magnets
        rebuildData()
        for phase in self.phases {
            phaseOpen[phase.id] = UIFeedbackValue(1)
            phasePositions[phase.id] = SlotMotion(phaseSlot(for: phase))
        }
        for t in tasks {
            positions[t.id] = SlotMotion(schedule[t.id]!)
            spawnAlpha[t.id] = UIFeedbackValue(0)
            slackMotion[t.id] = UIFeedbackValue(slacks[t.id] ?? 0)
        }
        for o in Overlay.allCases { viewMotion[o] = UIFeedbackValue(0) }
        for i in self.dependencies.indices { edgeAlpha[i] = UIFeedbackValue(0) }
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public var allTasks: [Task] { tasks }
    public var hasRevealed: Bool { entered }
    public var activeTaskID: String? { hoveredID }
    public var criticalTaskIDs: Set<String> { critical }
    public var finalTaskID: String? { finalID }
    public var isDragging: Bool { drag != nil }
    public var nextDeadline: Double? { press.flatMap { !$0.holdCancelled ? $0.deadline : nil } }
    public var hasTooltip: Bool { tooltipID != nil && tooltipMotion.value > 0 }
    public var isAnimating: Bool {
        visible
            && (entranceAt != nil || !taskBirth.isEmpty || connections.values.contains(where: { $0.isAnimating })
                || workloadAt != nil || tooltipMotion.isAnimating || slackMotion.values.contains(where: \.isAnimating)
                || phaseOpen.values.contains(where: \.isAnimating)
                || phasePositions.values.contains(where: \.isAnimating)
                || positions.values.contains(where: \.isAnimating)
                || viewMotion.values.contains(where: \.isAnimating) || edgeAlpha.values.contains(where: \.isAnimating)
                || spawnAlpha.values.contains(where: \.isAnimating))
    }
    public func slack(of id: String) -> Double { slacks[id] ?? 0 }
    public func task(_ id: String) -> Task? { byID[id] }
    public func isPhaseOpen(_ id: String) -> Bool { !closed.contains(id) }
    public var late: Double {
        guard let id = finalID, let t = byID[id], let s = schedule[id] else { return 0 }
        return s.end - t.start - t.duration
    }
    public var owners: [String] {
        var seen = Set<String>()
        return tasks.compactMap { seen.insert($0.owner).inserted ? $0.owner : nil }
    }
    public func dateLabel(_ day: Double) -> String {
        guard day.isFinite, abs(day) < Double(Int.max) / 2,
            let date = start.addingDays(Int((Double(start.day) + day).rounded(.towardZero)) - start.day)
        else { return "—" }
        return "\(date.day) " + Self.months[date.month - 1]
    }
    public func weekend(_ day: Int) -> Bool { (day % 7 + start.weekdayMonday + 7) % 7 >= 5 }
    public mutating func takeEffects() -> [Effect] {
        defer { effects.removeAll(keepingCapacity: true) }
        return effects
    }
    private mutating func rebuildData() {
        tasks = []
        byID = [:]
        phaseFor = [:]
        problems = []
        var phaseIDs = Set<String>()
        var clean: [Phase] = []
        for p in phases {
            guard phaseIDs.insert(p.id).inserted else {
                problems.append("Duplicate phase \"\(p.id)\" ignored")
                continue
            }
            var valid: [Task] = []
            for t in p.tasks {
                guard byID[t.id] == nil else {
                    problems.append("Duplicate task \"\(t.id)\" ignored")
                    continue
                }
                guard [t.start, t.duration, t.progress, t.start + t.duration].allSatisfy(\.isFinite), t.duration >= 0
                else {
                    problems.append("Invalid task \"\(t.id)\" ignored")
                    continue
                }
                tasks.append(t)
                byID[t.id] = t
                phaseFor[t.id] = p.id
                valid.append(t)
            }
            clean.append(.init(p.id, p.name, tasks: valid))
        }
        phases = clean
        edits = edits.filter { byID[$0.key] != nil }
        schedule = Dictionary(
            uniqueKeysWithValues: tasks.map { ($0.id, edits[$0.id] ?? Slot(start: $0.start, duration: $0.duration)) })
        predecessors = [:]
        successors = [:]
        var kept: [Dependency] = []
        func reaches(_ from: String, _ to: String) -> Bool {
            var stack = [from]
            var seen = Set<String>()
            while let id = stack.popLast() {
                if id == to { return true }
                if seen.insert(id).inserted { stack += successors[id] ?? [] }
            }
            return false
        }
        for edge in dependencies {
            let unknown = [edge.before, edge.after].filter { byID[$0] == nil }
            if !unknown.isEmpty {
                problems.append(
                    edge.before + " → " + edge.after + ": no task "
                        + unknown.map { "\"" + $0 + "\"" }.joined(separator: " or "))
                continue
            }
            if edge.before == edge.after || reaches(edge.after, edge.before) {
                problems.append(edge.before + " → " + edge.after + ": closes a cycle")
                continue
            }
            kept.append(edge)
            predecessors[edge.after, default: []].append(edge.before)
            successors[edge.before, default: []].append(edge.after)
        }
        dependencies = kept
        var degree = Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, predecessors[$0.id]?.count ?? 0) })
        var queue = tasks.filter { degree[$0.id] == 0 }.map(\.id)
        topological = []
        var cursor = 0
        while cursor < queue.count {
            let id = queue[cursor]
            cursor += 1
            topological.append(id)
            for next in successors[id] ?? [] {
                degree[next, default: 0] -= 1
                if degree[next] == 0 { queue.append(next) }
            }
        }
        finalID =
            milestone.flatMap { byID[$0] != nil ? $0 : nil } ?? tasks.reversed().first { $0.duration == 0 }?.id
            ?? tasks.last?.id
        deriveSchedule()
    }
    private mutating func deriveSchedule() {
        critical = []
        var current = finalID
        while let id = current, !critical.contains(id) {
            critical.insert(id)
            let ps = predecessors[id] ?? []
            current = ps.dropFirst().reduce(ps.first) { best, id in
                guard let best else { return id }
                return schedule[id]!.end > schedule[best]!.end ? id : best
            }
        }
        slacks = Dictionary(
            uniqueKeysWithValues: tasks.map { t in
                let ss = successors[t.id] ?? []
                return (
                    t.id, ss.isEmpty ? 0 : max(0, ss.compactMap { schedule[$0]?.start }.min()! - schedule[t.id]!.end)
                )
            })
    }
    public mutating func synchronize(phases: [Phase], dependencies: [Dependency], at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        cancelPointer(at: now)
        let oldDependencies = self.dependencies
        let oldConnections = connections
        let oldAlpha = edgeAlpha
        self.phases = phases
        self.dependencies = dependencies
        rebuildData()
        let phaseIDs = Set(self.phases.map(\.id))
        phasePositions = phasePositions.filter { phaseIDs.contains($0.key) }
        phaseOpen = phaseOpen.filter { phaseIDs.contains($0.key) }
        slackMotion = slackMotion.filter { byID[$0.key] != nil }
        spawnAlpha = spawnAlpha.filter { byID[$0.key] != nil }
        taskBirth = taskBirth.filter { byID[$0.key] != nil }
        connections = oldConnections.filter { $0.key.hasPrefix("spawn.") && byID[String($0.key.dropFirst(6))] != nil }
        edgeAlpha = [:]
        for (i, edge) in self.dependencies.enumerated() {
            if let old = oldDependencies.firstIndex(of: edge) {
                connections["edge.\(i)"] = oldConnections["edge.\(old)"]
                edgeAlpha[i] = oldAlpha[old]
            }
        }
        positions = positions.filter { byID[$0.key] != nil }
        for t in tasks {
            if positions[t.id] == nil {
                positions[t.id] = SlotMotion(schedule[t.id]!)
                if entered && visible && !reducedMotion { taskBirth[t.id] = now }
            }
            spawnAlpha[t.id] = spawnAlpha[t.id] ?? UIFeedbackValue(0)
        }
        for p in self.phases { phaseOpen[p.id] = phaseOpen[p.id] ?? UIFeedbackValue(closed.contains(p.id) ? 0 : 1) }
        if let hoveredID, byID[hoveredID] == nil {
            self.hoveredID = nil
            hideTooltip(at: now)
        }
        if let focusedID, byID[focusedID] == nil { self.focusedID = nil }
        revision += 1
        retargetPositions(at: now)
        retargetLinks(at: now)
    }
    func phaseSlot(for phase: Phase) -> Slot {
        let slots = phase.tasks.compactMap { schedule[$0.id] }
        let start = slots.map(\.start).min() ?? 0
        return Slot(start: start, duration: (slots.map(\.end).max() ?? start) - start)
    }
    private mutating func retargetPositions(at now: Double) {
        for phase in phases {
            let slot = phaseSlot(for: phase)
            var p = phasePositions[phase.id] ?? SlotMotion(slot)
            p.retarget(slot, at: now, snap: !visible)
            phasePositions[phase.id] = p
        }
        for t in tasks {
            guard let s = schedule[t.id], var p = positions[t.id] else { continue }
            p.retarget(s, at: now, snap: !visible || draggingID == t.id)
            positions[t.id] = p
            var slack = slackMotion[t.id] ?? UIFeedbackValue(slacks[t.id] ?? 0)
            slack.retarget(slacks[t.id] ?? 0, at: now, duration: 0.25, curve: .easeOut, snap: !visible)
            slackMotion[t.id] = slack
        }
    }
    private mutating func retargetLinks(at now: Double) {
        for (i, e) in dependencies.enumerated() {
            let lit =
                overlays.contains(.links) || hoveredID == e.before || hoveredID == e.after
                || (overlays.contains(.critical) && critical.contains(e.before) && critical.contains(e.after))
            var p = edgeAlpha[i] ?? UIFeedbackValue(0)
            p.retarget(lit ? 1 : 0, at: now, duration: 0.15, curve: .linear, snap: !visible || reducedMotion)
            edgeAlpha[i] = p
        }
        for t in tasks {
            var p = spawnAlpha[t.id] ?? UIFeedbackValue(0)
            p.retarget(hoveredID == t.id ? 1 : 0, at: now, duration: 0.2, curve: .linear, snap: !visible)
            spawnAlpha[t.id] = p
        }
    }
    @discardableResult public mutating func moveTo(
        _ id: String, start requested: Double, duration: Double, at now: Double
    ) -> Bool {
        guard accepts(now), requested.isFinite, duration.isFinite, let task = byID[id], let old = schedule[id] else {
            return false
        }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let d = task.duration == 0 ? 0 : max(1, min(Double(days) - requested, duration))
        let floor = max(0, (predecessors[id] ?? []).compactMap { schedule[$0]?.end }.max() ?? 0)
        let s = max(floor, min(Double(days) - max(1, d), requested))
        let next = Slot(start: s, duration: d)
        guard next != old else { return false }
        schedule[id] = next
        edits[id] = next
        // Source push() continues through a successor only when that successor
        // actually moved; it does not repair unrelated pre-existing overlaps.
        var frontier = Set(successors[id] ?? [])
        for next in topological where frontier.contains(next) {
            let need = (predecessors[next] ?? []).compactMap { schedule[$0]?.end }.max() ?? 0
            if var slot = schedule[next], slot.start < need {
                slot.start = need
                schedule[next] = slot
                edits[next] = slot
                frontier.formUnion(successors[next] ?? [])
            }
        }
        deriveSchedule()
        revision += 1
        retargetPositions(at: now)
        retargetLinks(at: now)
        effects.append(.scheduleChanged(schedule))
        return true
    }
    public mutating func reset(at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        edits = [:]
        for t in tasks { schedule[t.id] = Slot(start: t.start, duration: t.duration) }
        deriveSchedule()
        revision += 1
        retargetPositions(at: now)
        retargetLinks(at: now)
        effects.append(.scheduleChanged(schedule))
    }
    public mutating func toggle(_ overlay: Overlay, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if overlays.contains(overlay) { overlays.remove(overlay) } else { overlays.insert(overlay) }
        viewMotion[overlay]?.retarget(
            overlays.contains(overlay) ? 1 : 0, at: now,
            duration: overlay == .links || overlay == .workload ? 0.15 : 0.25, curve: .easeOut, snap: !visible)
        if overlay == .workload { workloadAt = overlays.contains(.workload) && visible && !reducedMotion ? now : nil }
        revision += 1
        retargetLinks(at: now)
    }
    public mutating func togglePhase(_ id: String, at now: Double) {
        guard accepts(now), phases.contains(where: { $0.id == id }) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if closed.contains(id) {
            let mounted = phaseOpen[id]?.isAnimating == true || (phaseOpen[id]?.value ?? 0) > 0
            closed.remove(id)
            if !mounted && entered && visible && !reducedMotion {
                for t in phases.first(where: { $0.id == id })?.tasks ?? [] { taskBirth[t.id] = now }
            }
        } else {
            closed.insert(id)
        }
        phaseOpen[id]?.retarget(closed.contains(id) ? 0 : 1, at: now, duration: 0.32, curve: .soft, snap: !visible)
        revision += 1
    }
    public mutating func focus(_ id: String?, at now: Double) {
        guard accepts(now), id == nil || (byID[id!] != nil && !closed.contains(phaseFor[id!] ?? "")) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        focusedID = id
        hoveredID = id
        hideTooltip(at: now)
        retargetLinks(at: now)
        if let id { reveal(id) }
    }
    public mutating func hover(
        _ id: String?, x: Double? = nil, y: Double? = nil, touch: Bool = false, showTooltip: Bool = true, at now: Double
    ) {
        guard accepts(now), id == nil || (byID[id!] != nil && !closed.contains(phaseFor[id!] ?? "")) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        hoveredID = id
        retargetLinks(at: now)
        if let id, showTooltip, let x, let y, x.isFinite, y.isFinite, drag == nil {
            let first = tooltipID == nil
            tooltipID = id
            tooltipPoint = (x, y, touch)
            if first {
                tooltipMotion.reset(1)
            } else {
                tooltipMotion.retarget(1, at: now, duration: 0.15, curve: .linear, snap: !visible)
            }
        } else {
            hideTooltip(at: now)
        }
    }
    public mutating func hideTooltip(at now: Double) {
        guard accepts(now) else { return }
        if now > lastTime { advance(at: now, visible: visible, reducedMotion: reducedMotion) }
        lastTime = now
        tooltipMotion.retarget(0, at: now, duration: 0.15, curve: .linear, snap: !visible)
    }
    public mutating func outside(at now: Double) { hover(nil, at: now) }
    @discardableResult public mutating func key(_ key: Key, task id: String, shift: Bool = false, at now: Double)
        -> Bool
    {
        guard let s = schedule[id], let t = byID[id], accepts(now) else { return false }
        let step = key == .right ? 1.0 : -1
        _ = moveTo(
            id, start: s.start + (shift && t.duration > 0 ? 0 : step),
            duration: s.duration + (shift && t.duration > 0 ? step : 0), at: now)
        return true
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        let snap = !visible || reducedMotion
        if visible, !entered {
            entered = true
            entranceAt = reducedMotion ? nil : now
        }
        let entranceDuration = 0.45 + Double(max(0, tasks.count - 1)) * 0.05
        if let at = entranceAt, snap || now - at >= entranceDuration { entranceAt = nil }
        if let at = workloadAt, snap || now - at >= 0.75 { workloadAt = nil }
        if snap {
            taskBirth.removeAll()
        } else {
            taskBirth = taskBirth.filter {
                byID[$0.key] != nil && now - $0.value < entranceDuration
            }
        }
        for id in connections.keys { connections[id]?.advance(at: now, snap: snap) }
        for id in slackMotion.keys { slackMotion[id]?.advance(at: now, snap: !visible) }
        for id in phasePositions.keys { phasePositions[id]?.advance(at: now, snap: !visible) }
        for id in phaseOpen.keys { phaseOpen[id]?.advance(at: now, snap: !visible) }
        for id in positions.keys { positions[id]?.advance(at: now, snap: !visible) }
        for key in viewMotion.keys { viewMotion[key]?.advance(at: now, snap: !visible) }
        for i in edgeAlpha.keys { edgeAlpha[i]?.advance(at: now, snap: snap) }
        for id in spawnAlpha.keys { spawnAlpha[id]?.advance(at: now, snap: !visible) }
        tooltipMotion.advance(at: now, snap: !visible)
        if !visible {
            cancelPointer(at: now)
            tooltipMotion.reset(0)
            tooltipID = nil
        }
        if let pending = press, !pending.holdCancelled, now >= pending.deadline, visible {
            press = nil
            beginDrag(pending.id, mode: .move, x: pending.x, y: pending.y, at: now)
            hoveredID = pending.id
            effects.append(.haptic)
            retargetLinks(at: now)
        }
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        outside(at: now)
        focusedID = nil
        cancelPointer(at: now)
        advance(at: now, visible: false, reducedMotion: reducedMotion)
    }
    public static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
}

extension UIGantt {
    /// Source touch body press waits380ms; the right-edge grip captures at once.
    /// Return true only when the host should capture immediately.
    @discardableResult public mutating func pointerDown(
        task id: String, mode: DragMode = .move, x: Double, y: Double, touch: Bool = false, button: Int = 0,
        at now: Double
    ) -> Bool {
        guard accepts(now), button == 0, x.isFinite, y.isFinite, byID[id] != nil, let phase = phaseFor[id],
            !closed.contains(phase), prepared != nil
        else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        hideTooltip(at: now)
        if touch, mode == .move {
            press = Press(id: id, x: x, y: y, deadline: now + 0.38)
            return false
        }
        beginDrag(id, mode: mode, x: x, y: y, at: now)
        return drag != nil
    }
    private mutating func beginDrag(_ id: String, mode: DragMode, x: Double, y: Double, at now: Double) {
        guard let slot = schedule[id], let p = prepared, p.laneWidth > 0 else { return }
        var g = Drag(
            id: id, mode: mode, start: slot.start, duration: slot.duration, dayWidth: p.laneWidth / Double(days),
            originX: x, originY: y, at: schedule)
        if let magnets {
            var excluded: Set<String> = [id]
            var stack = successors[id] ?? []
            while let next = stack.popLast() { if excluded.insert(next).inserted { stack += successors[next] ?? [] } }
            var targets: [(Double, String)] = []
            if magnets.tasks {
                for t in tasks where !excluded.contains(t.id) {
                    if let s = g.at[t.id] {
                        targets.append((s.start, "Start of " + t.name))
                        if s.duration != 0 { targets.append((s.end, "End of " + t.name)) }
                    }
                }
            }
            if magnets.today, let today { targets.append((today, UIStrings.Action.today)) }
            for (day, label) in targets {
                for offset in mode == .size || slot.duration == 0 ? [0] : [0, slot.duration] {
                    g.marks.append(.point(day - offset, label: label))
                    g.guides.append(day)
                }
            }
        }
        drag = g
        draggingID = id
        guide = nil
        if positions[id] != nil { positions[id] = SlotMotion(slot) }
        effects.append(.capturePointer(true))
        hideTooltip(at: now)
    }
    public mutating func pointerMove(x: Double, y: Double, option: Bool = false, at now: Double) {
        guard accepts(now), x.isFinite, y.isFinite else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if var press {
            if hypot(x - press.x, y - press.y) > 8 {
                press.moved = true
                press.holdCancelled = true
            }
            self.press = press
            return
        }
        guard var g = drag else { return }
        let raw = (g.mode == .size ? g.start + g.duration : g.start) + (x - g.originX) / g.dayWidth
        let value: Double
        if magnets != nil, !g.marks.isEmpty {
            let result = UIMagnet.resolve(
                raw, marks: g.marks, state: g.magnetState,
                options: .init(range: 0...Double(days), step: 1, pixels: g.dayWidth * Double(days)), at: now,
                bypass: option)
            g.magnetState = result.state
            value = result.value
            guide = result.snapped.flatMap { g.guides.indices.contains($0.index) ? g.guides[$0.index] : nil }
        } else {
            let dd = floor((x - g.originX) / g.dayWidth + 0.5)
            value = g.mode == .size ? g.start + g.duration + dd : g.start + dd
            guide = nil
        }
        drag = g
        guard let current = schedule[g.id] else { return }
        _ = moveTo(
            g.id, start: g.mode == .size ? current.start : value,
            duration: g.mode == .size ? value - current.start : current.duration, at: now)
    }
    public mutating func pointerUp(x: Double, y: Double, at now: Double) {
        guard accepts(now), x.isFinite, y.isFinite else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        if let press, !press.moved, drag == nil { hover(press.id, x: x, y: y, touch: true, at: now) }
        endPointer()
    }
    public mutating func cancelPointer(at now: Double) {
        guard accepts(now) else { return }
        if now > lastTime { advance(at: now, visible: visible, reducedMotion: reducedMotion) }
        lastTime = now
        endPointer()
    }
    private mutating func endPointer() {
        press = nil
        guard drag != nil else { return }
        drag = nil
        draggingID = nil
        guide = nil
        effects.append(.capturePointer(false))
    }
}
