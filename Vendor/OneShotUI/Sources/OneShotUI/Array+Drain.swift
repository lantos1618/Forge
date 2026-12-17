extension Array {
    mutating func drain(keepingCapacity: Bool = true) -> Self {
        defer { removeAll(keepingCapacity: keepingCapacity) }
        return self
    }
}
