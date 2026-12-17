import Foundation

/// Source-faithful mentions and slash commands, independent of any window or editor.
public struct UIMentionsInput: Sendable {
    public enum Trigger: String, Sendable {
        case mention = "@"
        case command = "/"
    }
    public enum Key: Sendable { case up, down, enter, tab, escape, other }
    public enum Effect: Sendable, Equatable {
        case documentChanged(generation: UInt64)
        case focus(generation: UInt64)
        case sent(segments: [UIMentionSegment], text: String)
        case shake
    }
    public struct Suggestion: Sendable, Equatable {
        public let id, label: String, hint: String?, kind: UIMentionSegment.Kind
    }
    public struct Query: Sendable, Equatable {
        public let trigger: Trigger, term: String, range: NSRange
    }
    public private(set) var people: [UIMentionPerson], commands: [UIMentionCommand], document = UIMentionsDocument()
    public private(set) var selection = NSRange(location: 0, length: 0), query: Query?, active = 0
    public private(set) var generation: UInt64 = 1
    public private(set) var isComposing = false, focused = false, lastSent: [UIMentionSegment]?,
        sendRevision: UInt64 = 0
    /// Changes for every native mutation. `generation` is the native callback
    /// lease and changes only when a model edit replaces native editor content.
    private(set) var documentRevision: UInt64 = 0
    public var customPlaceholder: String?
    private var effects: [Effect] = []
    public init(people: [UIMentionPerson] = [], commands: [UIMentionCommand] = [], placeholder: String? = nil) {
        self.people = people
        self.commands = commands
        customPlaceholder = placeholder
    }
    public var placeholder: String {
        customPlaceholder
            ?? ("Write a message…"
                + (people.isEmpty ? (commands.isEmpty ? "" : " try /") : (commands.isEmpty ? " try @" : " try @ or /")))
    }
    public var suggestions: [Suggestion] {
        guard let query else { return [] }
        if query.trigger == .mention {
            return people.filter { query.term.isEmpty || $0.name.lowercased().contains(query.term) }.map {
                .init(id: $0.id, label: $0.name, hint: $0.sub, kind: .mention)
            }
        }
        return commands.filter { String($0.cmd.dropFirst()).hasPrefix(query.term) }.map {
            .init(id: $0.cmd, label: $0.cmd, hint: $0.hint, kind: .command)
        }
    }
    public var open: Bool { query != nil && !suggestions.isEmpty }
    public var activeIndex: Int { min(active, max(0, suggestions.count - 1)) }
    public var popupLabel: String { query?.trigger == .command ? "Commands" : "People" }
    public mutating func synchronizeOptions(people: [UIMentionPerson], commands: [UIMentionCommand]) {
        self.people = people
        self.commands = commands
        active = min(active, max(0, suggestions.count - 1))
    }
    public mutating func focus(_ focused: Bool) {
        self.focused = focused
        if !focused { query = nil }
    }
    public mutating func dismiss() { query = nil }
    /// Native snapshots retain genuine token runs through UIMentionsDocument;
    /// callers must echo the generation of the descriptor they actually mounted.
    @discardableResult public mutating func update(
        document: UIMentionsDocument, selection: NSRange, isComposing: Bool, generation: UInt64
    ) -> Bool {
        guard self.generation == generation, document.valid(selection) else { return false }
        var incoming = document
        incoming.preserveIdentityCounter(from: self.document)
        let edited = self.document != incoming
        self.document = incoming
        self.selection = selection
        self.isComposing = isComposing
        if edited { changed(invalidateNative: false) }
        detect()
        return true
    }
    @discardableResult public mutating func replaceSelection(with plainText: String) -> Bool {
        guard !isComposing, document.replace(selection, with: plainText) else { return false }
        selection = NSRange(location: selection.location + plainText.utf16.count, length: 0)
        changed()
        detect()
        return true
    }
    /// Detection is restricted to one text run. A native attachment forms the same
    /// boundary as the source's non-editable span; ASCII \w matches JavaScript.
    public mutating func detect() {
        guard document.valid(selection) else {
            query = nil
            return
        }
        let caret = selection.location
        let lower = (document.tokens.last(where: { $0.location < caret })?.location).map { $0 + 1 } ?? 0
        let prefix = (document.text as NSString).substring(with: NSRange(location: lower, length: caret - lower))
        guard
            let regex = try? NSRegularExpression(
                pattern: "(^|[" + UICommandPalette.sourceWhitespacePattern + "])([@/])([A-Za-z0-9_]*)$"),
            let match = regex.firstMatch(in: prefix, range: NSRange(location: 0, length: prefix.utf16.count)),
            let trigger = Trigger(rawValue: (prefix as NSString).substring(with: match.range(at: 2)))
        else {
            query = nil
            return
        }
        if query?.trigger != trigger { active = 0 }
        let start = lower + match.range(at: 2).location
        query = .init(
            trigger: trigger, term: (prefix as NSString).substring(with: match.range(at: 3)).lowercased(),
            range: NSRange(location: start, length: caret - start))
        active = min(active, max(0, suggestions.count - 1))
    }
    @discardableResult public mutating func choose(_ index: Int) -> Bool {
        guard !isComposing, let query, suggestions.indices.contains(index) else { return false }
        let option = suggestions[index]
        let value = option.kind == .mention ? "@" + option.label : option.label
        guard document.insert(kind: option.kind, id: option.id, value: value, replacing: query.range) else {
            return false
        }
        selection = NSRange(location: query.range.location + 2, length: 0)
        self.query = nil
        changed()
        effects.append(.focus(generation: generation))
        return true
    }
    public mutating func hover(_ index: Int) { if suggestions.indices.contains(index) { active = index } }
    /// Home/End and horizontal movement remain native. Input lists stop at their
    /// edges. Shift+Enter inserts a native newline only while the list is closed.
    @discardableResult public mutating func key(_ key: Key, shift: Bool = false, isComposing: Bool = false) -> Bool {
        guard !isComposing, !self.isComposing else { return false }
        if open {
            switch key {
            case .up:
                active = max(0, activeIndex - 1)
                return true
            case .down:
                active = min(suggestions.count - 1, activeIndex + 1)
                return true
            case .enter, .tab: return choose(activeIndex)
            case .escape:
                query = nil
                return true
            case .other: return false
            }
        }
        if key == .enter && !shift { return send() }
        return false
    }
    @discardableResult public mutating func send() -> Bool {
        guard !isComposing else { return false }
        guard !Self.trim(document.displayText).isEmpty else {
            effects.append(.shake)
            return true
        }
        let segments = document.segments(people: people, commands: commands)
        let text = Self.trim(segments.map(\.value).joined())
        lastSent = segments
        sendRevision &+= 1
        effects.append(.sent(segments: segments, text: text))
        document.clear()
        selection = NSRange(location: 0, length: 0)
        query = nil
        changed()
        effects.append(.focus(generation: generation))
        return true
    }
    private mutating func changed(invalidateNative: Bool = true) {
        documentRevision &+= 1
        if invalidateNative { generation &+= 1 }
        effects.append(.documentChanged(generation: generation))
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public static func trim(_ text: String) -> String { UICommandPalette.sourceTrim(text) }
}
