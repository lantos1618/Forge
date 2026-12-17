import Foundation

/// Fresh value mapper per source. Every unstamped part uses the host's supplied epoch clock.
public struct UIAgentRunAISDKMapper: Sendable {
    public var name: String, pricing: UIAgentRun.Pricing
    private var started = false, root = "run:root", step = 0, llm: String?, lastLLM: String?, explicit = false,
        model: String?, ended = false
    private var tools: [String] = [], toolSet = Set<String>(), lastUsage: [String: UIAgentRun.Tokens] = [:]
    public init(name: String = "streamText", pricing: UIAgentRun.Pricing = [:], model: String? = nil) {
        self.name = name
        self.pricing = pricing
        self.model = model
    }
    public mutating func map(_ raw: UIAgentRunJSON, nowMs: Double) -> [UIAgentRun.Update] {
        guard let p = raw.object, let type = p["type"]?.string, !ended else { return [] }
        let t = arFinite(nowMs) ?? 0
        var out: [UIAgentRun.Update] = []
        if type != "start" { out += begin(t) }
        let toolID = arCoalesce(p["toolCallId"], p["id"])
        let tid = toolID.map { root + ":tool:" + arString($0) }
        let meta = arCoalesce(p["messageMetadata"], type == "message-metadata" ? p["metadata"] : nil)?.object
        if let meta {
            if let m = arCoalesce(meta["model"], meta["modelId"])?.string { model = m }
            if let usage = arUsage(meta["usage"]), let target = llm ?? lastLLM, type != "start", type != "finish" {
                lastUsage[target] = usage
                out.append(
                    .spanUpdate(
                        id: target,
                        patch: .init(
                            model: model, tokens: usage,
                            costUsd: UIAgentRun.spanCost(model: model, tokens: usage, pricing: pricing))))
            }
        }
        switch type {
        case "start": out += begin(t, id: arPresent(p["messageId"]).map { arString($0) })
        case "start-step":
            explicit = true
            out += close(t)
            out += open(t)
        case "finish-step": out += close(t)
        case "text-start", "text-delta", "reasoning-start", "reasoning-delta":
            if llm == nil && !explicit { out += open(t) }
        case "tool-input-start", "tool-start", "tool-input-available", "tool-args":
            guard let tid, !toolSet.contains(tid), toolSet.count < UIAgentRun.Limits.spans else { break }
            if !explicit { out += close(t) }
            toolSet.insert(tid)
            tools.append(tid)
            var attrs: [String: UIAgentRunJSON] = [:]
            attrs["toolCallId"] = toolID
            attrs["input"] = arCoalesce(p["input"], p["args"])
            out.append(
                .spanStart(
                    .init(
                        id: tid, parentId: root, kind: .tool,
                        name: arCoalesce(p["toolName"], p["name"])?.string ?? "tool", startMs: t, attributes: attrs)))
        case "tool-approval-request", "tool-approval":
            if let tid {
                out.append(
                    .event(
                        .init(id: tid + ":approval", kind: .approval, atMs: t, label: "approval requested", spanId: tid)
                    ))
            }
        case "tool-output-available", "tool-result":
            if let tid, removeTool(tid) {
                var attrs: [String: UIAgentRunJSON] = [:]
                attrs["output"] = arCoalesce(p["output"], p["result"])
                out.append(.spanEnd(id: tid, endMs: t, status: .ok, patch: .init(attributes: attrs)))
            }
        case "tool-output-error", "tool-input-error", "tool-error":
            if let tid, removeTool(tid) {
                out.append(
                    .spanEnd(
                        id: tid, endMs: t, status: .error,
                        patch: .init(
                            error: arText(arCoalesce(p["errorText"], p["error"], .string(UIStrings.Status.toolFailed))))
                    ))
            }
        case "tool-output-denied":
            if let tid, removeTool(tid) {
                out.append(.spanEnd(id: tid, endMs: t, status: .cancelled))
                out.append(.event(.init(id: tid + ":denied", kind: .approval, atMs: t, label: "denied", spanId: tid)))
            }
        case "finish": out += finish(t, status: .ok)
        case "abort": out += finish(t, status: .cancelled)
        case "error":
            out += finish(
                t, status: .error, error: arText(arCoalesce(p["errorText"], p["message"], .string("Stream error"))))
        default: break
        }
        return out
    }
    private mutating func begin(_ t: Double, id: String? = nil) -> [UIAgentRun.Update] {
        guard !started else { return [] }
        started = true
        let id = id ?? "run"
        root = id + ":root"
        return [
            .runStart(at: t, id: id, name: name), .spanStart(.init(id: root, kind: .agent, name: name, startMs: t)),
        ]
    }
    private mutating func open(_ t: Double) -> [UIAgentRun.Update] {
        guard step < UIAgentRun.Limits.spans else { return [] }
        step += 1
        let id = root + ":step\(step)"
        llm = id
        lastLLM = id
        return [
            .spanStart(
                .init(
                    id: id, parentId: root, kind: .llm, name: "Step \(step)", model: model, startMs: t,
                    attributes: ["step": .number(Double(step))]))
        ]
    }
    private mutating func close(_ t: Double) -> [UIAgentRun.Update] {
        guard let id = llm else { return [] }
        llm = nil
        let usage = lastUsage[id]
        return [
            .spanEnd(
                id: id, endMs: t,
                patch: .init(tokens: usage, costUsd: UIAgentRun.spanCost(model: model, tokens: usage, pricing: pricing))
            )
        ]
    }
    private mutating func removeTool(_ id: String) -> Bool {
        guard toolSet.remove(id) != nil else { return false }
        tools.removeAll { $0 == id }
        return true
    }
    private mutating func finish(_ t: Double, status: UIAgentRun.Status, error: String? = nil) -> [UIAgentRun.Update] {
        guard !ended else { return [] }
        ended = true
        var out = close(t)
        out += tools.map { .spanEnd(id: $0, endMs: t, status: .cancelled) }
        tools.removeAll()
        toolSet.removeAll()
        out.append(.spanEnd(id: root, endMs: t, status: status, patch: .init(error: error)))
        out.append(.runEnd(at: t, status: status))
        return out
    }
}
