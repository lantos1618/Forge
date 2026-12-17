import Foundation

extension UIAIStream {
    /// Maps native protocol and AI SDK UI-message events; unknown metadata has no visible effect.
    public static func chunk(_ value: UIAIValue) -> UIAIChunk? {
        if case .string(let s) = value { return s.isEmpty ? nil : .textDelta(s) }
        guard case .object(let v) = value, let type = v["type"]?.string else { return nil }
        func s(_ key: String) -> String? { v[key]?.string }
        func text(_ key: String, _ fallback: String = "") -> String {
            s(key) ?? v[key]?.display(pretty: false) ?? fallback
        }
        let id = s("toolCallId") ?? s("id")
        let partID = s("id")
        switch type {
        case "start": return .start(messageID: s("messageId"))
        case "text-delta": return s("delta").map { .textDelta($0, id: partID) }
        case "reasoning-delta": return s("delta").map { .reasoningDelta($0, id: partID) }
        case "text-end": return .textEnd(id: partID)
        case "reasoning-end": return .reasoningEnd(id: partID)
        case "tool-start", "tool-input-start":
            guard let id else { return nil }
            let approval: UIAIApproval?
            switch v["needsApproval"] {
            case .bool(true): approval = .init()
            case .object(let a): approval = .init(summary: a["summary"]?.string)
            default: approval = nil
            }
            return .toolStart(id: id, name: s("name") ?? s("toolName") ?? "tool", args: v["args"], approval: approval)
        case "tool-args-delta", "tool-input-delta":
            guard let id, let delta = s("delta") ?? s("inputTextDelta") else { return nil }
            return .toolArgsDelta(id: id, delta: delta)
        case "tool-args", "tool-input-available":
            guard let id else { return nil }
            return .toolArgs(id: id, args: v["args"] ?? v["input"] ?? .null, name: s("name") ?? s("toolName"))
        case "tool-approval", "tool-approval-request":
            guard let id else { return nil }
            return .toolApproval(id: id, summary: s("summary"))
        case "tool-result", "tool-output-available":
            guard let id else { return nil }
            return .toolResult(id: id, result: v["result"] ?? v["output"] ?? .null)
        case "tool-error", "tool-output-error", "tool-input-error":
            guard let id else { return nil }
            return .toolError(
                id: id, error: cap(s("error") ?? s("errorText") ?? UIStrings.Status.toolFailed, errorChars))
        case "source", "source-url":
            guard let url = s("url") else { return nil }
            return .source(.init(url: url, title: s("title"), snippet: s("snippet"), id: s("sourceId") ?? partID))
        case "file":
            guard let url = s("url") else { return nil }
            return .file(
                .init(
                    name: s("name") ?? s("filename") ?? "file", mediaType: s("mediaType") ?? "application/octet-stream",
                    url: url))
        case "data":
            guard let name = s("name") else { return nil }
            return .data(.init(name: name, data: v["data"] ?? .null, id: partID))
        case "finish": return .finish
        case "abort": return .abort
        case "error": return .error(cap(s("message") ?? text("errorText"), errorChars))
        default:
            if type.hasPrefix("data-"), type.count > 5 {
                return .data(.init(name: String(type.dropFirst(5)), data: v["data"] ?? .null, id: partID))
            }
            return nil
        }
    }
}

/// Incremental SSE/NDJSON decoder. Lines may split at any byte, including inside UTF-8.
public struct UIAIStreamParser: Sendable {
    public enum Format: Sendable { case auto, sse, ndjson }
    public struct End: Sendable, Equatable {
        public let terminated: Bool, chunks: Int, malformed: Int
        public var truncated: Bool { !terminated && chunks > 0 }
        public var unreadable: Bool { !terminated && chunks == 0 }
    }
    public private(set) var malformedLines: [String] = [], chunks = 0, malformed = 0, terminated = false
    private var framing: UIStreamFraming, buffer = Data(), dropping = false
    private let maxBytes: Int
    public init(format: Format = .auto, maxChars: Int = UIAIStream.lineChars) {
        let mode: UIStreamFraming.Mode? = format == .auto ? nil : format == .sse ? .sse : .ndjson
        framing = .init(mode: mode, maxChars: maxChars, policy: .chat)
        maxBytes = framing.maxChars > Int.max / 4 ? Int.max : framing.maxChars * 4
    }
    private mutating func bad(_ text: String) {
        malformed += 1
        malformedLines.append(UIAIStream.cap(text, 201))
        if malformedLines.count > 100 { malformedLines.removeFirst() }
    }
    private mutating func decode(_ text: String) -> [UIAIChunk] {
        if text.trimmingCharacters(in: .whitespacesAndNewlines) == "[DONE]" {
            terminated = true
            return []
        }
        guard let json = UIAIValue.parse(text) else {
            bad(text)
            return []
        }
        guard let chunk = UIAIStream.chunk(json) else { return [] }
        chunks += 1
        if chunk == .finish || chunk == .abort { terminated = true }
        if case .error = chunk { terminated = true }
        return [chunk]
    }
    private mutating func decode(_ frame: UIStreamFraming.Frame?) -> [UIAIChunk] {
        switch frame {
        case .payload(let text): return decode(text)
        case .malformed(let text): bad(text)
        case nil: break
        }
        return []
    }
    public mutating func feed(_ data: Data) -> [UIAIChunk] {
        guard !terminated else { return [] }
        var out: [UIAIChunk] = []
        for byte in data {
            if byte == 10 {
                if dropping {
                    dropping = false
                    buffer.removeAll(keepingCapacity: true)
                } else {
                    out += decode(framing.consume(String(decoding: buffer, as: UTF8.self)))
                    buffer.removeAll(keepingCapacity: true)
                }
                if terminated { break }
            } else if !dropping {
                buffer.append(byte)
                if buffer.count > maxBytes {
                    bad(String(decoding: buffer.prefix(804), as: UTF8.self))
                    buffer.removeAll(keepingCapacity: true)
                    dropping = true
                    framing.discardEvent()
                }
            }
        }
        return out
    }
    public mutating func finish() -> ([UIAIChunk], End) {
        var out: [UIAIChunk] = []
        if !terminated {
            if !buffer.isEmpty, !dropping {
                out += decode(framing.consume(String(decoding: buffer, as: UTF8.self)))
                buffer.removeAll()
            }
            if !terminated { out += decode(framing.finish()) }
        }
        return (out, .init(terminated: terminated, chunks: chunks, malformed: malformed))
    }
    /// Consumes any real async byte sequence. Cancellation terminates its task and underlying cooperative iterator.
    public static func stream<S: AsyncSequence & Sendable>(_ bytes: S, format: Format = .auto) -> AsyncThrowingStream<
        UIAIChunk, any Error
    > where S.Element == Data {
        AsyncThrowingStream { continuation in
            let task = Task {
                var parser = UIAIStreamParser(format: format)
                do {
                    for try await data in bytes {
                        try Task.checkCancellation()
                        for chunk in parser.feed(data) { continuation.yield(chunk) }
                        if parser.terminated { break }
                    }
                    let (tail, end) = parser.finish()
                    for chunk in tail { continuation.yield(chunk) }
                    if end.truncated { throw UIAIChatError.truncated }
                    if end.unreadable { throw UIAIChatError.unreadable }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }
}
