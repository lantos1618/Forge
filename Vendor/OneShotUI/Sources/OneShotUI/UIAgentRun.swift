import Foundation

/// JSON data accepted by the trace adapters. Objects are data; nothing is evaluated.
public indirect enum UIAgentRunJSON: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([Self])
    case object([String: Self])
    public init(from decoder: Decoder) throws {
        guard decoder.codingPath.count <= UIAgentRun.Limits.depth else {
            throw DecodingError.dataCorrupted(
                .init(codingPath: decoder.codingPath, debugDescription: "Agent run JSON depth limit"))
        }
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Double.self), v.isFinite {
            self = .number(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([Self].self) {
            self = .array(v)
        } else {
            self = .object(try c.decode([String: Self].self))
        }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): if v.isFinite { try c.encode(v) } else { try c.encodeNil() }
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
    public init(data: Data) throws { self = try JSONDecoder().decode(Self.self, from: data) }
    public init(text: String) throws { try self.init(data: Data(text.utf8)) }
    public var canonicalText: String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? e.encode(self)) ?? Data("null".utf8), as: UTF8.self)
    }
    public var object: [String: Self]? {
        if case .object(let v) = self { return v }
        return nil
    }
    public var array: [Self]? {
        if case .array(let v) = self { return v }
        return nil
    }
    public var string: String? {
        if case .string(let v) = self { return v }
        return nil
    }
    public var number: Double? {
        switch self {
        case .number(let v): return v.isFinite ? v : nil
        case .string(let s):
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty, let n = Double(t), n.isFinite else { return nil }
            return n
        default: return nil
        }
    }
    public subscript(_ key: String) -> Self? { object?[key] }
}

/// Reusable native run data. Times are epoch milliseconds, including fractional milliseconds.
public struct UIAgentRun: Sendable, Equatable, Codable {
    public enum SpanKind: String, Sendable, Codable, CaseIterable { case agent, llm, tool, retrieval, chain, human }
    public enum Status: String, Sendable, Codable, CaseIterable { case running, ok, error, cancelled }
    public enum EventKind: String, Sendable, Codable, CaseIterable { case approval, handoff, error, retry, note }
    public enum Limits {
        public static let spans = 5_000, events = 2_000, attrChars = 2_000, textChars = 1_000, nameChars = 300,
            modelChars = 200, lineChars = 1_000_000, depth = 64
    }
    public struct Tokens: Sendable, Equatable, Codable {
        public var input, output: Double
        /// Input already includes cached tokens.
        public var cached: Double?
        public init(input: Double = 0, output: Double = 0, cached: Double? = nil) {
            self.input = arFinite(input) ?? 0
            self.output = arFinite(output) ?? 0
            self.cached = cached.flatMap(arFinite)
        }
    }
    public struct Span: Sendable, Equatable, Codable {
        public var id: String, parentId: String?, kind: SpanKind, name: String, model: String?, startMs: Double,
            endMs: Double?, status: Status, tokens: Tokens?, costUsd: Double?, error: String?,
            attributes: [String: UIAgentRunJSON]
        public init(
            id: String, parentId: String? = nil, kind: SpanKind, name: String, model: String? = nil, startMs: Double,
            endMs: Double? = nil, status: Status = .running, tokens: Tokens? = nil, costUsd: Double? = nil,
            error: String? = nil, attributes: [String: UIAgentRunJSON] = [:]
        ) {
            self.id = id
            self.parentId = parentId
            self.kind = kind
            self.name = arCap(name, Limits.nameChars)
            self.model = model.map { arCap($0, Limits.modelChars) }
            self.startMs = arFinite(startMs) ?? 0
            self.endMs = endMs.flatMap(arFinite)
            self.status = status
            self.tokens = tokens
            self.costUsd = costUsd.flatMap(arFinite)
            self.error = error.map { arCap($0, Limits.textChars) }
            self.attributes = arAttrs(attributes)
        }
    }
    public struct Event: Sendable, Equatable, Codable {
        public var id: String, kind: EventKind, atMs: Double, label: String, spanId: String?, detail: String?,
            attributes: [String: UIAgentRunJSON]
        public init(
            id: String, kind: EventKind, atMs: Double, label: String, spanId: String? = nil, detail: String? = nil,
            attributes: [String: UIAgentRunJSON] = [:]
        ) {
            self.id = id
            self.kind = kind
            self.atMs = arFinite(atMs) ?? 0
            self.label = arCap(label, 300)
            self.spanId = spanId
            self.detail = detail.map { arCap($0, Limits.textChars) }
            self.attributes = arAttrs(attributes)
        }
    }
    /// Optional fields carried by an update; attributes merge, token usage replaces.
    public struct Patch: Sendable, Equatable {
        public var kind: SpanKind?, name: String?, model: String?, tokens: Tokens?, costUsd: Double?, error: String?,
            attributes: [String: UIAgentRunJSON]?
        public init(
            kind: SpanKind? = nil, name: String? = nil, model: String? = nil, tokens: Tokens? = nil,
            costUsd: Double? = nil, error: String? = nil, attributes: [String: UIAgentRunJSON]? = nil
        ) {
            self.kind = kind
            self.name = name
            self.model = model
            self.tokens = tokens
            self.costUsd = costUsd
            self.error = error
            self.attributes = attributes
        }
    }
    public struct StartFields: OptionSet, Sendable, Equatable {
        public let rawValue: UInt16
        public init(rawValue: UInt16) { self.rawValue = rawValue }
        public static let kind = Self(rawValue: 1 << 0), name = Self(rawValue: 1 << 1),
            startMs = Self(rawValue: 1 << 2), status = Self(rawValue: 1 << 3)
        public static let all: Self = [.kind, .name, .startMs, .status]
    }
    public enum Update: Sendable, Equatable {
        case runStart(at: Double, id: String? = nil, name: String? = nil, attributes: [String: UIAgentRunJSON] = [:])
        case spanStart(Span, fields: StartFields = .all)
        case spanUpdate(id: String, patch: Patch)
        case spanEnd(id: String, endMs: Double, status: Status? = nil, patch: Patch = .init())
        case event(Event)
        case runEnd(at: Double, status: Status? = nil)
        case snapshot(UIAgentRun)
        public var timeMs: Double? {
            switch self {
            case .runStart(let t, _, _, _), .runEnd(let t, _): return arFinite(t)
            case .spanStart(let s, let fields): return fields.contains(.startMs) ? arFinite(s.startMs) : nil
            case .spanEnd(_, let t, _, _): return arFinite(t)
            case .event(let e): return arFinite(e.atMs)
            case .snapshot(let r): return arFinite(r.startedAt)
            case .spanUpdate: return nil
            }
        }
    }
    public struct Price: Sendable, Equatable {
        public var input, output: Double, cachedInput: Double?
        public init(input: Double, output: Double, cachedInput: Double? = nil) {
            self.input = arFinite(input) ?? 0
            self.output = arFinite(output) ?? 0
            self.cachedInput = cachedInput.flatMap(arFinite)
        }
    }
    public typealias Pricing = [String: Price]
    public struct Totals: Sendable, Equatable {
        public var durationMs: Double, tokens: Tokens, costUsd: Double, llmCalls: Int, toolCalls: Int, errors: Int,
            running: Int
    }
    public struct LaneNode: Sendable, Equatable {
        public var id: String, parents: [String], time: Double, group: String, span: Span
    }
    public var id: String, name: String, startedAt: Double, endedAt: Double?, status: Status, spans: [Span],
        events: [Event], attributes: [String: UIAgentRunJSON]
    public init(
        id: String = "run", name: String = "", startedAt: Double = 0, endedAt: Double? = nil, status: Status = .running,
        spans: [Span] = [], events: [Event] = [], attributes: [String: UIAgentRunJSON] = [:]
    ) {
        self.id = id
        self.name = arCap(name, Limits.nameChars)
        self.startedAt = arFinite(startedAt) ?? 0
        self.endedAt = endedAt.flatMap(arFinite)
        self.status = status
        self.spans = Array(spans.prefix(Limits.spans))
        self.events = Array(events.prefix(Limits.events))
        self.attributes = arAttrs(attributes)
    }
    public var latestMs: Double {
        max(
            endedAt ?? startedAt,
            max(
                spans.reduce(startedAt) { max($0, $1.endMs ?? $1.startMs) },
                events.reduce(startedAt) { max($0, $1.atMs) }))
    }
    public var roots: [Span] {
        let ids = Set(spans.map(\.id))
        return spans.filter { $0.parentId == nil || !ids.contains($0.parentId!) }
    }
    public func ancestors(of span: Span, maximum: Int = Limits.depth) -> [Span] {
        arAncestors(span, byID: arSpanMap(spans), maximum: maximum)
    }
    public func nearestAgent(for span: Span) -> Span? { ancestors(of: span).first { $0.kind == .agent } }
    public static func spanCost(model: String?, tokens: Tokens?, pricing: Pricing?) -> Double? {
        guard let model, let tokens, let pricing else { return nil }
        let key =
            pricing[model] != nil
            ? model
            : pricing.keys.filter { model.hasPrefix($0) }.sorted {
                $0.count == $1.count ? $0 < $1 : $0.count > $1.count
            }.first
        guard let key, let p = pricing[key] else { return nil }
        let cached = min(tokens.cached ?? 0, tokens.input)
        return arFinite(
            ((tokens.input - cached) * p.input + cached * (p.cachedInput ?? p.input) + tokens.output * p.output)
                / 1_000_000)
    }
    public func totals(nowMs: Double? = nil) -> Totals {
        let llm = spans.filter { $0.kind == .llm }
        let metered =
            llm.contains { $0.tokens != nil || $0.costUsd != nil }
            ? llm : spans.filter { $0.tokens != nil || $0.costUsd != nil }
        var tokens = Tokens(cached: 0)
        var cost = 0.0
        for s in metered {
            tokens.input = arSum(tokens.input, s.tokens?.input ?? 0)
            tokens.output = arSum(tokens.output, s.tokens?.output ?? 0)
            tokens.cached = arSum(tokens.cached ?? 0, s.tokens?.cached ?? 0)
            cost = arSum(cost, s.costUsd ?? 0)
        }
        let end = status == .running ? nowMs.flatMap(arFinite) ?? latestMs : endedAt ?? latestMs
        return Totals(
            durationMs: max(0, arSum(end, -startedAt)), tokens: tokens, costUsd: cost, llmCalls: llm.count,
            toolCalls: spans.filter { $0.kind == .tool || $0.kind == .retrieval }.count,
            errors: spans.filter { $0.status == .error }.count, running: spans.filter { $0.status == .running }.count)
    }
    public func laneNodes(include: ((Span) -> Bool)? = nil) -> [LaneNode] {
        let byID = arSpanMap(spans)
        let parents = Set(spans.compactMap(\.parentId))
        let root = roots.first?.name ?? name
        let steps = spans.enumerated().filter { include?($0.element) ?? !parents.contains($0.element.id) }.prefix(2_000)
            .sorted {
                $0.element.startMs == $1.element.startMs
                    ? $0.offset < $1.offset : $0.element.startMs < $1.element.startMs
            }.map(\.element)
        return steps.enumerated().map { i, s in
            let done = steps.prefix(i).filter { ($0.endMs ?? .infinity) <= s.startMs + 1 }
            let latest = done.map(\.startMs).max() ?? -.infinity
            return LaneNode(
                id: s.id, parents: done.filter { ($0.endMs ?? -.infinity) > latest || $0.startMs >= latest }.map(\.id),
                time: s.startMs, group: arAncestors(s, byID: byID).first { $0.kind == .agent }?.name ?? root, span: s)
        }
    }
    public func updates() -> [Update] {
        let byID = arSpanMap(spans)
        var items: [(time: Double, rank: Int, depth: Double, index: Int, update: Update)] = []
        func add(_ t: Double, _ rank: Int, _ d: Double, _ e: Update) { items.append((t, rank, d, items.count, e)) }
        for s in spans {
            let d = Double(arAncestors(s, byID: byID).count)
            var start = s
            start.endMs = nil
            start.status = .running
            start.error = nil
            start.tokens = nil
            start.costUsd = nil
            add(s.startMs, 1, d, .spanStart(start))
            if let end = s.endMs, s.status != .running {
                add(
                    end, 0, -d,
                    .spanEnd(
                        id: s.id, endMs: end, status: s.status,
                        patch: .init(tokens: s.tokens, costUsd: s.costUsd, error: s.error)))
            } else if s.tokens != nil || s.costUsd != nil {
                add(s.startMs, 1, d + 0.5, .spanUpdate(id: s.id, patch: .init(tokens: s.tokens, costUsd: s.costUsd)))
            }
        }
        for e in events { add(e.atMs, 2, 0, .event(e)) }
        items.sort { a, b in
            if a.time != b.time { return a.time < b.time }
            if a.rank != b.rank { return a.rank < b.rank }
            if a.depth != b.depth { return a.depth < b.depth }
            return a.index < b.index
        }
        var result: [Update] =
            [.runStart(at: startedAt, id: id, name: name, attributes: attributes)] + items.map(\.update)
        if status != .running {
            result.append(.runEnd(at: endedAt ?? items.map(\.time).max() ?? startedAt, status: status))
        }
        return result
    }
}

func arFinite(_ n: Double) -> Double? { n.isFinite ? n : nil }
func arSum(_ a: Double, _ b: Double) -> Double {
    let n = a + b
    return n.isFinite ? n : n.sign == .minus ? -Double.greatestFiniteMagnitude : Double.greatestFiniteMagnitude
}
func arCap(_ s: String, _ maximum: Int) -> String {
    guard s.utf16.count > maximum else { return s }
    return String(decoding: s.utf16.prefix(maximum), as: UTF16.self) + "…"
}
func arText(_ value: UIAgentRunJSON?, _ maximum: Int = UIAgentRun.Limits.textChars) -> String {
    guard let value else { return "" }
    return arCap(value.string ?? value.canonicalText, maximum)
}
func arAttr(_ v: UIAgentRunJSON) -> UIAgentRunJSON {
    switch v {
    case .null, .bool: return v
    case .number(let n): return n.isFinite ? v : .null
    case .string(let s): return .string(arCap(s, UIAgentRun.Limits.attrChars))
    case .array(let a) where a.allSatisfy({ $0.object == nil && $0.array == nil }):
        return .array(a.prefix(50).map(arAttr))
    default: return .string(arCap(v.canonicalText, UIAgentRun.Limits.attrChars))
    }
}
func arAttrs(_ a: [String: UIAgentRunJSON]) -> [String: UIAgentRunJSON] { a.mapValues(arAttr) }
func arSpanMap(_ spans: [UIAgentRun.Span]) -> [String: UIAgentRun.Span] {
    var map: [String: UIAgentRun.Span] = [:]
    for s in spans { map[s.id] = s }
    return map
}
func arAncestors(_ span: UIAgentRun.Span, byID: [String: UIAgentRun.Span], maximum: Int = UIAgentRun.Limits.depth)
    -> [UIAgentRun.Span]
{
    var next = span.parentId
    var result: [UIAgentRun.Span] = []
    // The source permits repeated ancestors in cycles but always terminates at its depth cap.
    while let id = next, let s = byID[id], result.count < max(0, min(maximum, UIAgentRun.Limits.depth)) {
        result.append(s)
        next = s.parentId
    }
    return result
}

func arString(_ value: UIAgentRunJSON) -> String { value.string ?? value.canonicalText }

func arPresent(_ value: UIAgentRunJSON?) -> UIAgentRunJSON? {
    guard let value, value != .null else { return nil }
    return value
}

/// JavaScript nullish fallback preserves false, zero, empty string and explicit attribute nulls.
func arCoalesce(_ values: UIAgentRunJSON?...) -> UIAgentRunJSON? { values.compactMap(arPresent).first }
func arTruthy(_ value: UIAgentRunJSON) -> Bool {
    switch value {
    case .null: return false
    case .bool(let b): return b
    case .number(let n): return n.isFinite && n != 0
    case .string(let s): return !s.isEmpty
    case .array, .object: return true
    }
}
