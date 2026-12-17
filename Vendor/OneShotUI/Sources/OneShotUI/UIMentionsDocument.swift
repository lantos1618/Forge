import Foundation

public struct UIMentionPerson: Sendable, Equatable {
    public let id, name: String
    public let sub: String?
    public init(id: String, name: String, sub: String? = nil) {
        self.id = id
        self.name = name
        self.sub = sub
    }
}
public struct UIMentionCommand: Sendable, Equatable {
    public let cmd, hint: String
    public init(cmd: String, hint: String) {
        self.cmd = cmd
        self.hint = hint
    }
}
/// Exactly the source onSend payload. Token values are rebuilt from current options.
public struct UIMentionSegment: Sendable, Equatable {
    public enum Kind: String, Sendable { case text, mention, command }
    public let type: Kind, value: String, id: String?
    public init(type: Kind, value: String, id: String? = nil) {
        self.type = type
        self.value = value
        self.id = id
    }
}

/// A native editor document. An inserted chip occupies one UTF16 attachment unit.
/// Plain strings, including text resembling tokens or object replacement characters,
/// never acquire token provenance. All editing ranges use native UTF16 coordinates.
public struct UIMentionsDocument: Sendable, Equatable {
    public struct Token: Sendable, Equatable {
        public let identity: UInt64, location: Int, kind: UIMentionSegment.Kind, id: String, value: String
        fileprivate init(identity: UInt64, location: Int, kind: UIMentionSegment.Kind, id: String, value: String) {
            self.identity = identity
            self.location = location
            self.kind = kind
            self.id = id
            self.value = value
        }
    }
    public struct TokenLocation: Sendable, Equatable {
        public let identity: UInt64, location: Int
        public init(identity: UInt64, location: Int) {
            self.identity = identity
            self.location = location
        }
    }
    public private(set) var text: String, tokens: [Token] = []
    private var serial: UInt64 = 0
    mutating func preserveIdentityCounter(from previous: Self) { serial = max(serial, previous.serial) }
    public init(_ text: String = "") { self.text = text }
    public var utf16Count: Int { text.utf16.count }
    public var isEmpty: Bool { text.isEmpty }
    public var displayText: String {
        var result = text
        for token in tokens.reversed() {
            result = (result as NSString).replacingCharacters(
                in: NSRange(location: token.location, length: 1), with: token.value)
        }
        return result
    }
    public func valid(_ range: NSRange) -> Bool {
        let source = text as NSString
        let count = source.length
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0, range.location <= count,
            range.length <= count - range.location
        else { return false }
        func boundary(_ i: Int) -> Bool {
            guard i > 0, i < count else { return true }
            return !(0xd800...0xdbff).contains(source.character(at: i - 1))
                || !(0xdc00...0xdfff).contains(source.character(at: i))
        }
        return boundary(range.location) && boundary(range.location + range.length)
    }
    /// Refuses split surrogate pairs; selecting or deleting an attachment removes it atomically.
    @discardableResult public mutating func replace(_ range: NSRange, with plainText: String) -> Bool {
        guard valid(range) else { return false }
        let end = range.location + range.length
        let delta = plainText.utf16.count - range.length
        tokens = tokens.compactMap { token in
            if token.location >= range.location && token.location < end { return nil }
            return Token(
                identity: token.identity, location: token.location >= end ? token.location + delta : token.location,
                kind: token.kind, id: token.id, value: token.value)
        }
        text = (text as NSString).replacingCharacters(in: range, with: plainText)
        return true
    }
    /// Only the component's option selection can create these runs.
    mutating func insert(kind: UIMentionSegment.Kind, id: String, value: String, replacing range: NSRange) -> Bool {
        guard replace(range, with: "\u{fffc}\u{00a0}") else { return false }
        serial &+= 1
        tokens.append(Token(identity: serial, location: range.location, kind: kind, id: id, value: value))
        tokens.sort { $0.location < $1.location }
        return true
    }
    /// Reconciles genuine native attributed runs against this document's known tokens.
    /// Unknown identities, duplicate identities and runs outside U+FFFC are plain text.
    public func reconciling(text: String, tokenLocations: [TokenLocation], knownTokens: [Token] = []) -> Self {
        var result = self
        var seen = Set<UInt64>()
        var used = Set<Int>()
        let units = Array(text.utf16)
        let known = Dictionary(
            (tokens + knownTokens).map { ($0.identity, $0) }, uniquingKeysWith: { first, _ in first })
        result.text = text
        result.tokens = tokenLocations.compactMap { run in
            guard units.indices.contains(run.location), units[run.location] == 0xfffc, let token = known[run.identity],
                seen.insert(run.identity).inserted, used.insert(run.location).inserted
            else { return nil }
            return Token(
                identity: token.identity, location: run.location, kind: token.kind, id: token.id, value: token.value)
        }.sorted { $0.location < $1.location }
        return result
    }
    public mutating func clear() {
        text = ""
        tokens = []
    }
    /// NBSP becomes an ordinary space in text segments. The segment list keeps
    /// leading/trailing whitespace; only onSend's joined text argument is trimmed.
    public func segments(people: [UIMentionPerson], commands: [UIMentionCommand]) -> [UIMentionSegment] {
        var result: [UIMentionSegment] = []
        var offset = 0
        func appendText(_ text: String) {
            guard !text.isEmpty else { return }
            let value = text.replacingOccurrences(of: "\u{00a0}", with: " ")
            if let last = result.last, last.type == .text {
                result[result.count - 1] = .init(type: .text, value: last.value + value)
            } else {
                result.append(.init(type: .text, value: value))
            }
        }
        for token in tokens {
            appendText((text as NSString).substring(with: NSRange(location: offset, length: token.location - offset)))
            if token.kind == .mention, let person = people.first(where: { $0.id == token.id }) {
                result.append(.init(type: .mention, value: "@" + person.name, id: token.id))
            } else if token.kind == .command, let command = commands.first(where: { $0.cmd == token.id }) {
                result.append(.init(type: .command, value: command.cmd, id: token.id))
            } else {
                appendText(token.value)
            }
            offset = token.location + 1
        }
        appendText((text as NSString).substring(from: offset))
        return result
    }
}
