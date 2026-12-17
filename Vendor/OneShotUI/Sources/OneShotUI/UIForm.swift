import Foundation

/// Ordered native form ownership. Controls supply their serialized entries and
/// validity after committing an edit; rendering and actual host focus are separate.
public struct UIForm: Sendable {
    public enum ValidationBehavior: Sendable, Equatable { case aria, native }
    public enum Kind: Sendable, Equatable { case text, checkbox }
    public struct Entry: Sendable, Equatable, Codable {
        public let name, value: String
        public init(_ name: String, _ value: String) {
            self.name = name
            self.value = value
        }
    }
    public struct Field: Sendable, Equatable {
        public let id: String
        public var name: String?, entries: [Entry], defaultEntries: [Entry]
        public var required, disabled, readOnly, controlled: Bool
        public var kind: Kind
        public var filled: Bool?, validityMessage: String?, error: String?
        public init(
            id: String, name: String? = nil, values: [String] = [], required: Bool = false, disabled: Bool = false,
            readOnly: Bool = false, controlled: Bool = false, kind: Kind = .text, filled: Bool? = nil,
            validityMessage: String? = nil, error: String? = nil
        ) {
            self.id = id
            self.name = name
            entries = name.map { name in values.map { Entry(name, $0) } } ?? []
            defaultEntries = entries
            self.required = required
            self.disabled = disabled
            self.readOnly = readOnly
            self.controlled = controlled
            self.kind = kind
            self.filled = filled
            self.validityMessage = validityMessage
            self.error = error
        }
        public var willValidate: Bool { !disabled && !readOnly }
        public var validationMessage: String? {
            guard willValidate else { return nil }
            if let validityMessage, !validityMessage.isEmpty { return validityMessage }
            guard required && !(filled ?? entries.contains { !$0.value.isEmpty }) else { return nil }
            return kind == .checkbox
                ? "Please check this box if you want to proceed." : UIStrings.Validation.fillOutField
        }
    }
    public enum Effect: Sendable, Equatable {
        case focus(String)
        /// Native validation is a host intent, never a claim a bubble was shown.
        case nativeValidation(fieldID: String, message: String)
        case values([Entry])
        case reset([String])
    }
    public enum Submission: Sendable, Equatable {
        case invalid(String)
        case values([Entry])
    }
    public var validationBehavior: ValidationBehavior
    public var externalErrors: [String: String] = [:]
    public private(set) var fields: [Field] = [], nativeErrors: [String: String] = [:]
    public private(set) var failedOnce = false, recheckQueued = false
    private(set) var disposed = false
    public private(set) var pendingFocusID: String?, focusedID: String?
    private(set) var lastTime = 0.0
    private var effects: [Effect] = []
    public init(validationBehavior: ValidationBehavior = .aria) { self.validationBehavior = validationBehavior }
    private func accepts(_ now: Double) -> Bool { !disposed && now.isFinite && now >= lastTime }
    /// Replacing a mounted registration preserves order and uses the latest
    /// supplied defaults, like the source controllable hook's reset closure.
    public mutating func register(_ field: Field) {
        guard !disposed else { return }
        if let i = fields.firstIndex(where: { $0.id == field.id }) { fields[i] = field } else { fields.append(field) }
    }
    public mutating func unregister(_ id: String) {
        fields.removeAll { $0.id == id }
        if pendingFocusID == id { pendingFocusID = nil }
        if focusedID == id { focusedID = nil }
    }
    public func field(_ id: String) -> Field? { fields.first { $0.id == id } }
    public var entries: [Entry] { fields.filter { !$0.disabled }.flatMap(\.entries) }
    public var nextDeadline: Double? { recheckQueued && !disposed ? lastTime : nil }
    public func message(for id: String) -> String? {
        guard let f = field(id) else { return nil }
        return f.error ?? f.name.flatMap { externalErrors[$0] ?? nativeErrors[$0] }
    }
    /// Mutations happen before the deferred aggregate validation, matching the
    /// source listener's next-task recheck after React's own change handler.
    public mutating func update(
        _ id: String, entries: [Entry], filled: Bool? = nil, validityMessage: String? = nil, userEdited: Bool = true,
        at now: Double
    ) {
        guard accepts(now), let i = fields.firstIndex(where: { $0.id == id }) else { return }
        guard !userEdited || (!fields[i].disabled && !fields[i].readOnly) else { return }
        lastTime = now
        fields[i].entries = entries
        fields[i].filled = filled
        fields[i].validityMessage = validityMessage
        if userEdited && failedOnce { recheckQueued = true }
    }
    private func collect() -> [String: String] {
        var out: [String: String] = [:]
        for f in fields {
            guard let name = f.name, !name.isEmpty, out[name] == nil, let message = f.validationMessage else {
                continue
            }
            out[name] = message
        }
        return out
    }
    public mutating func advance(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        if recheckQueued {
            recheckQueued = false
            if failedOnce { nativeErrors = collect() }
        }
    }
    @discardableResult public mutating func submit(at now: Double, submitter: Entry? = nil) -> Submission? {
        guard accepts(now) else { return nil }
        lastTime = now
        recheckQueued = false
        if let first = fields.first(where: { $0.validationMessage != nil }) {
            nativeErrors = collect()
            if validationBehavior == .aria {
                failedOnce = true
                pendingFocusID = first.id
                effects.append(.focus(first.id))
            } else {
                effects.append(.nativeValidation(fieldID: first.id, message: first.validationMessage!))
            }
            return .invalid(first.id)
        }
        failedOnce = false
        nativeErrors.removeAll()
        pendingFocusID = nil
        var data = entries
        if let submitter { data.append(submitter) }
        effects.append(.values(data))
        return .values(data)
    }
    /// Called only after the real host attempts focus. Failed focus stays an
    /// outstanding intent; it never changes focusedID to report fake success.
    public mutating func acknowledgeFocus(_ id: String, succeeded: Bool) {
        guard !disposed, succeeded, fields.contains(where: { $0.id == id && !$0.disabled }) else { return }
        focusedID = id
        if pendingFocusID == id { pendingFocusID = nil }
    }
    public mutating func reset(at now: Double) {
        guard accepts(now) else { return }
        lastTime = now
        failedOnce = false
        recheckQueued = false
        nativeErrors.removeAll()
        pendingFocusID = nil
        var resetIDs: [String] = []
        for i in fields.indices {
            resetIDs.append(fields[i].id)
            if !fields[i].controlled {
                fields[i].entries = fields[i].defaultEntries
                fields[i].filled = nil
                fields[i].validityMessage = nil
            }
        }
        effects.append(.reset(resetIDs))
    }
    public mutating func dispose() {
        disposed = true
        recheckQueued = false
        pendingFocusID = nil
        focusedID = nil
        effects.removeAll()
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
}
