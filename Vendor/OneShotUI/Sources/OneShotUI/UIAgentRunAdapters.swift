import Foundation

public enum UIAgentRunAdapters {
    public enum OtelInclude: Sendable, Equatable { case genai, all }
    public enum Classification: Sendable {
        case automatic, drop
        case kind(UIAgentRun.SpanKind)
    }
    public struct OtelOptions: Sendable {
        public var traceId: String?, pricing: UIAgentRun.Pricing,
            classify: (@Sendable (UIAgentRunJSON, [String: UIAgentRunJSON]) -> Classification)?, include: OtelInclude,
            name: String?
        public init(
            traceId: String? = nil, pricing: UIAgentRun.Pricing = [:],
            classify: (@Sendable (UIAgentRunJSON, [String: UIAgentRunJSON]) -> Classification)? = nil,
            include: OtelInclude = .genai, name: String? = nil
        ) {
            self.traceId = traceId
            self.pricing = pricing
            self.classify = classify
            self.include = include
            self.name = name
        }
    }
    public struct AISDKOptions: Sendable {
        public var id: String?, name: String, startedAt: UIAgentRunJSON?, endedAt: UIAgentRunJSON?,
            stepEnds: [UIAgentRunJSON], pricing: UIAgentRun.Pricing, toolShare: Double
        public init(
            id: String? = nil, name: String = "generateText", startedAt: UIAgentRunJSON? = nil,
            endedAt: UIAgentRunJSON? = nil, stepEnds: [UIAgentRunJSON] = [], pricing: UIAgentRun.Pricing = [:],
            toolShare: Double = 0.35
        ) {
            self.id = id
            self.name = name
            self.startedAt = startedAt
            self.endedAt = endedAt
            self.stepEnds = stepEnds
            self.pricing = pricing
            self.toolShare = toolShare.isFinite ? toolShare : 0.35
        }
    }
    public struct UIStreamOptions: Sendable {
        public var name: String, pricing: UIAgentRun.Pricing, startedAt: Double
        public init(name: String = "streamText", pricing: UIAgentRun.Pricing = [:], startedAt: Double = 0) {
            self.name = name
            self.pricing = pricing
            self.startedAt = arFinite(startedAt) ?? 0
        }
    }
    public struct LangGraphOptions: Sendable {
        public var pricing: UIAgentRun.Pricing, agentNodes: [String], includeInternal: Bool, name: String?
        public init(
            pricing: UIAgentRun.Pricing = [:], agentNodes: [String] = [], includeInternal: Bool = false,
            name: String? = nil
        ) {
            self.pricing = pricing
            self.agentNodes = agentNodes
            self.includeInternal = includeInternal
            self.name = name
        }
    }
    /// `number` accepts finite numeric strings too; timestamps use the pinned magnitude heuristic.
    public static func timeMs(_ value: UIAgentRunJSON?) -> Double? { arTime(value) }
    public static func otelTraceIds(_ input: UIAgentRunJSON) -> [String] {
        var seen = Set<String>()
        return otelSpans(input).compactMap {
            let id = $0.span["traceId"]?.string ?? ""
            return seen.insert(id).inserted ? id : nil
        }
    }
    public static func fromOtel(_ input: UIAgentRunJSON, options: OtelOptions = .init()) -> UIAgentRun {
        arBuild(otelToRunEvents(input, options: options))
            ?? .init(id: options.traceId ?? "trace", name: options.name ?? "", status: .ok)
    }
    public static func otelToRunEvents(_ input: UIAgentRunJSON, options: OtelOptions = .init()) -> [UIAgentRun.Update] {
        let all = otelSpans(input)
        let tid = options.traceId ?? all.first?.span["traceId"]?.string
        let spans = all.filter { tid == nil || $0.span["traceId"]?.string == tid }
        guard !spans.isEmpty else { return [] }
        let ids = Set(spans.compactMap { $0.span["spanId"]?.string })
        func parent(_ s: UIAgentRunJSON) -> String? {
            guard let p = s["parentSpanId"]?.string, !p.isEmpty, ids.contains(p) else { return nil }
            return p
        }
        struct Info {
            var span: UIAgentRunJSON, attrs: [String: UIAgentRunJSON], kind: UIAgentRun.SpanKind?, signal: Bool,
                service: String?
        }
        var info: [String: Info] = [:]
        var orderIDs: [String] = []
        for item in spans {
            guard let id = item.span["spanId"]?.string else { continue }
            let a = arOtelAttrs(item.span["attributes"])
            let detected = arOtelKind(item.span["name"]?.string ?? "", a)
            let own = options.classify?(item.span, a) ?? .automatic
            let kind: UIAgentRun.SpanKind?
            let signal: Bool
            switch own {
            case .drop:
                kind = nil
                signal = false
            case .kind(let k):
                kind = k
                signal = true
            case .automatic:
                kind = detected ?? (parent(item.span) == nil ? .agent : .chain)
                signal = detected != nil
            }
            if info[id] == nil { orderIDs.append(id) }
            info[id] = Info(span: item.span, attrs: a, kind: kind, signal: signal, service: item.service)
        }
        var keep = Set<String>()
        for id in orderIDs {
            guard let x = info[id], x.kind != nil else { continue }
            if options.include == .all || x.signal || parent(x.span) == nil {
                keep.insert(id)
                var p = parent(x.span)
                var seen = Set<String>()
                for _ in 0..<UIAgentRun.Limits.depth {
                    guard let current = p, seen.insert(current).inserted, let ancestor = info[current] else { break }
                    if ancestor.kind != nil { keep.insert(current) }
                    p = parent(ancestor.span)
                }
            }
        }
        func keptParent(_ s: UIAgentRunJSON) -> String? {
            var p = parent(s)
            var seen = Set<String>()
            for _ in 0..<UIAgentRun.Limits.depth {
                guard let current = p, seen.insert(current).inserted, let ancestor = info[current] else { break }
                if keep.contains(current) { return current }
                p = parent(ancestor.span)
            }
            return nil
        }
        var kids: [String: [String]] = [:]
        var roots: [String] = []
        for id in orderIDs where keep.contains(id) {
            if let p = keptParent(info[id]!.span), p != id { kids[p, default: []].append(id) } else { roots.append(id) }
        }
        var ordered: [String] = []
        var seen = Set<String>()
        func walk(_ id: String, _ depth: Int) {
            guard depth <= UIAgentRun.Limits.depth, seen.insert(id).inserted else { return }
            ordered.append(id)
            for child in kids[id] ?? [] { walk(child, depth + 1) }
        }
        for root in roots { walk(root, 0) }
        // A malformed parent cycle has no root; retain its data once, with bounded traversal.
        for id in orderIDs where keep.contains(id) && !seen.contains(id) { walk(id, 0) }
        guard !ordered.isEmpty else { return [] }
        var out: [UIAgentRun.Update] = []
        var ends: [UIAgentRun.Update] = []
        var start = Double.infinity
        var end = -Double.infinity
        var open = false
        var rootName: String?
        var rootStatus: UIAgentRun.Status?
        var service: String?
        for id in ordered.prefix(UIAgentRun.Limits.spans) {
            let x = info[id]!
            let s = x.span
            let a = x.attrs
            let k = x.kind!
            let rawName = s["name"]?.string ?? id
            let s0 = arTime(s["startTimeUnixNano"]) ?? 0
            let s1 = arTime(s["endTimeUnixNano"])
            let p = keptParent(s)
            let model = arPick(a, ["gen_ai.response.model", "gen_ai.request.model", "ai.model.id", "llm.model_name"])
                .map { arText($0, UIAgentRun.Limits.modelChars) }
            let input = arPick(
                a,
                [
                    "gen_ai.usage.input_tokens", "gen_ai.usage.prompt_tokens", "ai.usage.inputTokens",
                    "ai.usage.promptTokens", "llm.token_count.prompt", "llm.usage.prompt_tokens",
                ])?.number
            let output = arPick(
                a,
                [
                    "gen_ai.usage.output_tokens", "gen_ai.usage.completion_tokens", "ai.usage.outputTokens",
                    "ai.usage.completionTokens", "llm.token_count.completion", "llm.usage.completion_tokens",
                ])?.number
            let cached = arPick(
                a,
                [
                    "gen_ai.usage.cache_read.input_tokens", "gen_ai.usage.cache_read_input_tokens",
                    "gen_ai.usage.cached_tokens", "ai.usage.cachedInputTokens",
                    "llm.token_count.prompt_details.cache_read",
                ])?.number
            let usage: UIAgentRun.Tokens? =
                input != nil || output != nil
                ? .init(input: input ?? 0, output: output ?? 0, cached: cached == 0 ? nil : cached) : nil
            let cost =
                a["gen_ai.usage.cost"]?.number
                ?? (k == .llm ? UIAgentRun.spanCost(model: model, tokens: usage, pricing: options.pricing) : nil)
            let label: String
            if k == .tool {
                label =
                    arPick(a, ["gen_ai.tool.name", "ai.toolCall.name", "tool.name"]).map {
                        arText($0, UIAgentRun.Limits.nameChars)
                    } ?? rawName.replacingOccurrences(of: "^execute_tool\\s+", with: "", options: .regularExpression)
            } else if k == .agent {
                label =
                    arPick(a, ["gen_ai.agent.name"]).map { arText($0, UIAgentRun.Limits.nameChars) }
                    ?? rawName.replacingOccurrences(
                        of: "^(invoke_agent|create_agent)\\s+", with: "", options: .regularExpression)
            } else {
                label = rawName
            }
            let code = s["status"]?["code"]
            let failed = code?.number == 2 || (code?.string?.uppercased().contains("ERROR") ?? false)
            let spanEvents = s["events"]?.array ?? []
            let exception = spanEvents.first { $0["name"]?.string == "exception" }
            let error =
                failed
                ? arText(
                    arPick(s["status"]?.object ?? [:], ["message"]) ?? arPick(
                        arOtelAttrs(exception?["attributes"]), ["exception.message"]) ?? arPick(a, ["error.type"])
                        ?? .string("Error")) : nil
            var attrs = a
            attrs["otel.span_name"] = .string(rawName)
            out.append(
                .spanStart(
                    .init(id: id, parentId: p, kind: k, name: label, model: model, startMs: s0, attributes: attrs)))
            for (i, ev) in spanEvents.prefix(UIAgentRun.Limits.events).enumerated() {
                let nm = ev["name"]?.string ?? ""
                let lower = nm.lowercased()
                let kind: UIAgentRun.EventKind?
                if lower.contains("approv") || lower.contains("human") {
                    kind = .approval
                } else if lower.contains("handoff") || lower.contains("transfer") {
                    kind = .handoff
                } else if lower.contains("retry") {
                    kind = .retry
                } else {
                    kind = nil
                }
                guard let kind else { continue }
                let ea = arOtelAttrs(ev["attributes"])
                let detail = ea.keys.sorted().map { $0 + ": " + arText(ea[$0], 200) }.joined(separator: " · ")
                out.append(
                    .event(
                        .init(
                            id: "\(id):ev\(i)", kind: kind, atMs: arTime(ev["timeUnixNano"]) ?? s0, label: nm,
                            spanId: id, detail: detail.isEmpty ? nil : detail, attributes: ea)))
            }
            if let s1, s1 >= s0 {
                ends.append(
                    .spanEnd(
                        id: id, endMs: s1, status: failed ? .error : .ok,
                        patch: .init(tokens: usage, costUsd: cost, error: error)))
            } else {
                open = true
                if usage != nil || cost != nil {
                    out.append(.spanUpdate(id: id, patch: .init(tokens: usage, costUsd: cost)))
                }
            }
            start = min(start, s0)
            end = max(end, s1 ?? s0)
            if p == nil && rootName == nil {
                rootName = label
                rootStatus = s1 == nil ? .running : failed ? .error : .ok
                service = x.service
            }
        }
        var result: [UIAgentRun.Update] =
            [.runStart(at: start, id: tid ?? ordered.first, name: options.name ?? rootName ?? service ?? "trace")] + out
            + ends.reversed()
        if !open { result.append(.runEnd(at: end, status: rootStatus == .running ? .ok : rootStatus ?? .ok)) }
        return result
    }
    public static func fromAISDKResult(_ input: UIAgentRunJSON, options: AISDKOptions = .init(), nowMs: Double = 0)
        -> UIAgentRun
    {
        arBuild(aiSDKResultToRunEvents(input, options: options, nowMs: nowMs))
            ?? .init(id: options.id ?? "ai-sdk-run", name: options.name, status: .ok)
    }
    public static func aiSDKResultToRunEvents(
        _ result: UIAgentRunJSON, options: AISDKOptions = .init(), nowMs: Double = 0
    ) -> [UIAgentRun.Update] {
        let steps = Array((result["steps"]?.array ?? []).filter { $0.object != nil }.prefix(UIAgentRun.Limits.spans))
        let rid = options.id ?? result["response"]?["id"]?.string ?? "ai-sdk-run"
        let root = rid + ":root"
        func ts(_ i: Int) -> Double? { steps.indices.contains(i) ? arTime(steps[i]["response"]?["timestamp"]) : nil }
        func exact(_ i: Int) -> Double? { options.stepEnds.indices.contains(i) ? arTime(options.stepEnds[i]) : nil }
        let t0 = arTime(options.startedAt) ?? ts(0) ?? arTime(result["response"]?["timestamp"]) ?? arFinite(nowMs) ?? 0
        var out: [UIAgentRun.Update] = [
            .runStart(at: t0, id: rid, name: options.name),
            .spanStart(
                .init(
                    id: root, kind: .agent, name: options.name, startMs: t0,
                    attributes: result["finishReason"].map { ["finishReason": $0] } ?? [:])),
        ]
        var at = steps.isEmpty ? max(t0, arTime(options.endedAt) ?? t0) : t0
        var failed = false
        for (i, step) in steps.enumerated() {
            let calls = arToolCalls(step)
            let usage = arUsage(step["usage"])
            let model = step["response"]?["modelId"]?.string ?? result["response"]?["modelId"]?.string
            let s0 = i == 0 ? t0 : max(at, exact(i - 1) ?? ts(i) ?? at)
            let e = exact(i)
            let estimate = arSum(s0, 600 + (usage?.output ?? 0) * 12 + (calls.isEmpty ? 0 : 900))
            let s1 = max(s0, e ?? ts(i + 1) ?? (i == steps.count - 1 ? arTime(options.endedAt) : nil) ?? estimate)
            let llmEnd = calls.isEmpty ? s1 : arSum(s0, (s1 - s0) * (1 - min(0.9, max(0, options.toolShare))))
            let sid = "\(rid):step\(i + 1)"
            var attrs: [String: UIAgentRunJSON] = ["step": .number(Double(i + 1))]
            attrs["finishReason"] = step["finishReason"]
            if let text = step["text"]?.string, !text.isEmpty { attrs["text"] = .string(text) }
            if e == nil { attrs["timing"] = .string("inferred") }
            out.append(
                .spanStart(
                    .init(
                        id: sid, parentId: root, kind: .llm, name: "Step \(i + 1)", model: model, startMs: s0,
                        attributes: attrs)))
            let errored = step["finishReason"]?.string == "error"
            out.append(
                .spanEnd(
                    id: sid, endMs: llmEnd, status: errored ? .error : .ok,
                    patch: .init(
                        tokens: usage,
                        costUsd: UIAgentRun.spanCost(model: model, tokens: usage, pricing: options.pricing),
                        error: errored ? "The model call failed" : nil)))
            for c in calls {
                let id = rid + ":tool:" + c.id
                var attributes: [String: UIAgentRunJSON] = ["toolCallId": .string(c.id)]
                attributes["input"] = c.input
                if e == nil { attributes["timing"] = .string("inferred") }
                out.append(
                    .spanStart(
                        .init(
                            id: id, parentId: root, kind: .tool, name: c.name, startMs: llmEnd, attributes: attributes))
                )
                out.append(
                    .spanEnd(
                        id: id, endMs: s1, status: c.error?.isEmpty != false ? .ok : .error,
                        patch: .init(error: c.error, attributes: c.output.map { ["output": $0] } ?? [:])))
            }
            failed = failed || errored
            at = s1
        }
        out.append(
            .spanEnd(id: root, endMs: at, status: failed || result["finishReason"]?.string == "error" ? .error : .ok))
        out.append(.runEnd(at: at))
        return out
    }
    public static func fromAISDKUIStream(_ parts: [UIAgentRunJSON], options: UIStreamOptions = .init()) -> UIAgentRun {
        var mapper = UIAgentRunAISDKMapper(name: options.name, pricing: options.pricing)
        var reducer = UIAgentRunReducer()
        var clock = options.startedAt
        for x in parts {
            let stamped = x["part"] != nil && x["at"] != nil
            if stamped { clock = arTime(x["at"]) ?? clock }
            reducer.apply(mapper.map(stamped ? x["part"]! : x, nowMs: clock), nowMs: clock)
        }
        return reducer.run ?? .init(name: options.name, status: .ok)
    }
    public static func fromLangGraphEvents(
        _ events: [UIAgentRunJSON], options: LangGraphOptions = .init(), nowMs: Double = 0
    ) -> UIAgentRun {
        var mapper = UIAgentRunLangGraphMapper(options: options)
        var reducer = UIAgentRunReducer()
        for event in events { reducer.apply(mapper.map(event, nowMs: nowMs), nowMs: nowMs) }
        return reducer.run ?? .init(name: options.name ?? "LangGraph", status: .ok)
    }
}

func arTime(_ v: UIAgentRunJSON?) -> Double? {
    guard let v else { return nil }
    if let s = v.string {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if (16...19).contains(t.count), t.utf8.allSatisfy({ (48...57).contains($0) }) {
            let k = t.count >= 18 ? 6 : 3
            let split = t.index(t.endIndex, offsetBy: -k)
            if let major = Double(t[..<split]), let minor = Double(t[split...]) {
                return arFinite(major + minor / pow(10, Double(k)))
            }
        }
        let numeric = t.range(of: "^\\d+(\\.\\d+)?$", options: .regularExpression) != nil
        if !numeric {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = iso.date(from: t) { return arFinite(date.timeIntervalSince1970 * 1000) }
            iso.formatOptions = [.withInternetDateTime]
            return iso.date(from: t).flatMap { arFinite($0.timeIntervalSince1970 * 1000) }
        }
    }
    guard let n = v.number, n > 0 else { return nil }
    return n > 1e17 ? n / 1e6 : n > 1e14 ? n / 1e3 : n > 1e11 ? n : arFinite(n * 1000)
}
func arPick(_ a: [String: UIAgentRunJSON], _ keys: [String]) -> UIAgentRunJSON? {
    for k in keys { if let v = a[k], v != .null, v != .string("") { return v } }
    return nil
}
func arUsage(_ raw: UIAgentRunJSON?) -> UIAgentRun.Tokens? {
    guard let o = raw?.object else { return nil }
    let input = arPick(o, ["inputTokens", "input_tokens", "promptTokens", "prompt_tokens"])?.number
    let output = arPick(o, ["outputTokens", "output_tokens", "completionTokens", "completion_tokens"])?.number
    guard input != nil || output != nil else { return nil }
    let details = arPick(o, ["input_token_details", "inputTokenDetails", "prompt_tokens_details"])?.object ?? [:]
    let cached =
        arPick(o, ["cachedInputTokens", "cached_input_tokens", "cache_read_input_tokens"])?.number
        ?? arPick(details, ["cache_read", "cacheReadTokens", "cached_tokens"])?.number
    return .init(input: input ?? 0, output: output ?? 0, cached: cached == 0 ? nil : cached)
}
func arBuild(_ events: [UIAgentRun.Update]) -> UIAgentRun? {
    var last = 0.0
    let decorated = events.enumerated().map { i, e -> (Int, UIAgentRun.Update, Double) in
        last = e.timeMs ?? last
        return (i, e, last)
    }
    func rank(_ e: UIAgentRun.Update) -> Int {
        switch e {
        case .runStart: return -1
        case .spanEnd: return 0
        case .runEnd: return 3
        case .event: return 2
        default: return 1
        }
    }
    let sorted = decorated.sorted { a, b in
        let ar = rank(a.1)
        let br = rank(b.1)
        if (ar == -1) != (br == -1) { return ar == -1 }
        if a.2 != b.2 { return a.2 < b.2 }
        if ar != br { return ar < br }
        return a.0 < b.0
    }
    return UIAgentRun.fromEvents(sorted.map { $0.1 })
}
private func otelSpans(_ input: UIAgentRunJSON) -> [(span: UIAgentRunJSON, service: String?)] {
    if let list = input.array {
        return list.filter { $0["spanId"]?.string?.isEmpty == false }.prefix(UIAgentRun.Limits.spans * 2).map {
            ($0, nil)
        }
    }
    var result: [(UIAgentRunJSON, String?)] = []
    for resource in input["resourceSpans"]?.array ?? [] {
        let service = arOtelAttrs(resource["resource"]?["attributes"])["service.name"]?.string
        for scope in resource["scopeSpans"]?.array ?? resource["instrumentationLibrarySpans"]?.array ?? [] {
            for span in scope["spans"]?.array ?? [] where span["spanId"]?.string?.isEmpty == false {
                result.append((span, service))
                if result.count >= UIAgentRun.Limits.spans * 2 { return result }
            }
        }
    }
    return result
}
func arOtelAttrs(_ raw: UIAgentRunJSON?) -> [String: UIAgentRunJSON] {
    raw?.object ?? arOtelPairs(raw?.array ?? [], depth: 0)
}
private func arOtelPairs(_ values: [UIAgentRunJSON], depth: Int) -> [String: UIAgentRunJSON] {
    var result: [String: UIAgentRunJSON] = [:]
    for kv in values {
        if let key = kv["key"]?.string { result[key] = arOtelValue(kv["value"], depth: depth) }
    }
    return result
}
private func arOtelValue(_ v: UIAgentRunJSON?, depth: Int) -> UIAgentRunJSON? {
    guard let v, depth < UIAgentRun.Limits.depth else { return nil }
    if let s = v["stringValue"] { return s }
    if let n = (v["intValue"] ?? v["doubleValue"])?.number { return .number(n) }
    if let b = v["boolValue"] { return b }
    if let bytes = v["bytesValue"] { return bytes }
    if let a = v["arrayValue"] {
        return .array((a["values"]?.array ?? []).prefix(50).map { arOtelValue($0, depth: depth + 1) ?? .null })
    }
    if let a = v["kvlistValue"] {
        return .object(arOtelPairs(a["values"]?.array ?? [], depth: depth + 1))
    }
    return nil
}
private func arOtelKind(_ name: String, _ a: [String: UIAgentRunJSON]) -> UIAgentRun.SpanKind? {
    let oi: [String: UIAgentRun.SpanKind] = [
        "LLM": .llm, "EMBEDDING": .llm, "TOOL": .tool, "RETRIEVER": .retrieval, "RERANKER": .retrieval, "AGENT": .agent,
        "CHAIN": .chain, "GUARDRAIL": .chain, "EVALUATOR": .chain,
    ]
    let tl: [String: UIAgentRun.SpanKind] = ["agent": .agent, "tool": .tool, "workflow": .chain, "task": .chain]
    if let k = oi[a["openinference.span.kind"]?.string?.uppercased() ?? ""] { return k }
    if let k = tl[a["traceloop.span.kind"]?.string?.lowercased() ?? ""] { return k }
    let op = a["gen_ai.operation.name"]?.string?.lowercased() ?? ""
    if !op.isEmpty {
        if op == "execute_tool" { return .tool }
        if op == "invoke_agent" || op == "create_agent" { return .agent }
        if op.contains("retriev") || op.contains("search") { return .retrieval }
        if op.contains("human") || op.contains("approval") || op.contains("review") { return .human }
        return .llm
    }
    if name == "ai.toolCall" || arPresent(a["ai.toolCall.name"]) != nil { return .tool }
    if name.range(of: "^ai\\.\\w+\\.do(Generate|Stream)$|^ai\\.embed", options: .regularExpression) != nil {
        return .llm
    }
    if name.range(of: "^ai\\.(generate|stream)\\w*$", options: .regularExpression) != nil { return .agent }
    if arPresent(a["gen_ai.tool.name"]) != nil { return .tool }
    if arPresent(a["gen_ai.agent.name"]) != nil { return .agent }
    if arPresent(a["gen_ai.request.model"]) != nil || arPresent(a["llm.model_name"]) != nil { return .llm }
    return nil
}
private struct ARToolCall {
    var id: String, name: String, input: UIAgentRunJSON?, output: UIAgentRunJSON?, error: String?, done = false
}
private func arToolCalls(_ step: UIAgentRunJSON) -> [ARToolCall] {
    var calls: [ARToolCall] = []
    var indices: [String: Int] = [:]
    func index(_ p: UIAgentRunJSON) -> Int {
        let id = arString(arCoalesce(p["toolCallId"], p["id"], .string("t\(calls.count)"))!)
        if let i = indices[id] { return i }
        let i = calls.count
        indices[id] = i
        calls.append(.init(id: id, name: p["toolName"]?.string ?? "tool", input: nil, output: nil, error: nil))
        return i
    }
    for p in step["content"]?.array ?? [] {
        switch p["type"]?.string {
        case "tool-call":
            let i = index(p)
            calls[i].input = arCoalesce(p["input"], p["args"])
        case "tool-result":
            let i = index(p)
            calls[i].output = arCoalesce(p["output"], p["result"])
            calls[i].done = true
        case "tool-error":
            let i = index(p)
            calls[i].error = arText(arCoalesce(p["error"], .string(UIStrings.Status.toolFailed)))
            calls[i].done = true
        default: break
        }
    }
    for p in step["toolCalls"]?.array ?? [] {
        let i = index(p)
        if calls[i].input == nil { calls[i].input = arCoalesce(p["input"], p["args"]) }
    }
    for p in step["toolResults"]?.array ?? [] {
        let i = index(p)
        if !calls[i].done {
            calls[i].output = arCoalesce(p["output"], p["result"])
            calls[i].done = true
        }
    }
    return calls
}
