import Foundation

public struct UIByteRange: Codable, Sendable, Equatable, Hashable {
    public let start, end: Int
    public init(_ start: Int, _ end: Int) {
        self.start = start
        self.end = end
    }
    public var count: Int {
        guard end >= start else { return 0 }
        let result = end.subtractingReportingOverflow(start)
        return result.overflow ? Int.max : result.partialValue
    }
    public func contains(_ offset: Int) -> Bool { offset >= start && offset < end }
    public func clipped(to count: Int) -> Self {
        let a = min(max(0, start), max(0, count))
        return .init(a, max(a, min(end, max(0, count))))
    }
}
public struct UIBinarySection: Codable, Sendable, Equatable {
    public let name: String, offset, size: Int, color: Ink?, virtualAddress: UInt64?
    public init(_ name: String, offset: Int, size: Int, color: Ink? = nil, virtualAddress: UInt64? = nil) {
        self.name = String(name.prefix(4096))
        self.offset = offset
        self.size = size
        self.color = color
        self.virtualAddress = virtualAddress
    }
    public var range: UIByteRange {
        .init(offset, offset.addingReportingOverflow(size).overflow ? Int.max : offset + size)
    }
}
public struct UIBinaryHighlight: Sendable, Equatable {
    public let range: UIByteRange, color: Ink, label: String?
    public init(_ range: UIByteRange, color: Ink = .danger, label: String? = nil) {
        self.range = range
        self.color = color
        self.label = label
    }
}

/// Immutable source bytes. Data retains COW backing; ordinary model copies never
/// copy a100MiB payload. Each immutable storage has a unique cache identity,
/// independent of resettable model revision counters. No file/provider I/O.
public struct UIBinaryBuffer: Sendable {
    private final class Storage: Sendable {
        let data: Data, identity: String
        init(_ data: Data) {
            self.data = data
            identity = UUID().uuidString
        }
    }
    private let storage: Storage
    public init(_ bytes: Data) { storage = Storage(bytes) }
    public init(_ bytes: [UInt8]) { self.init(Data(bytes)) }
    public var count: Int { storage.data.count }
    public var identity: String { storage.identity }
    public func withBytes<T>(_ body: (UnsafeBufferPointer<UInt8>) -> T) -> T {
        storage.data.withUnsafeBytes { body($0.bindMemory(to: UInt8.self)) }
    }
    public func byte(at offset: Int) -> UInt8? {
        guard offset >= 0, offset < count else { return nil }
        return withBytes { $0[offset] }
    }
    public func bytes(in range: UIByteRange) -> Data {
        let range = range.clipped(to: count)
        return withBytes { Data($0[range.start..<range.end]) }
    }
    public var data: Data { storage.data }
}

/// Source LEB128 permits70bits (ten groups), so UInt64 alone is insufficient.
public struct UIBinaryUnsigned: Sendable, Equatable {
    public let high, low: UInt64
    public init(high: UInt64 = 0, low: UInt64) {
        self.high = high
        self.low = low
    }
    public var decimal: String {
        if high == 0 { return String(low) }
        var hi = high
        var lo = low
        var out = ""
        while hi != 0 || lo != 0 {
            let qh = hi / 10
            let rh = hi % 10
            let result = UInt64(10).dividingFullWidth((high: rh, low: lo))
            out.append(String(result.remainder))
            hi = qh
            lo = result.quotient
        }
        return String(out.reversed())
    }
    public var zigzag: String {
        let half = UIBinaryUnsigned(high: high >> 1, low: (low >> 1) | (high << 63))
        if low & 1 == 0 { return half.decimal }
        let sum = half.low.addingReportingOverflow(1)
        return "-" + UIBinaryUnsigned(high: half.high + (sum.overflow ? 1 : 0), low: sum.partialValue).decimal
    }
}
