/// Timestamp ring for the five-second presentation graph. Each bin keeps the
/// slowest observed interval, so a single missed refresh survives downsampling.
public struct FrameIntervalHistory: Sendable {
    public static let seconds = 5.0
    private static let capacity = 2048
    private var times: [Double] = []
    private var next = 0
    public init() {}

    public mutating func record(at time: Double) {
        guard time.isFinite, time > 0 else { return }
        if times.count < Self.capacity { times.append(time) } else { times[next] = time }
        next = (next + 1) % Self.capacity
    }

    public func peaks(at end: Double, bins: Int) -> [Double] {
        guard end.isFinite, bins > 0 else { return [] }
        let start = end - Self.seconds
        let ordered = times.filter { $0 > start - Self.seconds && $0 <= end }.sorted()
        var result = Array(repeating: 0.0, count: bins)
        for (previous, current) in zip(ordered, ordered.dropFirst()) where current > start {
            let interval = current - previous
            guard interval > 0, interval <= Self.seconds else { continue }
            let bin = min(bins - 1, Int((current - start) / Self.seconds * Double(bins)))
            result[bin] = max(result[bin], interval * 1000)
        }
        return result
    }
}
