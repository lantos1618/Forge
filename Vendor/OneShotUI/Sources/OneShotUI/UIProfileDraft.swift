import Foundation

/// The authored FormsSection ProfileForm. Its default save is explicitly local;
/// callers can instead acknowledge typed requests after their own persistence.
public struct UIProfileDraft: Sendable {
    public struct Values: Sendable, Equatable, Codable {
        public var name = "Alex Lee", email = "alex@northwind.io", role = "Admin", tz = "Europe/Zurich",
            bio = "Design engineer. Calm interfaces, fast feedback.", notify = true
        public init() {}
        /// JavaScript compares strings by UTF16 code units, not normalization.
        public static func == (a: Self, b: Self) -> Bool {
            a.notify == b.notify
                && [a.name, a.email, a.role, a.tz, a.bio].map { Array($0.utf16) }
                    == [b.name, b.email, b.role, b.tz, b.bio].map { Array($0.utf16) }
        }
        public subscript(_ field: Field) -> String {
            get {
                switch field {
                case .name: name
                case .email: email
                case .role: role
                case .tz: tz
                case .bio: bio
                }
            }
            set {
                switch field {
                case .name: name = newValue
                case .email: email = newValue
                case .role: role = newValue
                case .tz: tz = newValue
                case .bio: bio = newValue
                }
            }
        }
    }
    public enum Field: String, Sendable, Hashable, CaseIterable { case name, email, role, tz, bio }
    public enum Effect: Sendable, Equatable {
        case focus(Field)
        case announce(String)
        case toast(title: String, description: String)
    }
    public static let roles = ["Admin", "Editor", "Viewer"],
        timeZones = ["Europe/Zurich", "Europe/London", "America/New_York"]
    public let id: String
    public private(set) var draft: UIFormDraft<Values>, bar = UIUnsavedChangesBar(), bad = false
    private(set) var shake: UInt64 = 0
    public private(set) var focused: Field?, pendingFocus: Field?
    public private(set) var generation: UInt64 = 1
    private(set) var disposed = false, available = true, visible = false, reducedMotion = false, lastTime = 0.0
    public private(set) var nextDeadline: Double?
    private(set) var notifyPosition = 1.0, notifyScale = 1.0
    private var localGeneration: UInt64?, mailShakeAt: Double?, effects: [Effect] = [], toggle = UIFeedbackValue(1),
        toggleAt: Double?
    public init(values: Values = .init(), id: String = "forms.profile") {
        draft = .init(values)
        self.id = id
        notifyPosition = values.notify ? 1 : 0
        toggle = UIFeedbackValue(notifyPosition)
    }
    public var values: Values { draft.values }
    public var dirty: Bool { draft.dirty }
    public var saving: Bool { draft.saving }
    public var saveRequest: UIFormDraft<Values>.SaveRequest? { draft.pending }
    public var isAnimating: Bool {
        !disposed && visible && (bar.isAnimating || mailShakeAt != nil || toggle.isAnimating || toggleAt != nil)
    }
    public var mailShakeX: Double {
        guard let mailShakeAt, visible, !reducedMotion else { return 0 }
        return UIUnsavedChangesBar.keyframes([0, -6, 6, -3, 3, 0], progress: (lastTime - mailShakeAt) / 0.35)
    }
    private func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    public static func validEmail(_ text: String) -> Bool {
        // ECMAScript \S excludes Unicode whitespace, BOM and line terminators.
        let white = CharacterSet(
            charactersIn:
                "\u{0009}\u{000A}\u{000B}\u{000C}\u{000D}\u{0020}\u{00A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
        )
        guard !text.unicodeScalars.contains(where: { white.contains($0) }) else { return false }
        let s = Array(text.utf16)
        return s.indices.contains { at in
            s[at] == 64 && at > 0 && at + 1 < s.count
                && ((at + 2)..<s.count).contains { dot in s[dot] == 46 && dot + 1 < s.count }
        }
    }
    private mutating func refresh() {
        bar.prepare(
            open: dirty || saving, saving: saving, message: bad ? "Check the email address" : "Unsaved changes",
            shake: shake, at: lastTime, visible: visible, reducedMotion: reducedMotion)
    }
    public mutating func advance(at now: Double, visible: Bool, reducedMotion: Bool, available: Bool = true) {
        guard accepts(now) else { return }
        lastTime = now
        self.visible = visible
        self.reducedMotion = reducedMotion
        self.available = available
        if let deadline = nextDeadline, now >= deadline, let localGeneration {
            _ = acknowledgeSave(generation: localGeneration, result: .saved, at: now)
        }
        let snap = !visible || reducedMotion
        toggle.advance(at: now, snap: snap)
        notifyPosition = toggle.value
        if let toggleAt {
            let p = (now - toggleAt) / 0.4
            if snap || p >= 1 {
                self.toggleAt = nil
                notifyScale = 1
            } else {
                notifyScale = 1.3 - 0.3 * UIFeedbackCurve.spring.value(p)
            }
        }
        if snap || mailShakeAt.map({ now - $0 >= 0.35 }) == true { mailShakeAt = nil }
        if !available || !visible {
            focused = nil
            pendingFocus = nil
            effects.removeAll {
                if case .focus = $0 { return true }
                return false
            }
        }
        refresh()
    }
    public mutating func input(_ text: String, field: Field, isComposing: Bool = false, at now: Double) {
        guard accepts(now), available else { return }
        lastTime = now
        var v = values
        v[field] = text
        draft.set(v)
        if field == .email, bad, Self.validEmail(text) { bad = false }
        refresh()
    }
    /// A matching mounted native responder may deliver its final IME buffer
    /// after scrolling/disabling. Only reset and permanent disposal revoke it.
    @discardableResult public mutating func commitNativeText(
        _ text: String, field: Field, generation: UInt64, isComposing: Bool = false, at now: Double
    ) -> Bool {
        guard accepts(now), generation == self.generation else { return false }
        lastTime = now
        var v = values
        v[field] = text
        draft.set(v)
        if field == .email, bad, Self.validEmail(text) { bad = false }
        refresh()
        return true
    }
    public mutating func setNotify(_ on: Bool, at now: Double) {
        guard accepts(now), available else { return }
        lastTime = now
        draft.set(\.notify, on)
        toggle.retarget(on ? 1 : 0, at: now, duration: 0.4, curve: .spring, snap: !visible || reducedMotion)
        toggleAt = visible && !reducedMotion ? now : nil
        notifyPosition = toggle.value
        notifyScale = toggleAt == nil ? 1 : 1.3
        refresh()
    }
    public mutating func reset(at now: Double) {
        guard accepts(now), available, !saving else { return }
        lastTime = now
        generation &+= 1
        draft.reset()
        bad = false
        toggle.retarget(values.notify ? 1 : 0, at: now, duration: 0.4, curve: .spring, snap: !visible || reducedMotion)
        notifyPosition = toggle.value
        toggleAt = nil
        notifyScale = 1
        refresh()
    }
    /// No focus jump is invented: the source shakes the invalid email and bar.
    @discardableResult public mutating func save(at now: Double, local: Bool = true) -> UIFormDraft<Values>.SaveRequest?
    {
        guard accepts(now), available, !saving else { return nil }
        lastTime = now
        guard Self.validEmail(values.email) else {
            bad = true
            shake &+= 1
            mailShakeAt = visible && !reducedMotion ? now : nil
            effects.append(.announce("Check the email address"))
            refresh()
            return nil
        }
        bad = false
        let request = draft.requestSave()
        if local, let request {
            nextDeadline = now + 0.8
            localGeneration = request.generation
        }
        refresh()
        return request
    }
    @discardableResult public mutating func acknowledgeSave(
        generation: UInt64, result: UIFormDraft<Values>.SaveResult, at now: Double
    ) -> Bool {
        guard accepts(now), draft.acknowledgeSave(generation: generation, result: result) else { return false }
        lastTime = now
        nextDeadline = nil
        localGeneration = nil
        switch result {
        case .saved: effects.append(.toast(title: "Profile saved", description: "Changes are live"))
        case .failed(let message): effects.append(.announce(message))
        }
        refresh()
        return true
    }
    public mutating func requestFocus(_ field: Field, at now: Double) {
        guard accepts(now), available, visible else { return }
        lastTime = now
        pendingFocus = field
        effects.append(.focus(field))
    }
    @discardableResult public mutating func acknowledgeFocus(_ field: Field, generation: UInt64, at now: Double) -> Bool
    {
        guard accepts(now), available, visible, generation == self.generation else { return false }
        lastTime = now
        focused = field
        pendingFocus = nil
        return true
    }
    public mutating func blur(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        focused = nil
        pendingFocus = nil
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public mutating func unmount(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        disposed = true
        available = false
        visible = false
        generation &+= 1
        draft.dispose()
        bar.dispose()
        nextDeadline = nil
        localGeneration = nil
        focused = nil
        pendingFocus = nil
        mailShakeAt = nil
        toggleAt = nil
        effects = []
    }
}
