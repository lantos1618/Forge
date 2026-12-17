import Foundation

public struct UIInboxMessage: Sendable, Equatable, Codable {
    public enum Sender: String, Sendable, Codable { case me, them }
    public enum Status: String, Sendable, Codable { case sending, failed }
    public var id: String, from: Sender, text: String, status: Status?
    public init(id: String, from: Sender, text: String, status: Status? = nil) {
        self.id = id
        self.from = from
        self.text = text
        self.status = status
    }
}
public struct UIInboxConversation: Sendable, Equatable, Codable {
    public var id, name, role, location, timeZone: String, online: Bool, last: String, unread: Int?,
        messages: [UIInboxMessage], files: [String]
    public init(
        id: String, name: String, role: String, location: String, timeZone: String, online: Bool, last: String,
        unread: Int? = nil, messages: [UIInboxMessage] = [], files: [String] = []
    ) {
        self.id = id
        self.name = name
        self.role = role
        self.location = location
        self.timeZone = timeZone
        self.online = online
        self.last = last
        self.unread = unread
        self.messages = messages
        self.files = files
    }
}
/// Source ChatInbox data/effects owner. All time and IDs are host supplied;
/// delivery, native editor focus and genuine I/O are explicit typed effects.
public struct UIChatInbox: Sendable {
    public static let maximumMessages = 500
    // ECMAScript String.trim WhiteSpace + LineTerminator, including FEFF
    // and excluding Foundation-only whitespace such as0085.
    static let sourceWhitespace = CharacterSet(
        charactersIn:
            "\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
    )
    static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: sourceWhitespace) }
    public enum Pane: Sendable { case list, thread }
    public enum SendMode: Sendable { case none, immediate, pending }
    public enum Editor: String, Sendable, Hashable { case search, composer }
    public enum Effect: Sendable {
        case conversationsChanged([UIInboxConversation])
        case selectedChanged(String)
        case send(SendRequest)
        case cancel(SendRequest)
        case focus(Editor, preventScroll: Bool)
        case revealThreadBottom
        case call(UIInboxConversation)
        case profile(UIInboxConversation)
    }
    public struct SendRequest: Sendable, Equatable {
        public let generation: Int, conversationID, messageID, text: String
    }
    public enum Failure: Error, Sendable { case rejected }
    public enum Key: Sendable { case enter, space }
    public let controlledConversations, controlledSelection: Bool, sendMode: SendMode, allowsCall, allowsProfile: Bool
    public private(set) var conversations: [UIInboxConversation], selectedID: String, draft = "", query = "",
        pane: Pane = .list, details = false, typing: Set<String> = []
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false, direction = 0, dataRevision = 0
    var preparedWidth = 0.0, coarse = false, threadOffset = 0.0, listOffset = 0.0, detailsOffset = 0.0,
        textMetricRevision = 0
    private(set) var localTime = "–", localTimeRevision = 0
    var cachedTimeZones: [String: TimeZone] = [:]
    var latest: [UIInboxConversation], effects: [Effect] = [], requests: [String: SendRequest] = [:], generation = 0
    var detailMotion = UIFeedbackValue(0), threadMotion = UIFeedbackValue(1), scrollMotion = UIFeedbackValue(0)
    var mounted = false, hadThread = false, lastThreadKey = "", timeKey = "", clockWallTime: Double?,
        clockNext: Double?, messageEntries: [String: Double] = [:], unreadEntries: [String: Double] = [:],
        typingEntry: Double?, typingExit: Double?, previousTyping = false, preparedConversationID: String?
    var layoutCache: Layout?, drawingViewport: Rect?, bubbleCache: [String: Bubble] = [:], bubbleKey = "",
        bubbleMeasureWidth = -1.0, preparedMessages: [String: UIInboxMessage] = [:], threadHeight = 0.0,
        listHeight = 0.0, detailsHeight = 0.0
    public init(
        conversations: [UIInboxConversation]? = nil, defaultConversations: [UIInboxConversation] = [],
        selected: String? = nil, defaultSelected: String? = nil, sendMode: SendMode = .none, allowsCall: Bool = false,
        allowsProfile: Bool = false
    ) {
        let list = conversations ?? defaultConversations
        self.conversations = list
        latest = list
        selectedID = selected ?? defaultSelected ?? list.first?.id ?? ""
        controlledConversations = conversations != nil
        controlledSelection = selected != nil
        self.sendMode = sendMode
        self.allowsCall = allowsCall
        self.allowsProfile = allowsProfile
    }
    public var current: UIInboxConversation? { conversations.first { $0.id == selectedID } ?? conversations.first }
    public var shown: [UIInboxConversation] {
        let q = Self.trimmed(query).lowercased()
        return q.isEmpty ? conversations : conversations.filter { $0.name.lowercased().contains(q) }
    }
    public var isTyping: Bool { current.map { typing.contains($0.id) } ?? false }
    public var canSend: Bool { current != nil && !Self.trimmed(draft).isEmpty }
    public var isAnimating: Bool {
        visible
            && (detailMotion.isAnimating || threadMotion.isAnimating || scrollMotion.isAnimating
                || !messageEntries.isEmpty || !unreadEntries.isEmpty || typingEntry != nil || typingExit != nil
                || (isTyping && typingIsVisible && !reducedMotion))
    }
    public var nextDeadline: Double? { visible ? clockNext : nil }
    public var pendingRequests: [SendRequest] { requests.values.sorted { $0.generation < $1.generation } }
    public var threadIsShown: Bool { preparedWidth >= 620 || pane == .thread }
    public var detailsAreMounted: Bool {
        preparedWidth >= 860 || (threadIsShown && (details || detailMotion.isAnimating || detailMotion.value > 0))
    }
    public var detailsProgress: Double { preparedWidth >= 860 ? 1 : detailMotion.value }
    public var threadOpacity: Double { min(1, max(0, threadMotion.value)) }
    public var threadX: Double { 12 * Double(direction) * (1 - threadMotion.value) }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    mutating func propose(_ next: [UIInboxConversation]) {
        latest = next
        if !controlledConversations { apply(next) }
        effects.append(.conversationsChanged(next))
    }
    mutating func apply(_ next: [UIInboxConversation]) {
        guard next != conversations else { return }
        let old = Dictionary(conversations.map { ($0.id, $0.unread ?? 0) }, uniquingKeysWith: { $1 })
        if visible, !reducedMotion {
            for c in next where (c.unread ?? 0) > 0 && old[c.id] != c.unread { unreadEntries[c.id] = lastTime }
        }
        conversations = next
        dataRevision += 1
    }
    public mutating func synchronize(conversations: [UIInboxConversation], at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        latest = conversations
        apply(conversations)
    }
    public mutating func synchronize(selected: String, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        selectedID = selected
    }
    public mutating func setTyping(_ ids: Set<String>, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        typing = ids
    }
    public mutating func setQuery(_ query: String) {
        guard self.query != query else { return }
        self.query = query
        listOffset = 0
    }
    public mutating func setDraft(_ draft: String) { self.draft = draft }
    public mutating func select(_ id: String, at now: Double, coarse: Bool = false) {
        guard accepts(now), conversations.contains(where: { $0.id == id }) else { return }
        lastTime = now
        if id == selectedID {
            pane = .thread
            return
        }
        let a = conversations.firstIndex { $0.id == selectedID } ?? -1
        let b = conversations.firstIndex { $0.id == id } ?? -1
        direction = b > a ? 1 : (b < a ? -1 : 1)
        if !controlledSelection { selectedID = id }
        effects.append(.selectedChanged(id))
        pane = .thread
        draft = ""
        if conversations.first(where: { $0.id == id })?.unread != nil,
            conversations.first(where: { $0.id == id })?.unread != 0
        {
            propose(
                conversations.map {
                    var c = $0
                    if c.id == id { c.unread = 0 }
                    return c
                })
        }
        if !coarse { effects.append(.focus(.composer, preventScroll: true)) }
    }
    public mutating func back() {
        pane = .list
        threadOffset = 0
        scrollMotion.reset(0)
    }
    public mutating func setDetails(_ open: Bool, at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        details = open
        detailMotion.retarget(open ? 1 : 0, at: now, duration: 0.35, curve: .spring, snap: !visible || reducedMotion)
    }
    @discardableResult public mutating func key(
        _ key: Key, conversationID: String, at now: Double, coarse: Bool = false, modifiers: UICompositeModifiers = [],
        isComposing: Bool = false
    ) -> Bool {
        guard accepts(now), !modifiers.reservesNavigation, !isComposing else { return false }
        select(conversationID, at: now, coarse: coarse)
        return conversations.contains { $0.id == conversationID }
    }
    @discardableResult public mutating func send(messageID: String, at now: Double, wallTime: Double) -> SendRequest? {
        guard accepts(now), canSend, !messageID.isEmpty, let c = current,
            !latest.flatMap(\.messages).contains(where: { $0.id == messageID })
        else { return nil }
        lastTime = now
        let text = Self.trimmed(draft)
        draft = ""
        return deliver(
            conversationID: c.id, message: .init(id: messageID, from: .me, text: text), add: true, wallTime: wallTime)
    }
    @discardableResult public mutating func retry(
        conversationID: String, messageID: String, at now: Double, wallTime: Double
    ) -> SendRequest? {
        guard accepts(now),
            let message = latest.first(where: { $0.id == conversationID })?.messages.first(where: { $0.id == messageID }
            ), message.status == .failed
        else { return nil }
        lastTime = now
        return deliver(conversationID: conversationID, message: message, add: false, wallTime: wallTime)
    }
    mutating func deliver(conversationID: String, message: UIInboxMessage, add: Bool, wallTime: Double) -> SendRequest?
    {
        let key = conversationID + "\u{0}" + message.id
        if let old = requests.removeValue(forKey: key) { effects.append(.cancel(old)) }
        generation += 1
        let request = SendRequest(
            generation: generation, conversationID: conversationID, messageID: message.id, text: message.text)
        var outgoing = message
        outgoing.status = sendMode == .pending ? .sending : nil
        let next = latest.map { c in
            guard c.id == conversationID else { return c }
            var c = c
            if add {
                c.messages = Array((c.messages + [outgoing]).suffix(Self.maximumMessages))
                c.last = Self.formatTime(wallTime, zone: nil)
            } else {
                c.messages = c.messages.map { $0.id == message.id ? outgoing : $0 }
            }
            return c
        }
        if sendMode != .none {
            if sendMode == .pending { requests[key] = request }
            effects.append(.send(request))
        }
        propose(next)
        return sendMode == .none ? nil : request
    }
    @discardableResult public mutating func complete(
        _ request: SendRequest, result: Result<Void, Failure>, at now: Double
    ) -> Bool {
        guard accepts(now), requests[request.conversationID + "\u{0}" + request.messageID] == request else {
            return false
        }
        lastTime = now
        requests.removeValue(forKey: request.conversationID + "\u{0}" + request.messageID)
        let status: UIInboxMessage.Status?
        switch result {
        case .success: status = nil
        case .failure: status = .failed
        }
        propose(
            latest.map { c in
                var c = c
                if c.id == request.conversationID {
                    c.messages = c.messages.map { m in
                        var m = m
                        if m.id == request.messageID { m.status = status }
                        return m
                    }
                }
                return c
            })
        return true
    }
    public mutating func call() { if allowsCall, let c = current { effects.append(.call(c)) } }
    public mutating func profile() { if allowsProfile, let c = current { effects.append(.profile(c)) } }
    public mutating func invalidateRequests() {
        for request in pendingRequests { effects.append(.cancel(request)) }
        requests.removeAll()
        generation += 1
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        invalidateRequests()
        advance(at: now, visible: false, reducedMotion: reducedMotion, wallTime: nil)
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool, wallTime: Double?) {
        guard accepts(now) else { return }
        let entering = visible && !self.visible
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        let snap = !visible || reducedMotion
        detailMotion.advance(at: now, snap: snap)
        threadMotion.advance(at: now, snap: snap)
        scrollMotion.advance(at: now, snap: snap)
        threadOffset = scrollMotion.value
        messageEntries = messageEntries.filter { now - $0.value < 0.3 }
        unreadEntries = unreadEntries.filter { now - $0.value < 0.55 }
        if typingEntry.map({ now - $0 >= 0.3 }) == true { typingEntry = nil }
        if typingExit.map({ now - $0 >= 0.1 }) == true { typingExit = nil }
        if snap {
            messageEntries = [:]
            unreadEntries = [:]
            typingEntry = nil
            typingExit = nil
        }
        if !visible {
            clockNext = nil
        } else if entering || clockNext == nil || now >= clockNext! {
            if let wallTime, wallTime.isFinite {
                clockWallTime = wallTime
                clockNext = now + 30
            } else {
                clockNext = nil
            }
        }
        if let c = current {
            let key = c.timeZone + "|" + (clockWallTime.map { String($0) } ?? "nil")
            if timeKey != key {
                timeKey = key
                if let wallTime = clockWallTime {
                    localTime = formatLocalTime(wallTime, zone: c.timeZone)
                } else {
                    localTime = "–"
                }
                localTimeRevision += 1
            }
        }
    }
    mutating func formatLocalTime(_ wallTime: Double, zone identifier: String) -> String {
        let zone: TimeZone
        if let cached = cachedTimeZones[identifier] {
            zone = cached
        } else {
            zone = TimeZone(identifier: identifier) ?? TimeZone.current
            // Bound caller supplied identifiers without sharing mutable caches
            // or non-Sendable formatters between value-typed inbox owners.
            if cachedTimeZones.count >= 64 { cachedTimeZones.removeAll(keepingCapacity: true) }
            cachedTimeZones[identifier] = zone
        }
        return Self.formatTime(wallTime, zone: zone)
    }
    static func formatTime(_ wallTime: Double, zone: TimeZone?) -> String {
        guard wallTime.isFinite, abs(wallTime) <= 8.64e15 else { return "–" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone ?? TimeZone.current
        f.dateFormat = "HH:mm"
        return f.string(from: Date(timeIntervalSince1970: wallTime / 1000))
    }
}
