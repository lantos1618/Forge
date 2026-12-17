import Foundation

/// Incremental UTF-8 + NDJSON/SSE framing with UTF-16 line limits. Call finish on EOF.
/// The owner cancels its underlying reader when `ended` becomes true or the consumer leaves.
public struct UIAgentRunStreamParser: Sendable {
    public enum Mode: Sendable, Equatable { case ndjson, sse }
    public var mode: Mode? {
        switch framing.mode {
        case .ndjson: return .ndjson
        case .sse: return .sse
        case nil: return nil
        }
    }
    public private(set) var ended = false
    private var framing = UIStreamFraming(maxChars: UIAgentRun.Limits.lineChars, policy: .agentRun)
    private var line = "", lineLength = 0, dropping = false
    private var pendingBytes: [UInt8] = [], decodedBytesStarted = false
    public init() {}
    public mutating func append(_ text: String) -> [UIAgentRunJSON] {
        guard !ended else { return [] }
        var out: [UIAgentRunJSON] = []
        let maxChars = framing.maxChars
        // Iterating Unicode scalars preserves CRLF and counts JS-compatible UTF-16 units.
        for scalar in text.unicodeScalars {
            if ended { break }
            if scalar.value == 10 {
                if dropping { framing.discardEvent() } else { out += decode(framing.consume(line)) }
                line = ""
                lineLength = 0
                dropping = false
            } else if !dropping {
                lineLength += scalar.value > 0xFFFF ? 2 : 1
                if lineLength > maxChars && !(scalar.value == 13 && lineLength == maxChars + 1) {
                    line = ""
                    dropping = true
                } else {
                    line.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }
    public mutating func append(_ bytes: Data) -> [UIAgentRunJSON] { append(bytes: Array(bytes)) }
    public mutating func append(bytes: [UInt8]) -> [UIAgentRunJSON] {
        guard !ended else { return [] }
        pendingBytes += bytes
        // Keep only a possibly incomplete trailing UTF-8 sequence. Invalid complete bytes use replacement.
        var boundary = pendingBytes.count
        if !pendingBytes.isEmpty {
            var start = pendingBytes.count - 1
            while start > 0, pendingBytes[start] & 0xC0 == 0x80 { start -= 1 }
            let lead = pendingBytes[start]
            let expected =
                lead < 0x80 ? 1 : lead & 0xE0 == 0xC0 ? 2 : lead & 0xF0 == 0xE0 ? 3 : lead & 0xF8 == 0xF0 ? 4 : 1
            if pendingBytes.count - start < expected { boundary = start }
        }
        var text = String(decoding: pendingBytes.prefix(boundary), as: UTF8.self)
        pendingBytes = Array(pendingBytes.dropFirst(boundary))
        if !text.isEmpty && !decodedBytesStarted {
            decodedBytesStarted = true
            if text.first == "\u{FEFF}" { text.removeFirst() }
        }
        return append(text)
    }
    public mutating func finish() -> [UIAgentRunJSON] {
        guard !ended else { return [] }
        var out = append(String(decoding: pendingBytes, as: UTF8.self))
        pendingBytes.removeAll()
        if !dropping && !line.isEmpty { out += decode(framing.consume(line)) }
        line = ""
        lineLength = 0
        if !ended { out += decode(framing.finish()) }
        ended = true
        return out
    }
    public mutating func cancel() {
        ended = true
        pendingBytes.removeAll()
        line = ""
        framing.discardEvent()
    }
    private mutating func decode(_ frame: UIStreamFraming.Frame?) -> [UIAgentRunJSON] {
        guard case .payload(let text) = frame else { return [] }
        if framing.mode == .sse, text.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" {
            ended = true
            return []
        }
        return (try? UIAgentRunJSON(text: text)).map { [$0] } ?? []
    }
}

/// Source identity tokens prevent an old stream/poll from changing a newly selected run.
/// Effects describe work to the owner; this type performs no I/O, scheduling, tasks or callbacks.
public struct UIAgentRunStreamState: Sendable {
    public enum Status: String, Sendable { case idle, connecting, live, done, error }
    public enum Failure: Error, Sendable, Equatable {
        case closedEarly(UIAgentRun)
        case source(String)
    }
    public enum Effect: Sendable, Equatable {
        case cancelSource(UInt64)
        case requestCommit
        case poll(source: UInt64, deadlineMs: Double)
        case reportError(Failure)
    }
    public private(set) var reducer: UIAgentRunReducer, status: Status = .idle, error: Failure?, closedEarly = false
    private(set) var generation: UInt64 = 0
    public var run: UIAgentRun? { reducer.run }
    public var endOnClose: Bool
    private var effects: [Effect] = [], active = false, commitPending = false, pollMisses = 0
    public init(initial: UIAgentRun? = nil, endOnClose: Bool = true) {
        reducer = .init(run: initial)
        self.endOnClose = endOnClose
    }
    @discardableResult public mutating func begin(initial: UIAgentRun? = nil) -> UInt64 {
        pollMisses = 0
        replaceSource(with: initial, status: .connecting)
        return generation
    }
    @discardableResult public mutating func beginPolling(initial: UIAgentRun? = nil, nowMs: Double) -> UInt64 {
        let source = begin(initial: initial)
        effects.append(.poll(source: source, deadlineMs: arFinite(nowMs) ?? 0))
        return source
    }
    public mutating func show(_ run: UIAgentRun?) {
        replaceSource(with: run, status: run.map { $0.status == .running ? .live : .done } ?? .idle)
    }
    private mutating func replaceSource(with run: UIAgentRun?, status: Status) {
        if active { effects.append(.cancelSource(generation)) }
        active = status == .connecting
        generation &+= 1
        reducer.reset(run)
        self.status = status
        error = nil
        closedEarly = false
        requestCommit()
    }
    public mutating func push(_ events: [UIAgentRun.Update], nowMs: Double) {
        reducer.apply(events, nowMs: nowMs)
        requestCommit()
    }
    public mutating func reset(_ run: UIAgentRun? = nil) {
        reducer.reset(run)
        requestCommit()
    }
    public mutating func receive(_ events: [UIAgentRun.Update], source: UInt64, nowMs: Double) {
        guard accepts(source), !events.isEmpty else { return }
        status = .live
        push(events, nowMs: nowMs)
    }
    public mutating func receive(_ item: UIAgentRunJSON, source: UInt64, nowMs: Double) {
        receive(UIAgentRunWire.mapItem(item), source: source, nowMs: nowMs)
    }
    public mutating func finish(source: UInt64, nowMs: Double) {
        guard accepts(source) else { return }
        guard let run, run.status == .running else {
            completeSource()
            return
        }
        if endOnClose { reducer.apply(.runEnd(at: run.latestMs, status: .cancelled), nowMs: nowMs) }
        closedEarly = true
        completeSource(.closedEarly(reducer.run ?? run))
    }
    public mutating func fail(_ message: String, source: UInt64) {
        guard accepts(source) else { return }
        completeSource(.source(arCap(message, UIAgentRun.Limits.textChars)))
    }
    private mutating func completeSource(_ failure: Failure? = nil) {
        active = false
        status = failure == nil ? .done : .error
        if let failure {
            error = failure
            effects.append(.reportError(failure))
        }
        requestCommit()
    }
    public mutating func cancel() {
        guard active else { return }
        effects.append(.cancelSource(generation))
        active = false
        generation &+= 1
    }
    /// Nil poll results count as a successful request and keep polling. Three consecutive failures end it.
    public mutating func pollResult(_ result: UIAgentRun?, source: UInt64, nowMs: Double, intervalMs: Double = 1000) {
        guard accepts(source) else { return }
        pollMisses = 0
        if let result {
            reducer.reset(result.sanitized())
            status = result.status == .running ? .live : .done
            requestCommit()
            if result.status != .running {
                active = false
                return
            }
        }
        schedulePoll(source: source, nowMs: nowMs, intervalMs: intervalMs)
    }
    public mutating func pollFailure(_ message: String, source: UInt64, nowMs: Double, intervalMs: Double = 1000) {
        guard accepts(source) else { return }
        pollMisses += 1
        if pollMisses >= 3 {
            fail(message, source: source)
        } else {
            schedulePoll(source: source, nowMs: nowMs, intervalMs: intervalMs)
        }
    }
    public mutating func committed() { commitPending = false }
    public mutating func takeEffects() -> [Effect] {
        effects.drain(keepingCapacity: true)
    }
    private func accepts(_ source: UInt64) -> Bool { active && source == generation }
    private mutating func requestCommit() {
        guard !commitPending else { return }
        commitPending = true
        effects.append(.requestCommit)
    }
    private mutating func schedulePoll(source: UInt64, nowMs: Double, intervalMs: Double) {
        effects.append(
            .poll(source: source, deadlineMs: arSum(arFinite(nowMs) ?? 0, max(100, arFinite(intervalMs) ?? 1000))))
    }
}

/// The public JSON wire protocol: snapshots and all seven source update names.
public enum UIAgentRunWire {
    public static func mapItem(_ value: UIAgentRunJSON) -> [UIAgentRun.Update] {
        if let run = run(value) { return [.snapshot(run)] }
        return update(value).map { [$0] } ?? []
    }
    public static func run(_ raw: UIAgentRunJSON) -> UIAgentRun? {
        guard let spans = raw["spans"]?.array, let events = raw["events"]?.array,
            let startedAt = raw["startedAt"]?.number
        else { return nil }
        return .init(
            id: arString(arCoalesce(raw["id"], .string("run"))!),
            name: arText(raw["name"], UIAgentRun.Limits.nameChars), startedAt: startedAt,
            endedAt: raw["endedAt"]?.number, status: status(raw["status"]) ?? .running,
            spans: spans.prefix(UIAgentRun.Limits.spans).compactMap { span($0) },
            events: events.prefix(UIAgentRun.Limits.events).compactMap(event),
            attributes: raw["attributes"]?.object ?? [:])
    }
    public static func update(_ raw: UIAgentRunJSON) -> UIAgentRun.Update? {
        let type = raw["type"]?.string
        switch type {
        case "run-start":
            return .runStart(
                at: raw["at"]?.number ?? .nan, id: arPresent(raw["id"]).map(arString),
                name: text(raw["name"], limit: UIAgentRun.Limits.nameChars),
                attributes: raw["attributes"]?.object ?? [:])
        case "span-start":
            guard let s = raw["span"], let span = span(s) else { return nil }
            var fields: UIAgentRun.StartFields = []
            if kind(s["kind"]) != nil { fields.insert(.kind) }
            if arPresent(s["name"]) != nil { fields.insert(.name) }
            if s["startMs"]?.number != nil { fields.insert(.startMs) }
            if status(s["status"]) != nil { fields.insert(.status) }
            return .spanStart(span, fields: fields)
        case "span-update", "span-end":
            guard let id = raw["id"].map(arString) else { return nil }
            let fields = patch(raw)
            if type == "span-update" { return .spanUpdate(id: id, patch: fields) }
            return .spanEnd(id: id, endMs: raw["endMs"]?.number ?? .nan, status: status(raw["status"]), patch: fields)
        case "event": return raw["event"].flatMap(event).map(UIAgentRun.Update.event)
        case "run-end": return .runEnd(at: raw["at"]?.number ?? .nan, status: status(raw["status"]))
        case "snapshot": return raw["run"].flatMap(run).map(UIAgentRun.Update.snapshot)
        default: return nil
        }
    }
    public static func json(_ update: UIAgentRun.Update) -> UIAgentRunJSON {
        var o: [String: UIAgentRunJSON] = [:]
        switch update {
        case .runStart(let t, let id, let name, let attrs):
            o = ["type": .string("run-start"), "at": .number(t)]
            o["id"] = id.map(UIAgentRunJSON.string)
            o["name"] = name.map(UIAgentRunJSON.string)
            if !attrs.isEmpty { o["attributes"] = .object(attrs) }
        case .spanStart(let s, let fields):
            o = ["type": .string("span-start")]
            var v = encoded(s).object ?? [:]
            if !fields.contains(.kind) { v.removeValue(forKey: "kind") }
            if !fields.contains(.name) { v.removeValue(forKey: "name") }
            if !fields.contains(.startMs) { v.removeValue(forKey: "startMs") }
            if !fields.contains(.status) { v.removeValue(forKey: "status") }
            o["span"] = .object(v)
        case .spanUpdate(let id, let p):
            o = patchJSON(p, type: "span-update", id: id)
        case .spanEnd(let id, let t, let status, let p):
            o = patchJSON(p, type: "span-end", id: id)
            o["endMs"] = .number(t)
            o["status"] = status.map { .string($0.rawValue) }
        case .event(let e): o = ["type": .string("event"), "event": encoded(e)]
        case .runEnd(let t, let status):
            o = ["type": .string("run-end"), "at": .number(t)]
            o["status"] = status.map { .string($0.rawValue) }
        case .snapshot(let r): o = ["type": .string("snapshot"), "run": encoded(r)]
        }
        return .object(o)
    }
    public static func json(_ run: UIAgentRun) -> UIAgentRunJSON { encoded(run) }
    private static func encoded<T: Encodable>(_ value: T) -> UIAgentRunJSON {
        guard let data = try? JSONEncoder().encode(value), let json = try? UIAgentRunJSON(data: data) else {
            return .null
        }
        return json
    }
    private static func kind(_ value: UIAgentRunJSON?) -> UIAgentRun.SpanKind? {
        value?.string.flatMap(UIAgentRun.SpanKind.init(rawValue:))
    }
    private static func status(_ value: UIAgentRunJSON?) -> UIAgentRun.Status? {
        value?.string.flatMap(UIAgentRun.Status.init(rawValue:))
    }
    private static func text(_ value: UIAgentRunJSON?, limit: Int = UIAgentRun.Limits.textChars) -> String? {
        arPresent(value).map { arText($0, limit) }
    }
    private static func tokens(_ raw: UIAgentRunJSON?) -> UIAgentRun.Tokens? {
        guard let raw, raw.object != nil else { return nil }
        let cached = raw["cached"]?.number
        return .init(
            input: raw["input"]?.number ?? 0, output: raw["output"]?.number ?? 0, cached: cached == 0 ? nil : cached)
    }
    private static func span(_ raw: UIAgentRunJSON) -> UIAgentRun.Span? {
        guard let id = raw["id"], id != .null else { return nil }
        return .init(
            id: arString(id), parentId: arPresent(raw["parentId"]).map(arString), kind: kind(raw["kind"]) ?? .chain,
            name: arText(arCoalesce(raw["name"], id), UIAgentRun.Limits.nameChars), model: raw["model"]?.string,
            startMs: raw["startMs"]?.number ?? 0, endMs: raw["endMs"]?.number,
            status: status(raw["status"]) ?? .running, tokens: tokens(raw["tokens"]), costUsd: raw["costUsd"]?.number,
            error: text(raw["error"]), attributes: raw["attributes"]?.object ?? [:])
    }
    private static func event(_ raw: UIAgentRunJSON) -> UIAgentRun.Event? {
        guard let id = raw["id"], id != .null else { return nil }
        return .init(
            id: arString(id), kind: raw["kind"]?.string.flatMap(UIAgentRun.EventKind.init(rawValue:)) ?? .note,
            atMs: raw["atMs"]?.number ?? 0, label: arText(arCoalesce(raw["label"], raw["kind"], .string("")), 300),
            spanId: arPresent(raw["spanId"]).map(arString), detail: text(raw["detail"]),
            attributes: raw["attributes"]?.object ?? [:])
    }
    private static func patch(_ raw: UIAgentRunJSON) -> UIAgentRun.Patch {
        .init(
            kind: kind(raw["kind"]), name: text(raw["name"], limit: UIAgentRun.Limits.nameChars),
            model: raw["model"]?.string, tokens: tokens(raw["tokens"]), costUsd: raw["costUsd"]?.number,
            error: text(raw["error"]), attributes: raw["attributes"]?.object)
    }
    private static func patchJSON(_ p: UIAgentRun.Patch, type: String, id: String) -> [String: UIAgentRunJSON] {
        var o: [String: UIAgentRunJSON] = ["type": .string(type), "id": .string(id)]
        o["kind"] = p.kind.map { .string($0.rawValue) }
        o["name"] = p.name.map(UIAgentRunJSON.string)
        o["model"] = p.model.map(UIAgentRunJSON.string)
        o["tokens"] = p.tokens.map(encoded)
        o["costUsd"] = p.costUsd.map(UIAgentRunJSON.number)
        o["error"] = p.error.map(UIAgentRunJSON.string)
        o["attributes"] = p.attributes.map(UIAgentRunJSON.object)
        return o
    }
}
