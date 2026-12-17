import Foundation

/// LangChain astream_events v2 mapper. Internal runnable parents are resolved through parent_ids.
public struct UIAgentRunLangGraphMapper: Sendable {
    public var options: UIAgentRunAdapters.LangGraphOptions
    private struct Kept: Sendable {
        var kind: UIAgentRun.SpanKind, name: String, parent: String?, node: String?, open: Bool, model: String?,
            streamed: Bool, startMs: Double
    }
    private var kept: [String: Kept] = [:], order: [String] = [], rootID: String?, ended = false,
        pendingApprovals: [String: String] = [:]
    public init(options: UIAgentRunAdapters.LangGraphOptions = .init()) { self.options = options }
    public mutating func map(_ raw: UIAgentRunJSON, nowMs: Double) -> [UIAgentRun.Update] {
        guard let e = raw.object, let event = e["event"]?.string, let rawID = arPresent(e["run_id"]), !ended else {
            return []
        }
        let t = arTime(e["timestamp"]) ?? arFinite(nowMs) ?? 0
        let id = arString(rawID)
        let md = e["metadata"]?.object ?? [:]
        let data = e["data"]?.object ?? [:]
        let nm = e["name"]?.string ?? event
        let parents = (e["parent_ids"]?.array ?? []).map(arString)
        var out: [UIAgentRun.Update] = []
        if event == "on_custom_event" {
            let at = parentOf(parents + [id])
            let lower = nm.lowercased()
            let detail = data.isEmpty ? nil : arText(.object(data), 300)
            let eventID: String
            let kind: UIAgentRun.EventKind
            if lower.contains("approv") && ["request", "ask", "pending"].contains(where: lower.contains) {
                let hid = pendingApprovals[id] ?? id + ":" + nm
                if pendingApprovals.count < UIAgentRun.Limits.spans { pendingApprovals[id] = hid }
                out.append(
                    .spanStart(
                        .init(
                            id: hid, parentId: at, kind: .human, name: data["label"]?.string ?? "approval",
                            startMs: t, attributes: data)))
                eventID = hid + ":ev"
                kind = .approval
            } else {
                let approval = ["approv", "reject", "denied"].contains(where: lower.contains)
                if approval, let hid = pendingApprovals.removeValue(forKey: id) {
                    let denied = lower.contains("reject") || lower.contains("den")
                    out.append(.spanEnd(id: hid, endMs: t, status: denied ? .cancelled : .ok))
                }
                eventID = id + ":" + nm + ":" + arNumberText(t)
                kind = approval ? .approval : (lower.contains("retry") ? .retry : .note)
            }
            out.append(.event(.init(id: eventID, kind: kind, atMs: t, label: nm, spanId: at, detail: detail)))
            return out
        }
        let matched =
            event.range(
                of: "^on_(chain|chat_model|llm|tool|retriever|prompt|parser|custom)_(start|stream|end|error|event)$",
                options: .regularExpression) != nil
        guard matched else { return [] }
        let parts = event.split(separator: "_")
        let phase = String(parts.last!)
        let what = parts.dropFirst().dropLast().joined(separator: "_")
        if phase == "start" {
            guard kept[id] == nil, kept.count < UIAgentRun.Limits.spans else { return [] }
            let isRoot = parents.isEmpty && rootID == nil
            let node = md["langgraph_node"]?.string
            let hidden = (e["tags"]?.array ?? []).contains(.string("langgraph:hidden"))
            let kind: UIAgentRun.SpanKind?
            if what == "chat_model" || what == "llm" {
                kind = .llm
            } else if what == "tool" {
                kind = .tool
            } else if what == "retriever" {
                kind = .retrieval
            } else if what != "chain" {
                kind = nil
            } else if isRoot {
                kind = .chain
            } else if node == nm && !hidden {
                kind = options.agentNodes.contains(nm) ? .agent : .chain
            } else {
                kind = options.includeInternal ? .chain : nil
            }
            if isRoot {
                rootID = id
                out.append(
                    .runStart(
                        at: t, id: arString(arCoalesce(md["thread_id"], md["run_id"], .string(id))!),
                        name: options.name ?? nm))
            }
            guard let kind else { return out }
            let parent = isRoot ? nil : parentOf(parents)
            if kind == .chain, node == nm, let parent, var up = kept[parent], up.node != nil, up.kind == .chain,
                parent != rootID
            {
                up.kind = .agent
                kept[parent] = up
                out.append(.spanUpdate(id: parent, patch: .init(kind: .agent)))
            }
            let invocation = data["invocation_params"]?.object ?? [:]
            let modelRaw = arCoalesce(md["ls_model_name"], invocation["model"], invocation["model_name"])
            let model = kind == .llm ? modelRaw.map { arText($0, UIAgentRun.Limits.modelChars) } : nil
            kept[id] = .init(
                kind: kind, name: nm, parent: parent, node: node == nm ? node : nil, open: true, model: model,
                streamed: false, startMs: t)
            order.append(id)
            var attrs: [String: UIAgentRunJSON] = [:]
            attrs["provider"] = md["ls_provider"].flatMap { arTruthy($0) ? $0 : nil }
            attrs["langgraph.node"] = node.map(UIAgentRunJSON.string)
            attrs["langgraph.step"] = arPresent(md["langgraph_step"])
            if kind == .tool { attrs["input"] = data["input"] }
            out.append(
                .spanStart(
                    .init(id: id, parentId: parent, kind: kind, name: nm, model: model, startMs: t, attributes: attrs)))
            return out
        }
        if phase == "stream" {
            if var k = kept[id], k.kind == .llm, !k.streamed {
                k.streamed = true
                kept[id] = k
                out.append(
                    .spanUpdate(
                        id: id, patch: .init(attributes: ["timeToFirstTokenMs": .number(max(0, t - k.startMs))])))
            }
            if let interrupt = data["chunk"]?["__interrupt__"] {
                let first = interrupt.array?.first ?? interrupt
                out.append(
                    .event(
                        .init(
                            id: id + ":interrupt:" + arNumberText(t), kind: .approval, atMs: t, label: "interrupt",
                            spanId: kept[id] == nil ? nil : id,
                            detail: arText(arCoalesce(first["value"], interrupt), 300))))
            }
            return out
        }
        guard var k = kept[id], k.open else {
            if phase == "end" && id == rootID && !ended {
                ended = true
                out.append(.runEnd(at: t))
            }
            return out
        }
        k.open = false
        kept[id] = k
        let output = data["output"]
        let err = arCoalesce(data["error"], phase == "error" ? .string("Error") : nil).flatMap {
            arTruthy($0) ? $0 : nil
        }
        out += closeOpen(parent: id, at: t, output: output)
        var patch = UIAgentRun.Patch(error: err.map { arText($0) })
        var attrs: [String: UIAgentRunJSON] = [:]
        let toolError: String?
        if k.kind == .llm {
            let firstGen = output?["generations"]?.array?.first?.array?.first
            let message = arLCMessage(arCoalesce(firstGen?["message"], firstGen, output))
            let usage =
                arUsage(message?["usage_metadata"]) ?? arUsage(output?["llm_output"]?["token_usage"])
                ?? arUsage(message?["response_metadata"]?["token_usage"])
            let model = message?["response_metadata"]?["model_name"]?.string ?? k.model
            let calls = (message?["tool_calls"]?.array ?? []).compactMap {
                $0["name"].flatMap { arTruthy($0) ? $0 : nil }
            }
            let reason = message?["response_metadata"]?["finish_reason"].flatMap { arTruthy($0) ? $0 : nil }
            if !calls.isEmpty { attrs["toolCalls"] = .array(calls) }
            attrs["finishReason"] = reason
            patch.model = model
            patch.tokens = usage
            patch.costUsd = UIAgentRun.spanCost(model: model, tokens: usage, pricing: options.pricing)
            toolError = nil
        } else {
            let tm = k.kind == .tool ? arLCMessage(output) : nil
            toolError =
                tm?["status"]?.string == "error"
                ? arText(arCoalesce(tm?["content"], .string(UIStrings.Status.toolFailed))) : nil
            if k.kind == .tool, let output { attrs["output"] = arCoalesce(tm?["content"], output) }
            if k.kind == .retrieval, let documents = output?["documents"]?.array ?? output?.array {
                attrs["documents"] = .number(Double(documents.count))
            }
        }
        patch.error = patch.error ?? toolError
        patch.attributes = attrs
        out.append(
            .spanEnd(id: id, endMs: t, status: err != nil || toolError?.isEmpty == false ? .error : .ok, patch: patch))
        if id == rootID {
            ended = true
            out.append(.runEnd(at: t))
        }
        return out
    }
    private func parentOf(_ parents: [String]) -> String? { parents.reversed().first { kept[$0] != nil } ?? rootID }
    private mutating func closeOpen(parent: String, at time: Double, output: UIAgentRunJSON?) -> [UIAgentRun.Update] {
        let messages = (output?["messages"]?.array ?? output?.array ?? output.map { [$0] } ?? []).compactMap(
            arLCMessage)
        var out: [UIAgentRun.Update] = []
        for id in order {
            guard var k = kept[id], k.open, id != parent else { continue }
            var next = k.parent
            var under = false
            var seen = Set<String>()
            for _ in 0..<UIAgentRun.Limits.depth {
                guard let p = next, seen.insert(p).inserted else { break }
                if p == parent {
                    under = true
                    break
                }
                next = kept[p]?.parent
            }
            guard under else { continue }
            let error =
                messages
                .first { $0["status"]?.string == "error" && ($0["name"] == nil || $0["name"]?.string == k.name) }
                .map { message in
                    let text = arText(arCoalesce(message["content"], .string(UIStrings.Status.toolFailed)))
                    return text.split(separator: "\n", omittingEmptySubsequences: false).first?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                }
            k.open = false
            kept[id] = k
            out.append(
                .spanEnd(id: id, endMs: time, status: error == nil ? .cancelled : .error, patch: .init(error: error)))
        }
        return out
    }
}
private func arLCMessage(_ raw: UIAgentRunJSON?) -> UIAgentRunJSON? {
    guard let raw, raw.object != nil else { return nil }
    return raw["kwargs"]?.object != nil ? raw["kwargs"] : raw
}
func arNumberText(_ n: Double) -> String {
    guard n.isFinite else { return "0" }
    if n.rounded(.towardZero) == n, abs(n) < 1e21 {
        return String(format: "%.0f", locale: Locale(identifier: "en_US_POSIX"), n)
    }
    return String(n)
}
