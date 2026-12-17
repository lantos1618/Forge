import Foundation

/// SettingsPage, OneShot UI v0.13 settings-page.tsx. Saves are host effects:
/// each request captures its prop base and carries a per-row sequence number.
public struct UISettingsPage: Sendable {
    public enum Value: Sendable, Equatable {
        case bool(Bool)
        case string(String)
        public var string: String {
            if case .string(let v) = self { return v }
            return ""
        }
        public var bool: Bool {
            if case .bool(let v) = self { return v }
            return false
        }
    }
    public struct Option: Sendable, Equatable {
        public var value, label: String
        public init(_ value: String, _ label: String) {
            self.value = value
            self.label = label
        }
    }
    public enum Kind: Sendable, Equatable {
        case toggle
        case text(placeholder: String)
        case select([Option])
        case action(String)
    }
    public struct Row: Sendable, Equatable {
        public var id, label, description: String, kind: Kind, value: Value?
        public init(_ id: String, _ label: String, description: String = "", kind: Kind, value: Value? = nil) {
            self.id = id
            self.label = label
            self.description = description
            self.kind = kind
            self.value = value
        }
    }
    public struct Section: Sendable, Equatable {
        public var id, label, description: String, icon: IconName, rows: [Row]
        public init(_ id: String, _ label: String, icon: IconName, description: String = "", rows: [Row]) {
            self.id = id
            self.label = label
            self.icon = icon
            self.description = description
            self.rows = rows
        }
    }
    public struct Save: Sendable, Equatable { public let rowID: String, value: Value, sequence: UInt64, base: Value? }
    public struct Failure: Sendable, Equatable { public let rowID, text: String }
    public enum Effect: Sendable, Equatable {
        case save(Save)
        case section(String)
        case action(String)
    }
    private struct Kept: Sendable { let value, base: Value }
    private struct Pending: Sendable { let value: Value, deadline: Double }
    public private(set) var sections: [Section], sectionID: String?, direction = 0
    private(set) var lastTime = 0.0, flashAt: Double?
    public private(set) var failure: Failure?
    public private(set) var draft: [String: Value] = [:]
    private var kept: [String: Kept] = [:], pending: [String: Pending] = [:], sequences: [String: UInt64] = [:],
        effects: [Effect] = []
    private var mounted = true
    public init(sections: [Section], section: String? = nil, defaultSection: String? = nil) {
        self.sections = sections
        sectionID = section ?? defaultSection ?? sections.first?.id
    }
    public var activeIndex: Int { max(0, sections.firstIndex { $0.id == sectionID } ?? 0) }
    public var activeSection: Section? { sections.indices.contains(activeIndex) ? sections[activeIndex] : nil }
    public var nextDeadline: Double? { pending.values.map(\.deadline).min() }
    public var pendingRowIDs: Set<String> { Set(pending.keys) }
    public func row(_ id: String) -> Row? { sections.lazy.flatMap(\.rows).first { $0.id == id } }
    public func value(_ id: String) -> Value? {
        if let value = draft[id] { return value }
        let prop = row(id)?.value
        if let k = kept[id], k.base == prop { return k.value }
        return prop
    }
    public mutating func synchronize(sections: [Section], section: String? = nil) {
        self.sections = sections
        if let section { sectionID = section }
    }
    @discardableResult public mutating func select(_ index: Int) -> Bool {
        guard mounted, sections.indices.contains(index), index != activeIndex else { return false }
        direction = index > activeIndex ? 1 : -1
        sectionID = sections[index].id
        effects.append(.section(sections[index].id))
        return true
    }
    @discardableResult public mutating func navigate(_ key: String, horizontal: Bool) -> Bool {
        guard mounted, !sections.isEmpty else { return false }
        let target: Int
        switch key {
        case .arrowDown: target = (activeIndex + 1) % sections.count
        case .arrowUp: target = (activeIndex + sections.count - 1) % sections.count
        case .arrowRight where horizontal: target = (activeIndex + 1) % sections.count
        case .arrowLeft where horizontal: target = (activeIndex + sections.count - 1) % sections.count
        case .home: target = 0
        case .end: target = sections.count - 1
        case .enter: return true
        default: return false
        }
        _ = select(target)
        return true
    }
    @discardableResult public mutating func change(_ id: String, value: Value, at time: Double) -> Bool {
        guard mounted, time.isFinite, time >= lastTime, let row = row(id) else { return false }
        switch (row.kind, value) {
        case (.toggle, .bool), (.text, .string): break
        case (.select(let options), .string(let v)):
            guard options.contains(where: { $0.value == v }) else { return false }
        default: return false
        }
        lastTime = time
        draft[id] = value
        if failure?.rowID == id { failure = nil }
        pending[id] = nil
        if case .text = row.kind {
            pending[id] = Pending(value: value, deadline: time + 0.7)
        } else {
            save(id, value: value)
        }
        return true
    }
    private mutating func save(_ id: String, value: Value) {
        let n = (sequences[id] ?? 0) &+ 1
        sequences[id] = n
        effects.append(.save(.init(rowID: id, value: value, sequence: n, base: row(id)?.value)))
    }
    public mutating func flush(_ id: String) { if let p = pending.removeValue(forKey: id) { save(id, value: p.value) } }
    public mutating func advance(at time: Double) {
        guard mounted, time.isFinite, time >= lastTime else { return }
        lastTime = time
        for id in pending.keys.sorted() where pending[id]!.deadline <= time { flush(id) }
    }
    /// Only the newest started save may settle. A newer debounced edit stays
    /// visible even when an earlier request finishes while its pause is pending.
    @discardableResult public mutating func complete(
        _ request: Save, error: String? = nil, at time: Double, showSaved: Bool = true
    ) -> Bool {
        guard mounted, time.isFinite, time >= lastTime, sequences[request.rowID] == request.sequence else {
            return false
        }
        lastTime = time
        if draft[request.rowID] == request.value { draft[request.rowID] = nil }
        if let error {
            let label = row(request.rowID)?.label ?? request.rowID
            failure = Failure(
                rowID: request.rowID, text: "Couldn’t save \(label)" + (error.isEmpty ? "." : ": \(error)"))
            return true
        }
        if let base = request.base { kept[request.rowID] = Kept(value: request.value, base: base) }
        if failure?.rowID == request.rowID { failure = nil }
        if showSaved { flashAt = time }
        return true
    }
    @discardableResult public mutating func performAction(_ id: String) -> Bool {
        guard mounted, let row = row(id), case .action = row.kind else { return false }
        effects.append(.action(id))
        return true
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain(keepingCapacity: false)
    }
    public mutating func unmount() {
        guard mounted else { return }
        for id in pending.keys.sorted() { flush(id) }
        mounted = false
    }
}
