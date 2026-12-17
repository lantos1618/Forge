import Foundation

struct UIStreamFraming: Sendable {
    enum Mode: Sendable { case ndjson, sse }
    enum Policy: Sendable { case chat, agentRun }
    enum Frame {
        case payload(String)
        case malformed(String)
    }

    private(set) var mode: Mode?
    let maxChars: Int
    private let policy: Policy
    private var event: [String] = [], eventChars = 0, discardingEvent = false

    init(mode: Mode? = nil, maxChars: Int, policy: Policy) {
        self.mode = mode
        self.maxChars = max(1, maxChars)
        self.policy = policy
    }

    mutating func discardEvent() {
        guard mode == .sse else { return }
        event.removeAll()
        eventChars = 0
        discardingEvent = true
    }

    mutating func finish() -> Frame? { mode == .sse ? consume("") : nil }

    mutating func consume(_ raw: String) -> Frame? {
        let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
        if mode != .sse {
            let space: CharacterSet = policy == .chat ? .whitespaces : .whitespacesAndNewlines
            guard !line.trimmingCharacters(in: space).isEmpty else { return nil }
            if mode == nil {
                mode = [":", "data:", "event:", "id:", "retry:"].contains(where: line.hasPrefix) ? .sse : .ndjson
            }
            if mode == .ndjson { return line.utf16.count <= maxChars ? .payload(line) : .malformed(line) }
        }
        if line.isEmpty {
            defer {
                event.removeAll(keepingCapacity: policy == .agentRun)
                eventChars = 0
                discardingEvent = false
            }
            return event.isEmpty || discardingEvent ? nil : .payload(event.joined(separator: "\n"))
        }
        guard !line.hasPrefix(":") else { return nil }
        guard line.hasPrefix("data:") else {
            guard policy == .chat else { return nil }
            let known = ["event", "id", "retry"].contains {
                line == $0 || line.hasPrefix($0 + " ") || line.hasPrefix($0 + ":")
            }
            return known ? nil : .malformed(line)
        }
        guard !discardingEvent else { return nil }
        var data = String(line.dropFirst(5))
        if data.hasPrefix(" ") { data.removeFirst() }
        let separator = policy == .agentRun && !event.isEmpty ? 1 : 0
        let count = data.utf16.count
        guard count <= maxChars - eventChars - separator else {
            discardEvent()
            return .malformed(data)
        }
        eventChars += count + separator
        event.append(data)
        return nil
    }
}
