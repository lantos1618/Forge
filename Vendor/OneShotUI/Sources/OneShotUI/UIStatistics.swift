import Foundation

/// One finite observation group shared by the statistical chart specimens.
public struct UIStatisticalGroup: Sendable {
    public let label: String, values: [Double], color: Ink
    public init(_ label: String, values: [Double], color: Ink = .accent) {
        self.label = label
        self.values = values.filter(\.isFinite)
        self.color = color
    }
    public init(label: String, values: [Double], color: Ink = .accent) {
        self.init(label, values: values, color: color)
    }
}

/// Native statistical helpers corresponding to statMean/statSd/statQuantile/
/// statBandwidth/statKde in oneshot-ui's src/lib/charts.tsx, v0.9.0,
/// e264afeccfda37d0f828feabb68f981a0dc3839d. Inputs are finite-filtered.
/// Missing or unrepresentable scalar estimates return nil; no work is scheduled.
public enum UIStatistics {
    private static func sum(_ values: [Double]) -> Double {
        var total = 0.0
        var correction = 0.0
        for value in values {
            let next = total + value
            correction += abs(total) >= abs(value) ? (total - next) + value : (value - next) + total
            total = next
        }
        return total + correction
    }
    public static func mean(_ values: [Double]) -> Double? {
        let a = values.filter(\.isFinite)
        guard !a.isEmpty else { return nil }
        let scale = a.map { abs($0) }.max() ?? 0
        guard scale > 0 else { return 0 }
        let normalized = min(1, max(-1, sum(a.map { $0 / scale }) / Double(a.count)))
        let result = normalized * scale
        return result.isFinite ? result : nil
    }
    /// Sample standard deviation, with n−1 degrees of freedom. Fewer than two
    /// finite observations do not define a sample standard deviation.
    public static func standardDeviation(_ values: [Double]) -> Double? {
        let a = values.filter(\.isFinite)
        guard a.count > 1, let average = mean(a) else { return nil }
        let differences = a.map { $0 - average }
        let direct = differences.allSatisfy(\.isFinite)
        let scale = (direct ? differences : a).map { abs($0) }.max() ?? 0
        guard scale > 0 else { return 0 }
        let deviations = direct ? differences.map { $0 / scale } : a.map { $0 / scale - average / scale }
        let variance = max(0, sum(deviations.map { $0 * $0 }) / Double(a.count - 1))
        let result = sqrt(variance) * scale
        return result.isFinite ? result : nil
    }
    /// Linearly interpolated order statistic at (n−1)*p, matching the source.
    public static func quantile(_ values: [Double], probability: Double) -> Double? {
        guard probability.isFinite, (0...1).contains(probability) else { return nil }
        let a = values.filter(\.isFinite).sorted()
        guard !a.isEmpty else { return nil }
        let position = Double(a.count - 1) * probability
        let lo = Int(floor(position))
        let hi = Int(ceil(position))
        let fraction = position - Double(lo)
        let left = a[lo]
        let right = a[hi]
        if left == right || fraction == 0 { return left }
        let result =
            (left >= 0 && right >= 0 || left <= 0 && right <= 0)
            ? left + (right - left) * fraction : left * (1 - fraction) + right * fraction
        return result.isFinite ? result : nil
    }
    /// Silverman's 1.06*sampleSD*n^(−0.2), with the source's fallback of 1
    /// for empty, singleton, constant or otherwise unrepresentable estimates.
    public static func bandwidth(_ values: [Double]) -> Double {
        let a = values.filter(\.isFinite)
        guard let sd = standardDeviation(a), sd > 0 else { return 1 }
        let result = sd * (1.06 * pow(Double(a.count), -0.2))
        return result.isFinite && result > 0 ? result : 1
    }
    /// Gaussian KDE using the source's 2.5066 normalizer. Empty observations,
    /// nonfinite evaluation points or an invalid explicit bandwidth yield zero.
    /// Unrepresentably tall finite-sample peaks saturate at the largest Double.
    public static func density(_ values: [Double], at points: [Double], bandwidth supplied: Double? = nil) -> [Double] {
        let a = values.filter(\.isFinite)
        let bw = supplied ?? bandwidth(a)
        guard !a.isEmpty, bw.isFinite, bw > 0 else { return Array(repeating: 0, count: points.count) }
        return points.map { x in
            guard x.isFinite else { return 0 }
            let kernels = a.map { value -> Double in
                let difference = x - value
                let z = difference.isFinite ? difference / bw : x / bw - value / bw
                return exp(-0.5 * z * z)
            }
            let result = (sum(kernels) / Double(a.count) / 2.5066) / bw
            return result.isFinite ? max(0, result) : Double.greatestFiniteMagnitude
        }
    }
}
