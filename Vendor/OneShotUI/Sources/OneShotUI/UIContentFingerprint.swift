import Foundation

/// Stable content identity for retained drawing snapshots. Unlike Hasher this
/// is deterministic across model instances/processes. Callers hash payloads only
/// when replacing content, then mix small presentation-style revisions as needed.
struct UIContentFingerprint {
    private(set) var value: UInt64 = 14_695_981_039_346_656_037
    init(_ domain: String) { append(domain) }
    private init(seed: UInt64) { value = seed }
    private mutating func byte(_ byte: UInt8) { value = (value ^ UInt64(byte)) &* 1_099_511_628_211 }
    mutating func append(_ number: UInt64) {
        for shift in stride(from: 0, to: 64, by: 8) { byte(UInt8(truncatingIfNeeded: number >> shift)) }
    }
    mutating func append(_ text: String) {
        append(UInt64(text.utf8.count))
        for item in text.utf8 { byte(item) }
    }
    mutating func append(_ data: Data) {
        append(UInt64(data.count))
        for item in data { byte(item) }
    }
    static func mixed(_ seed: UInt64, _ revision: UInt64) -> UInt64 {
        var fingerprint = Self(seed: seed)
        fingerprint.append(revision)
        return fingerprint.value
    }
}
