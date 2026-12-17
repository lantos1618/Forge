import Foundation

/// The pinned v0.13 AI stream protocol. Values are data, never executable markup.
public indirect enum UIAIValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([UIAIValue])
    case object([String: UIAIValue])
    public init(from decoder: any Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Double.self) {
            self = .number(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([UIAIValue].self) {
            self = .array(v)
        } else {
            self = .object(try c.decode([String: UIAIValue].self))
        }
    }
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
    public var string: String? {
        if case .string(let v) = self { return v }
        return nil
    }
    public subscript(_ key: String) -> UIAIValue? {
        if case .object(let v) = self { return v[key] }
        return nil
    }
    public func display(maximum: Int = 8000, pretty: Bool = true) -> String {
        let value: String
        if case .string(let s) = self {
            value = s
        } else {
            let encoder = JSONEncoder()
            encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
            value = (try? String(decoding: encoder.encode(self), as: UTF8.self)) ?? "null"
        }
        return value.utf16.count > maximum ? UIAIStream.cap(value, max(0, maximum - 1)) + "…" : value
    }
    public static func parse(_ text: String) -> UIAIValue? {
        try? JSONDecoder().decode(Self.self, from: Data(text.utf8))
    }
}
public enum UIAIRole: String, Sendable, Codable { case user, assistant, system }
public enum UIAIMessageStatus: String, Sendable, Codable { case streaming, done, error }
public enum UIAIPartState: String, Sendable, Codable { case streaming, done }
public enum UIAIToolState: String, Sendable, Codable {
    case pending, running
    case awaitingApproval = "awaiting-approval"
    case approved, denied, done, error
    public var label: String {
        switch self {
        case .pending: return "Preparing"
        case .running: return "Running"
        case .awaitingApproval: return UIStrings.Status.needsApproval
        case .approved: return UIStrings.Status.approved
        case .denied: return UIStrings.Status.denied
        case .done: return UIStrings.Status.done
        case .error: return UIStrings.Status.failed
        }
    }
}
public struct UIAITextPart: Sendable, Equatable, Codable {
    public var text: String, id: String?, state: UIAIPartState?
    public init(text: String, id: String? = nil, state: UIAIPartState? = nil) {
        self.text = text
        self.id = id
        self.state = state
    }
}
public struct UIAIApproval: Sendable, Equatable, Codable {
    public var summary: String?, approved: Bool?
    public init(summary: String? = nil, approved: Bool? = nil) {
        self.summary = summary
        self.approved = approved
    }
}
public struct UIAIToolPart: Sendable, Equatable, Codable {
    public var id, name: String, state: UIAIToolState, args: UIAIValue?, argsText: String?, result: UIAIValue?,
        error: String?, approval: UIAIApproval?
    public init(
        id: String, name: String, state: UIAIToolState = .pending, args: UIAIValue? = nil, argsText: String? = nil,
        result: UIAIValue? = nil, error: String? = nil, approval: UIAIApproval? = nil
    ) {
        self.id = id
        self.name = name
        self.state = state
        self.args = args
        self.argsText = argsText
        self.result = result
        self.error = error
        self.approval = approval
    }
}
public struct UIAISourcePart: Sendable, Equatable, Codable {
    public var url: String, title: String?, snippet: String?, id: String?
    public init(url: String, title: String? = nil, snippet: String? = nil, id: String? = nil) {
        self.url = url
        self.title = title
        self.snippet = snippet
        self.id = id
    }
}
public struct UIAIFilePart: Sendable, Equatable, Codable, Identifiable {
    public var id, name, mediaType: String, url: String?, size: Int?
    public init(
        id: String = UUID().uuidString, name: String, mediaType: String = "application/octet-stream",
        url: String? = nil, size: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.mediaType = mediaType
        self.url = url
        self.size = size
    }
}
public struct UIAIDataPart: Sendable, Equatable, Codable {
    public var name: String, data: UIAIValue, id: String?
    public init(name: String, data: UIAIValue, id: String? = nil) {
        self.name = name
        self.data = data
        self.id = id
    }
}
public enum UIAIPart: Sendable, Equatable, Codable {
    case text(UIAITextPart)
    case reasoning(UIAITextPart)
    case tool(UIAIToolPart)
    case source(UIAISourcePart)
    case file(UIAIFilePart)
    case data(UIAIDataPart)
    case error(String)
}
public struct UIAIMessage: Sendable, Equatable, Codable, Identifiable {
    public var id: String, role: UIAIRole, parts: [UIAIPart], status: UIAIMessageStatus?, createdAt: Double?,
        stopped: Bool, truncated: Bool, metadata: [String: UIAIValue]?
    public init(
        id: String = UUID().uuidString, role: UIAIRole, parts: [UIAIPart], status: UIAIMessageStatus? = nil,
        createdAt: Double? = nil, stopped: Bool = false, truncated: Bool = false, metadata: [String: UIAIValue]? = nil
    ) {
        self.id = id
        self.role = role
        self.parts = parts
        self.status = status
        self.createdAt = createdAt
        self.stopped = stopped
        self.truncated = truncated
        self.metadata = metadata
    }
    public var text: String {
        parts.compactMap {
            if case .text(let p) = $0, !p.text.isEmpty { return p.text }
            return nil
        }.joined(separator: "\n\n")
    }
    public var sources: [UIAISourcePart] {
        parts.compactMap {
            if case .source(let p) = $0 { return p }
            return nil
        }
    }
    public mutating func settle(_ status: UIAIMessageStatus) {
        self.status = status
        parts = parts.map {
            switch $0 {
            case .text(var p):
                if p.state == .streaming { p.state = .done }
                return .text(p)
            case .reasoning(var p):
                if p.state == .streaming { p.state = .done }
                return .reasoning(p)
            default: return $0
            }
        }
    }
}
public enum UIAIChunk: Sendable, Equatable {
    case start(messageID: String? = nil)
    case textDelta(String, id: String? = nil)
    case textEnd(id: String? = nil)
    case reasoningDelta(String, id: String? = nil)
    case reasoningEnd(id: String? = nil)
    case toolStart(id: String, name: String, args: UIAIValue? = nil, approval: UIAIApproval? = nil)
    case toolArgsDelta(id: String, delta: String)
    case toolArgs(id: String, args: UIAIValue, name: String? = nil)
    case toolApproval(id: String, summary: String? = nil)
    case toolResult(id: String, result: UIAIValue)
    case toolError(id: String, error: String)
    case source(UIAISourcePart)
    case file(UIAIFilePart)
    case data(UIAIDataPart)
    case finish, abort
    case error(String)
}
public enum UIAIStream {
    public static let version = 1, partChars = 200_000, argsChars = 100_000, partsLimit = 400, messagesLimit = 2_000,
        lineChars = 1_000_000, errorChars = 2_000
    /// Source caps count UTF-16 code units. A cap never emits an unpaired surrogate.
    public static func cap(_ text: String, _ count: Int) -> String {
        String(decoding: text.utf16.prefix(max(0, count)), as: UTF16.self)
    }
    public static func apply(_ chunk: UIAIChunk, to messages: [UIAIMessage]) -> [UIAIMessage] {
        var out = messages
        let open = out.last?.role == .assistant && out.last?.status == .streaming
        switch chunk {
        case .finish, .abort:
            guard open else { return out }
            out[out.count - 1].settle(.done)
            if chunk == .abort { out[out.count - 1].stopped = true }
            return out
        case .start(let id):
            if open, id == nil || id == out.last?.id { return out }
            if open { out[out.count - 1].settle(.done) }
            out.append(
                .init(id: id.map { cap($0, 200) } ?? UUID().uuidString, role: .assistant, parts: [], status: .streaming)
            )
            return Array(out.suffix(messagesLimit))
        default: break
        }
        var message = open ? out.removeLast() : UIAIMessage(role: .assistant, parts: [], status: .streaming)
        func add(_ p: UIAIPart) { if message.parts.count < partsLimit { message.parts.append(p) } }
        func tool(_ id: String, _ name: String? = nil, _ update: (inout UIAIToolPart) -> Void) {
            let index = message.parts.firstIndex {
                if case .tool(let t) = $0 { return t.id == id }
                return false
            }
            var t: UIAIToolPart
            if let index, case .tool(let old) = message.parts[index] {
                t = old
            } else {
                t = .init(id: cap(id, 200), name: name.map { cap($0, 200) } ?? "tool")
            }
            update(&t)
            if let index { message.parts[index] = .tool(t) } else { add(.tool(t)) }
        }
        func ask(_ t: inout UIAIToolPart, _ summary: String?) {
            guard t.approval?.approved == nil, ![UIAIToolState.done, .error, .denied, .approved].contains(t.state)
            else { return }
            t.state = .awaitingApproval
            t.approval = .init(summary: summary.map { cap($0, errorChars) } ?? t.approval?.summary)
        }
        switch chunk {
        case .textDelta(let delta, let id), .reasoningDelta(let delta, let id):
            guard !delta.isEmpty else { return messages }
            let reasoning: Bool
            if case .reasoningDelta = chunk { reasoning = true } else { reasoning = false }
            if let last = message.parts.last {
                var old: UIAITextPart?
                switch last {
                case .text(let p) where !reasoning: old = p
                case .reasoning(let p) where reasoning: old = p
                default: break
                }
                if var p = old, p.state == .streaming, id == nil || p.id == nil || p.id == id {
                    p.text = cap(p.text + delta, partChars)
                    message.parts[message.parts.count - 1] = reasoning ? .reasoning(p) : .text(p)
                } else {
                    let p = UIAITextPart(text: cap(delta, partChars), id: id, state: .streaming)
                    add(reasoning ? .reasoning(p) : .text(p))
                }
            } else {
                let p = UIAITextPart(text: cap(delta, partChars), id: id, state: .streaming)
                add(reasoning ? .reasoning(p) : .text(p))
            }
        case .textEnd(let id), .reasoningEnd(let id):
            let reasoning: Bool
            if case .reasoningEnd = chunk { reasoning = true } else { reasoning = false }
            for i in message.parts.indices.reversed() {
                var p: UIAITextPart?
                switch message.parts[i] {
                case .text(let v) where !reasoning: p = v
                case .reasoning(let v) where reasoning: p = v
                default: break
                }
                if var p, p.state == .streaming, id == nil || p.id == nil || p.id == id {
                    p.state = .done
                    message.parts[i] = reasoning ? .reasoning(p) : .text(p)
                    break
                }
            }
        case .toolStart(let id, let name, let args, let approval):
            tool(id, name) { t in
                if !name.isEmpty { t.name = cap(name, 200) }
                if let args { t.args = args }
                if let approval {
                    ask(&t, approval.summary)
                } else if args != nil, t.state == .pending {
                    t.state = .running
                }
            }
        case .toolArgsDelta(let id, let delta):
            tool(id) { t in
                t.argsText = cap((t.argsText ?? "") + delta, argsChars)
                if let parsed = UIAIValue.parse(t.argsText ?? "") { t.args = parsed }
            }
        case .toolArgs(let id, let args, let name):
            tool(id, name) { t in
                t.args = args
                t.argsText = nil
                if let name { t.name = cap(name, 200) }
                if t.state == .pending { t.state = .running }
            }
        case .toolApproval(let id, let summary): tool(id) { ask(&$0, summary) }
        case .toolResult(let id, let result):
            tool(id) { t in
                if t.approval?.approved != false {
                    t.state = .done
                    t.result = result
                }
            }
        case .toolError(let id, let error):
            tool(id) { t in
                t.state = .error
                t.error = cap(error, errorChars)
            }
        case .source(var p):
            guard !message.sources.contains(where: { $0.url == p.url }) else { return messages }
            p.url = cap(p.url, 2048)
            p.title = p.title.map { cap($0, 300) }
            p.snippet = p.snippet.map { cap($0, 1000) }
            add(.source(p))
        case .file(var p):
            p.url = p.url.map { cap($0, 2_000_000) }
            p.name = cap(p.name, 300)
            p.mediaType = cap(p.mediaType, 200)
            add(.file(p))
        case .data(var p):
            p.name = cap(p.name, 200)
            if let id = p.id,
                let i = message.parts.firstIndex(where: {
                    if case .data(let old) = $0 { return old.id == id && old.name == p.name }
                    return false
                })
            {
                message.parts[i] = .data(p)
            } else {
                add(.data(p))
            }
        case .error(let text):
            add(.error(cap(text, errorChars)))
            message.settle(.error)
        default: return messages
        }
        out.append(message)
        return Array(out.suffix(messagesLimit))
    }
}
