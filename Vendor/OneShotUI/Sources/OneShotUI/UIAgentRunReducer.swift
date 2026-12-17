import Foundation

/// Indexed stream fold. The host owns delivery, clocks, cancellation and presentation commits.
public struct UIAgentRunReducer: Sendable {
    public private(set) var run: UIAgentRun?
    private var spanIndex: [String: Int] = [:], eventIDs: Set<String> = []
    public init(run: UIAgentRun? = nil) { reset(run) }
    public mutating func reset(_ run: UIAgentRun? = nil) {
        self.run = run
        rebuild()
    }
    private mutating func rebuild() {
        spanIndex = [:]
        eventIDs = []
        guard let run else { return }
        for (i, s) in run.spans.enumerated() { spanIndex[s.id] = i }
        eventIDs = Set(run.events.map(\.id))
    }
    public mutating func apply(_ updates: [UIAgentRun.Update], nowMs: Double) {
        for e in updates { apply(e, nowMs: nowMs) }
    }
    public mutating func apply(_ update: UIAgentRun.Update, nowMs: Double) {
        if case .snapshot(let snapshot) = update {
            reset(snapshot.sanitized())
            return
        }
        if run == nil { run = .init(startedAt: update.timeMs ?? arFinite(nowMs) ?? 0) }
        switch update {
        case .runStart(let at, let id, let name, let attrs):
            if let id { run!.id = id }
            if let name { run!.name = arCap(name, UIAgentRun.Limits.nameChars) }
            let t = arFinite(at) ?? run!.startedAt
            run!.startedAt = run!.spans.isEmpty ? t : min(run!.startedAt, t)
            run!.endedAt = nil
            run!.status = .running
            run!.attributes.merge(arAttrs(attrs)) { _, new in new }
        case .spanStart(let raw, let fields):
            let existing = spanIndex[raw.id]
            let old = existing.map { run!.spans[$0] }
            guard old != nil || run!.spans.count < UIAgentRun.Limits.spans else { return }
            var s = raw.sanitized()
            if old == nil && !fields.contains(.startMs) { s.startMs = run!.startedAt }
            if let old {
                var attrs = old.attributes
                attrs.merge(s.attributes) { _, new in new }
                s.attributes = attrs
                s.parentId = s.parentId ?? old.parentId
                s.endMs = s.endMs ?? old.endMs
                s.model = s.model ?? old.model
                s.tokens = s.tokens ?? old.tokens
                s.costUsd = s.costUsd ?? old.costUsd
                s.error = s.error ?? old.error
                if !fields.contains(.kind) { s.kind = old.kind }
                if !fields.contains(.name) { s.name = old.name }
                if !fields.contains(.startMs) { s.startMs = old.startMs }
                if !fields.contains(.status) { s.status = old.status }
            }
            if let existing {
                run!.spans[existing] = s
            } else {
                spanIndex[s.id] = run!.spans.count
                run!.spans.append(s)
            }
            run!.startedAt = min(run!.startedAt, s.startMs)
            if s.kind == .agent && old?.kind != .agent { handoff(s) }
            if s.status == .error { upsert(errorEvent(s, at: s.endMs ?? s.startMs)) }
        case .spanUpdate(let id, let patch):
            guard let i = spanIndex[id] else { return }
            let was = run!.spans[i].kind
            applyPatch(patch, to: &run!.spans[i])
            let s = run!.spans[i]
            if s.kind == .agent && was != .agent { handoff(s) }
        case .spanEnd(let id, let time, let status, let patch):
            guard let i = spanIndex[id] else { return }
            let start = run!.spans[i].startMs
            run!.spans[i].endMs = max(start, arFinite(time) ?? start)
            run!.spans[i].status = status == .running ? .ok : status ?? ((patch.error?.isEmpty == false) ? .error : .ok)
            applyPatch(patch, to: &run!.spans[i])
            let s = run!.spans[i]
            if s.status == .error { upsert(errorEvent(s, at: s.endMs ?? start)) }
        case .event(let e): upsert(e.sanitized())
        case .runEnd(let at, let status):
            let t = arFinite(at) ?? arFinite(nowMs) ?? run!.latestMs
            let closing: UIAgentRun.Status = status == .cancelled || status == .error ? .cancelled : .ok
            for i in run!.spans.indices {
                if run!.spans[i].endMs == nil || run!.spans[i].status == .running {
                    let s = run!.spans[i]
                    run!.spans[i].endMs = max(s.startMs, s.endMs ?? t)
                    if s.status == .running { run!.spans[i].status = closing }
                }
            }
            run!.status =
                status == .running ? .ok : status ?? (run!.roots.contains { $0.status == .error } ? .error : .ok)
            run!.endedAt = max(run!.startedAt, t)
        case .snapshot: break
        }
    }
    private mutating func handoff(_ s: UIAgentRun.Span) {
        let id = "handoff:" + s.id
        guard !eventIDs.contains(id) else { return }
        var previous: UIAgentRun.Span?
        for x in run!.spans where x.id != s.id && x.kind == .agent && x.startMs <= s.startMs {
            if previous == nil || x.startMs >= previous!.startMs { previous = x }
        }
        guard let previous else { return }
        upsert(
            .init(
                id: id, kind: .handoff, atMs: s.startMs, label: previous.name + " → " + s.name, spanId: s.id,
                attributes: ["from": .string(previous.id), "to": .string(s.id)]))
    }
    private mutating func upsert(_ event: UIAgentRun.Event) {
        if eventIDs.contains(event.id) {
            run!.events.removeAll { $0.id == event.id }
        } else {
            guard run!.events.count < UIAgentRun.Limits.events else { return }
            eventIDs.insert(event.id)
        }
        var lo = 0
        var hi = run!.events.count
        while lo < hi {
            let m = lo + (hi - lo) / 2
            if run!.events[m].atMs <= event.atMs { lo = m + 1 } else { hi = m }
        }
        run!.events.insert(event, at: lo)
    }
    private func errorEvent(_ s: UIAgentRun.Span, at: Double) -> UIAgentRun.Event {
        .init(id: "error:" + s.id, kind: .error, atMs: at, label: s.name, spanId: s.id, detail: s.error)
    }
}
private func applyPatch(_ p: UIAgentRun.Patch, to s: inout UIAgentRun.Span) {
    if let kind = p.kind { s.kind = kind }
    if let name = p.name, !name.isEmpty { s.name = arCap(name, UIAgentRun.Limits.nameChars) }
    if let model = p.model, !model.isEmpty { s.model = arCap(model, UIAgentRun.Limits.modelChars) }
    if let t = p.tokens { s.tokens = .init(input: t.input, output: t.output, cached: t.cached) }
    if let cost = p.costUsd { s.costUsd = arFinite(cost) }
    if let error = p.error, !error.isEmpty { s.error = arCap(error, UIAgentRun.Limits.textChars) }
    if let attrs = p.attributes { s.attributes.merge(arAttrs(attrs)) { _, new in new } }
}
extension UIAgentRun {
    public func sanitized() -> Self {
        Self(
            id: id, name: name, startedAt: startedAt, endedAt: endedAt, status: status,
            spans: spans.prefix(Limits.spans).map { $0.sanitized() },
            events: events.prefix(Limits.events).map { $0.sanitized() }, attributes: attributes)
    }
    public func applying(_ update: Update, nowMs: Double) -> Self {
        var r = UIAgentRunReducer(run: self)
        r.apply(update, nowMs: nowMs)
        return r.run ?? self
    }
    public static func fromEvents(_ updates: [Update], initial: Self? = nil, nowMs: Double = 0) -> Self? {
        var r = UIAgentRunReducer(run: initial)
        r.apply(updates, nowMs: nowMs)
        return r.run
    }
}
extension UIAgentRun.Span {
    func sanitized() -> Self {
        .init(
            id: id, parentId: parentId, kind: kind, name: name, model: model, startMs: startMs, endMs: endMs,
            status: status, tokens: tokens.map { .init(input: $0.input, output: $0.output, cached: $0.cached) },
            costUsd: costUsd, error: error, attributes: attributes)
    }
}
extension UIAgentRun.Event {
    func sanitized() -> Self {
        .init(id: id, kind: kind, atMs: atMs, label: label, spanId: spanId, detail: detail, attributes: attributes)
    }
}

/// Caller-clock replay: advance delivers only due updates. No task or timer is created.
public struct UIAgentRunReplay: Sendable {
    private var items: [(deadline: Double, update: UIAgentRun.Update)] = []
    private var index = 0
    public private(set) var isCancelled = false
    public var isFinished: Bool { isCancelled || index >= items.count }
    public var nextDeadlineMs: Double? { isFinished ? nil : items[index].deadline }
    public init(source: UIAgentRun, speed: Double = 1, rebase: Bool = true, nowMs: Double) {
        self.init(updates: source.updates(), speed: speed, rebase: rebase, nowMs: nowMs)
    }
    public init(updates: [UIAgentRun.Update], speed: Double = 1, rebase: Bool = true, nowMs: Double) {
        let k = speed.isFinite && speed > 0 ? speed : 1
        let base = arFinite(nowMs) ?? 0
        let from = updates.compactMap(\.timeMs).min() ?? base
        items = updates.map { e in
            let deadline = arSum(base, ((e.timeMs ?? from) - from) / k)
            return (deadline, rebase ? arShift(e) { arSum(base, ($0 - from) / k) } : e)
        }
    }
    public mutating func cancel() { isCancelled = true }
    public mutating func advance(nowMs: Double) -> [UIAgentRun.Update] {
        guard nowMs.isFinite, !isCancelled else { return [] }
        var result: [UIAgentRun.Update] = []
        while index < items.count, items[index].deadline <= nowMs + 4 {
            result.append(items[index].update)
            index += 1
        }
        return result
    }
}
func arShift(_ e: UIAgentRun.Update, transform f: (Double) -> Double) -> UIAgentRun.Update {
    func shiftSpan(_ span: UIAgentRun.Span) -> UIAgentRun.Span {
        var span = span
        span.startMs = f(span.startMs)
        span.endMs = span.endMs.map(f)
        return span
    }
    func shiftEvent(_ event: UIAgentRun.Event) -> UIAgentRun.Event {
        var event = event
        event.atMs = f(event.atMs)
        return event
    }
    switch e {
    case .runStart(let t, let id, let name, let attrs):
        return .runStart(at: f(t), id: id, name: name, attributes: attrs)
    case .runEnd(let t, let s): return .runEnd(at: f(t), status: s)
    case .spanStart(let span, let fields): return .spanStart(shiftSpan(span), fields: fields)
    case .spanEnd(let id, let t, let status, let patch):
        return .spanEnd(id: id, endMs: f(t), status: status, patch: patch)
    case .event(let event): return .event(shiftEvent(event))
    case .snapshot(var r):
        r.startedAt = f(r.startedAt)
        r.endedAt = r.endedAt.map(f)
        r.spans = r.spans.map(shiftSpan)
        r.events = r.events.map(shiftEvent)
        return .snapshot(r)
    case .spanUpdate: return e
    }
}
