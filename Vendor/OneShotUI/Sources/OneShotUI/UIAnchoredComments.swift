import Foundation

/// Controlled or locally owned comments anchored to original document UTF-16
/// ranges. Native text editing, identity, epoch time and external effects are
/// injected; this value performs no clipboard, storage, network or Date.now I/O.
public struct UIAnchoredComments: Sendable {
    public enum Run: Sendable, Equatable {
        case text(String)
        case anchor(thread: String, text: String)
        public var text: String {
            switch self {
            case .text(let s), .anchor(_, let s): s
            }
        }
        public var thread: String? { if case .anchor(let id, _) = self { id } else { nil } }
    }
    public struct Message: Sendable, Equatable {
        public var id, author, text: String, time: String?, createdAt: Double?
        public init(id: String, author: String, text: String, time: String? = nil, createdAt: Double? = nil) {
            self.id = id
            self.author = author
            self.text = text
            self.time = time
            self.createdAt = createdAt
        }
    }
    public struct Thread: Sendable, Equatable {
        public var id: String, messages: [Message], reactions: [String: Int], mine: [String], resolved: Bool
        public init(
            id: String, messages: [Message], reactions: [String: Int] = [:], mine: [String] = [], resolved: Bool = false
        ) {
            self.id = id
            self.messages = messages
            self.reactions = reactions
            self.mine = mine
            self.resolved = resolved
        }
    }
    public enum Control: Sendable, Hashable {
        case anchor(paragraph: Int, run: Int)
        case input(String)
        case reply(String)
        case reaction(thread: String, emoji: String)
        case resolve(String)
        case reopen(String)
    }
    public enum Effect: Sendable {
        case changed([Thread])
        case focusReply(String)
        case revealThread(String, smooth: Bool)
        case resolved(String)
        case announcement(String)
    }
    public private(set) var doc: [[Run]], threads: [Thread], me: String, reactions: [String]
    private(set) var controlled: Bool
    public private(set) var drafts: [String: String] = [:], composing = Set<String>()
    private(set) var hot: String?
    public private(set) var focused: Control?
    private(set) var lastTime = 0.0, visible = false, reducedMotion = false
    var metricRevision = 0, layoutRevision = 0
    private(set) var dataRevision = 0, referenceTime = 0.0
    var entries: [String: [MessageRecord]] = [:], cardAlpha: [String: UIFeedbackValue] = [:],
        hotMotion: [String: UIFeedbackValue] = [:], reactionAt: [Control: Double] = [:], nudgeAt: [String: Double] = [:]
    var prepared: Prepared?, preparedRevision = -1, measuredWidth = -1.0, measuredCoarse = false, metricsInvalid = true
    private var effects: [Effect] = []
    public init(
        doc: [[Run]], threads: [Thread]? = nil, defaultThreads: [Thread] = [], me: String,
        reactions: [String] = ["👍", "🎉", "👀"], referenceTime: Double = 0
    ) {
        self.doc = doc
        self.threads = threads ?? defaultThreads
        controlled = threads != nil
        self.me = me
        self.reactions = reactions
        self.referenceTime = referenceTime.isFinite ? referenceTime : 0
        for t in self.threads {
            entries[t.id] = t.messages.map { MessageRecord($0) }
            cardAlpha[t.id] = UIFeedbackValue(t.resolved ? 0.65 : 1)
        }
    }
    private func accepts(_ now: Double) -> Bool { now.isFinite && now >= lastTime }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public var isAnimating: Bool {
        visible
            && (cardAlpha.values.contains { $0.isAnimating } || hotMotion.values.contains { $0.isAnimating }
                || !reactionAt.isEmpty || !nudgeAt.isEmpty
                || entries.values.contains { $0.contains { $0.phase != .stable } }
                || (prepared?.messageY.values.contains { $0.isAnimating } ?? false))
    }
    public var nextDeadline: Double? {
        let deadlines =
            entries.values.flatMap { $0.compactMap { $0.phase == .stable ? nil : $0.began + $0.duration } }
            + reactionAt.values.map { $0 + 0.35 } + nudgeAt.values.map { $0 + 0.32 }
        return deadlines.filter { $0 > lastTime }.min()
    }
    public mutating func setReferenceTime(_ epochMilliseconds: Double) {
        guard epochMilliseconds.isFinite, epochMilliseconds != referenceTime else { return }
        referenceTime = epochMilliseconds
        metricsInvalid = true
    }
    public mutating func synchronizeDocument(_ doc: [[Run]]) {
        guard doc != self.doc else { return }
        self.doc = doc
        dataRevision += 1
        metricsInvalid = true
    }
    public mutating func synchronizeThreads(_ threads: [Thread], at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        acceptThreads(threads, at: now)
    }
    private mutating func acceptThreads(_ next: [Thread], at now: Double) {
        guard next != threads else { return }
        let ids = Set(next.map(\.id))
        for t in next {
            let mounted = entries[t.id] != nil
            let old = entries[t.id] ?? []
            let oldBy = Dictionary(old.map { ($0.message.id, $0) }, uniquingKeysWith: { first, _ in first })
            let newIDs = Set(t.messages.map(\.id))
            var rows = t.messages.map { message -> MessageRecord in
                if var existing = oldBy[message.id], existing.phase != .exit {
                    existing.message = message
                    return existing
                }
                return MessageRecord(
                    message, phase: visible && mounted ? .enter : .stable, began: now,
                    duration: reducedMotion ? 0.15 : 0.4)
            }
            if visible {
                for (i, prior) in old.enumerated() where !newIDs.contains(prior.message.id) {
                    var leaving = prior
                    if leaving.phase != .exit {
                        leaving.fromOpacity = leaving.opacity(at: now, reducedMotion: reducedMotion)
                        leaving.phase = .exit
                        leaving.began = now
                        leaving.duration = reducedMotion ? 0.1 : 0.15
                    }
                    rows.insert(leaving, at: min(i, rows.count))
                }
            }
            entries[t.id] = rows
            var alpha = cardAlpha[t.id] ?? UIFeedbackValue(t.resolved ? 0.65 : 1)
            alpha.retarget(
                t.resolved ? 0.65 : 1, at: now, duration: 0.2, curve: .easeOut, snap: !visible || reducedMotion)
            cardAlpha[t.id] = alpha
        }
        entries = entries.filter { ids.contains($0.key) }
        cardAlpha = cardAlpha.filter { ids.contains($0.key) }
        threads = next
        dataRevision += 1
        metricsInvalid = true
    }
    private mutating func propose(_ next: [Thread], at now: Double) {
        if !controlled { acceptThreads(next, at: now) }
        effects.append(.changed(next))
    }
    public mutating func updateDraft(_ text: String, thread: String, isComposing: Bool = false) {
        guard threads.contains(where: { $0.id == thread }) else { return }
        drafts[thread] = text
        if isComposing { composing.insert(thread) } else { composing.remove(thread) }
    }
    /// The same source trim governs the submit affordance and accepted replies.
    public func canReply(thread id: String) -> Bool {
        threads.contains { $0.id == id && !$0.resolved } && !composing.contains(id)
            && !Self.trimDraft(drafts[id] ?? "").isEmpty
    }
    private static let sourceWhitespace = CharacterSet(
        charactersIn:
            "\u{9}\u{A}\u{B}\u{C}\u{D}\u{20}\u{A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
    )
    private static func trimDraft(_ text: String) -> String { text.trimmingCharacters(in: sourceWhitespace) }
    @discardableResult public mutating func reply(
        thread id: String, id messageID: String, createdAt: Double, at now: Double
    ) -> Bool {
        guard accepts(now), createdAt.isFinite, let i = threads.firstIndex(where: { $0.id == id }), canReply(thread: id)
        else { return false }
        let text = Self.trimDraft(drafts[id] ?? "")
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        var next = threads
        next[i].messages.append(.init(id: messageID, author: me, text: text, createdAt: createdAt))
        propose(next, at: now)
        drafts[id] = ""
        return true
    }
    @discardableResult public mutating func react(thread id: String, emoji: String, at now: Double) -> Bool {
        guard accepts(now), reactions.contains(emoji), let i = threads.firstIndex(where: { $0.id == id }),
            !threads[i].resolved
        else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        var next = threads
        let on = !next[i].mine.contains(emoji)
        let count = (next[i].reactions[emoji] ?? 0) + (on ? 1 : -1)
        if count > 0 { next[i].reactions[emoji] = count } else { next[i].reactions.removeValue(forKey: emoji) }
        if on { next[i].mine.append(emoji) } else { next[i].mine.removeAll { $0 == emoji } }
        propose(next, at: now)
        if visible, !reducedMotion { reactionAt[.reaction(thread: id, emoji: emoji)] = now }
        return true
    }
    @discardableResult public mutating func resolve(thread id: String, resolved: Bool, at now: Double) -> Bool {
        guard accepts(now), let i = threads.firstIndex(where: { $0.id == id }) else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        var next = threads
        next[i].resolved = resolved
        propose(next, at: now)
        if resolved {
            effects.append(.resolved(id))
            effects.append(.announcement("Thread resolved"))
        }
        return true
    }
    @discardableResult public mutating func undoResolve(thread: String, at now: Double) -> Bool {
        resolve(thread: thread, resolved: false, at: now)
    }
    public mutating func hover(thread: String?, touch: Bool = false, at now: Double) {
        guard accepts(now), !touch else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        setHot(thread, at: now)
    }
    public mutating func focus(_ control: Control?, at now: Double) {
        guard accepts(now) else { return }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        let previous = focused
        focused = control
        switch control {
        case .anchor(let p, let r):
            if doc.indices.contains(p), doc[p].indices.contains(r) { setHot(doc[p][r].thread, at: now) }
        case .input(let id): setHot(id, at: now)
        default: if case .anchor? = previous { setHot(nil, at: now) }
        }
    }
    @discardableResult public mutating func focusAnchor(paragraph: Int, run: Int, at now: Double, coarse: Bool = false)
        -> Bool
    {
        guard accepts(now), doc.indices.contains(paragraph), doc[paragraph].indices.contains(run),
            let id = doc[paragraph][run].thread
        else { return false }
        advance(at: now, visible: visible, reducedMotion: reducedMotion)
        setHot(id, at: now)
        guard threads.contains(where: { $0.id == id }) else { return true }
        if visible, !reducedMotion { nudgeAt[id] = now }
        effects.append(.revealThread(id, smooth: !reducedMotion))
        if !coarse, threads.first(where: { $0.id == id })?.resolved == false { effects.append(.focusReply(id)) }
        return true
    }
    private mutating func setHot(_ next: String?, at now: Double) {
        guard hot != next else { return }
        let previous = hot
        hot = next
        for id in [previous, next].compactMap({ $0 }) {
            var v = hotMotion[id] ?? UIFeedbackValue(id == previous ? 1 : 0)
            v.retarget(id == next ? 1 : 0, at: now, duration: 0.2, curve: .ease, snap: !visible)
            hotMotion[id] = v
        }
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool) {
        guard accepts(now) else { return }
        let previousReduction = self.reducedMotion
        let changedReduction = reducedMotion != previousReduction
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        for id in cardAlpha.keys { cardAlpha[id]?.advance(at: now, snap: !visible || reducedMotion) }
        for id in hotMotion.keys { hotMotion[id]?.advance(at: now, snap: !visible) }
        if !visible || reducedMotion {
            reactionAt = [:]
            nudgeAt = [:]
        } else {
            reactionAt = reactionAt.filter { now - $0.value < 0.35 }
            nudgeAt = nudgeAt.filter { now - $0.value < 0.32 }
        }
        var removed = false
        for id in entries.keys {
            var rows = entries[id] ?? []
            for i in rows.indices where rows[i].phase != .stable {
                if !visible || now - rows[i].began >= rows[i].duration {
                    if rows[i].phase == .enter { rows[i].phase = .stable } else { removed = true }
                } else if changedReduction {
                    rows[i].fromOpacity = rows[i].opacity(at: now, reducedMotion: previousReduction)
                    rows[i].began = now
                    rows[i].duration =
                        reducedMotion ? (rows[i].phase == .enter ? 0.15 : 0.1) : (rows[i].phase == .enter ? 0.4 : 0.15)
                }
            }
            rows.removeAll { $0.phase == .exit && (!visible || now - $0.began >= $0.duration) }
            entries[id] = rows
        }
        if removed {
            metricsInvalid = true
            layoutRevision += 1
        }
        if var p = prepared {
            for key in p.messageY.keys { p.messageY[key]?.advance(at: now, snap: !visible || reducedMotion) }
            prepared = p
        }
    }
    public func nudge(thread: String) -> Double {
        guard let start = nudgeAt[thread] else { return 0 }
        let p = UIFeedbackCurve.easeOut.value((lastTime - start) / 0.32) * 2
        return p < 1 ? -4 * p : -4 * (2 - p)
    }
    public func reactionScale(thread: String, emoji: String) -> Double {
        guard let at = reactionAt[.reaction(thread: thread, emoji: emoji)] else { return 1 }
        return 0.8 + 0.2 * Self.reactionSpring.value((lastTime - at) / 0.35)
    }
    struct MessageRecord: Sendable {
        enum Phase: Sendable { case stable, enter, exit }
        var message: Message, phase: Phase, began, duration, fromOpacity: Double
        init(_ message: Message, phase: Phase = .stable, began: Double = 0, duration: Double = 0.4) {
            self.message = message
            self.phase = phase
            self.began = began
            self.duration = duration
            fromOpacity = phase == .enter ? 0 : 1
        }
        func opacity(at now: Double, reducedMotion: Bool) -> Double {
            guard phase != .stable else { return 1 }
            let p = min(1, max(0, (now - began) / duration))
            if reducedMotion { return phase == .enter ? fromOpacity + (1 - fromOpacity) * p : fromOpacity * (1 - p) }
            let q = phase == .enter ? UIFeedbackCurve.spring.value(p) : Self.exitProgress(p)
            return phase == .enter ? min(1, max(0, fromOpacity + (1 - fromOpacity) * q)) : fromOpacity * (1 - q)
        }
        static func exitProgress(_ p: Double) -> Double { UIFeedbackCurve.easeIn.value(p) }
    }
    private static let reactionSpring = UISpringCurve(0.6, rounded: false)
}

extension UIAnchoredComments {
    public func thread(for control: Control) -> String? {
        switch control {
        case .anchor(let p, let r):
            return doc.indices.contains(p) && doc[p].indices.contains(r) ? doc[p][r].thread : nil
        case .input(let id), .reply(let id), .resolve(let id), .reopen(let id), .reaction(let id, _): return id
        }
    }
    @discardableResult public mutating func activate(
        _ control: Control, at now: Double, coarse: Bool = false, replyID: String? = nil, createdAt: Double? = nil
    ) -> Bool {
        switch control {
        case .anchor(let p, let r): return focusAnchor(paragraph: p, run: r, at: now, coarse: coarse)
        case .reaction(let id, let emoji): return react(thread: id, emoji: emoji, at: now)
        case .resolve(let id):
            guard threads.first(where: { $0.id == id })?.resolved == false else { return false }
            return resolve(thread: id, resolved: true, at: now)
        case .reopen(let id):
            guard threads.first(where: { $0.id == id })?.resolved == true else { return false }
            return resolve(thread: id, resolved: false, at: now)
        case .reply(let thread):
            guard let replyID, let createdAt else { return false }
            return reply(thread: thread, id: replyID, createdAt: createdAt, at: now)
        case .input(let id):
            guard accepts(now), threads.first(where: { $0.id == id })?.resolved == false else { return false }
            focus(control, at: now)
            effects.append(.focusReply(id))
            return true
        }
    }
}
extension UIAnchoredComments.Message {
    /// ISO timestamps are parsed once at the data boundary, never while drawing.
    public init(id: String, author: String, text: String, time: String? = nil, createdAtISO: String) {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = formatter.date(from: createdAtISO)
        if date == nil {
            formatter.formatOptions = [.withInternetDateTime]
            date = formatter.date(from: createdAtISO)
        }
        if date == nil {
            formatter.formatOptions = [.withFullDate]
            date = formatter.date(from: createdAtISO)
        }
        self.init(
            id: id, author: author, text: text, time: time, createdAt: date.map { $0.timeIntervalSince1970 * 1000 })
    }
}
