import Foundation

/// A saved snapshot and independently editable values, matching useFormDraft.
/// Supply a comparator when the application's value semantics differ from ==.
public struct UIFormDraft<Value: Sendable>: Sendable {
    public struct SaveRequest: Sendable {
        public let generation: UInt64
        public let values: Value
    }
    public enum SaveResult: Sendable, Equatable {
        case saved
        case failed(String)
    }
    public private(set) var saved: Value, values: Value
    public private(set) var pending: SaveRequest?
    private(set) var generation: UInt64 = 0, disposed = false
    private let equals: @Sendable (Value, Value) -> Bool
    public init(_ initial: Value, equals: @escaping @Sendable (Value, Value) -> Bool) {
        saved = initial
        values = initial
        self.equals = equals
    }
    public init(_ initial: Value) where Value: Equatable { self.init(initial, equals: { $0 == $1 }) }
    public var dirty: Bool { !equals(values, saved) }
    public var saving: Bool { pending != nil }
    public mutating func set(_ value: Value) {
        guard !disposed else { return }
        values = value
    }
    public mutating func set<Member>(_ key: WritableKeyPath<Value, Member>, _ value: Member) {
        guard !disposed else { return }
        values[keyPath: key] = value
    }
    public mutating func reset() {
        guard !disposed else { return }
        values = saved
    }
    public mutating func commit() {
        guard !disposed else { return }
        saved = values
    }
    /// Captures the click-time snapshot. Editing remains possible during save.
    public mutating func requestSave() -> SaveRequest? {
        guard !disposed, !saving else { return nil }
        generation &+= 1
        let request = SaveRequest(generation: generation, values: values)
        pending = request
        return request
    }
    /// Only the matching acknowledgement can commit. Later edits stay dirty.
    @discardableResult public mutating func acknowledgeSave(generation: UInt64, result: SaveResult) -> Bool {
        guard !disposed, let request = pending, request.generation == generation else { return false }
        pending = nil
        if result == .saved { saved = request.values }
        return true
    }
    public mutating func dispose() {
        guard !disposed else { return }
        disposed = true
        pending = nil
        generation &+= 1
    }
}
