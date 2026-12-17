import Foundation

/// Native ownership for Tabs.Content. Identity is the caller's tab value; no
/// second UITab model, hidden drawing, eager service calls or timers are needed.
public struct UITabPanels<Value: Sendable>: Sendable {
    public enum Policy: Sendable { case activeOnly, lazy, keepMounted }
    public private(set) var policy: Policy
    public private(set) var mountedIDs: [String] = []
    public private(set) var visibleID: String?
    public private(set) var visitedIDs = Set<String>()
    private(set) var creationCount = 0, revision = 0
    private var values: [String: Value] = [:], generations: [String: Int] = [:]
    public init(policy: Policy = .activeOnly) { self.policy = policy }
    public func value(for id: String) -> Value? { values[id] }
    public func generation(for id: String) -> Int? { generations[id] }
    public func contains(_ id: String) -> Bool { values.index(forKey: id) != nil }
    /// `factory` is evaluated only for a newly mounted native panel. Lazy panels
    /// retain their actual mutable values until removed from the supplied IDs.
    public mutating func synchronize(
        ids: [String], selectedID: String?, policy: Policy? = nil, forceMounted: Set<String> = [],
        factory: (String) -> Value
    ) {
        if let policy { self.policy = policy }
        var seen = Set<String>()
        let ids = ids.filter { seen.insert($0).inserted }
        let active = selectedID.flatMap { ids.contains($0) ? $0 : nil }
        if let selectedID { visitedIDs.insert(selectedID) }
        let desired = ids.filter { id in
            id == active || forceMounted.contains(id) || self.policy == .keepMounted
                || (self.policy == .lazy && visitedIDs.contains(id))
        }
        let keep = Set(desired)
        for id in Array(values.keys) where !keep.contains(id) {
            values.removeValue(forKey: id)
            generations.removeValue(forKey: id)
        }
        for id in desired where !contains(id) {
            values[id] = factory(id)
            creationCount += 1
            generations[id] = creationCount
        }
        if mountedIDs != desired || visibleID != active { revision += 1 }
        mountedIDs = desired
        visibleID = active
    }
    @discardableResult public mutating func update(_ id: String, _ body: (inout Value) -> Void) -> Bool {
        guard var value = values[id] else { return false }
        body(&value)
        values[id] = value
        return true
    }
}
