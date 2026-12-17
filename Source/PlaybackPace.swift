import Foundation

enum PlaybackPace: Equatable {
    case fastest
    case smooth
    case target(Double)
    case fixed(Int)

    static let fixedChoices = [1, 4, 8, 16, 32, 64, 128].map(PlaybackPace.fixed)
    static let realTime = 1_000.0
    private static let fastestTitle = "Fastest", smoothTitle = "Auto"
    private static let targetTitle = "Target", fixedTitle = "Batch"

    var label: String {
        switch self {
        case .fastest: return Self.fastestTitle
        case .smooth: return Self.smoothTitle
        case .target: return Self.targetTitle
        case .fixed: return Self.fixedTitle
        }
    }

    var requested: Double? {
        if case let .target(value) = self { return value }
        return nil
    }

    static func parseTarget(_ text: String) -> Double? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(clean), value.isFinite, value > 0 else { return nil }
        return value
    }
}

// Pace controls presentation and submission only. Every accepted tick still
// comes from Engine.advance with the same gas and mechanics stepping rules.
struct PlaybackSchedule {
    private static let interval = 16, maxTicks = 128
    private static let snapshotSeconds = 1.0 / 10
    private static let recovery = 0.25
    private static let milliseconds = 1_000.0
    private var secondsPerTick = 0.0
    private var paidThrough: Double

    init(at now: Double = ProcessInfo.processInfo.systemUptime) {
        paidThrough = now
    }

    func batch(_ mode: PlaybackPace, step: Int, dt: Double, smooth: Int) -> Int {
        if case let .fixed(ticks) = mode { return ticks }
        // A single-step jog may leave the next gas interval partly complete.
        let partial = step % Self.interval
        if partial != 0 { return Self.interval - partial }
        if mode == .smooth { return smooth }
        guard secondsPerTick > 0 else { return Self.interval }
        var affordable = min(Double(Self.maxTicks), Self.snapshotSeconds / secondsPerTick)
        if let target = mode.requested {
            let desired = Self.snapshotSeconds * target / (dt * Self.milliseconds)
            affordable = min(affordable, desired)
        }
        return max(1, Int(affordable) / Self.interval) * Self.interval
    }

    func ready(_ mode: PlaybackPace, batch: Int, dt: Double, at now: Double) -> Bool {
        guard let target = mode.requested else { return true }
        return (now - paidThrough) * target >= Double(batch) * dt * Self.milliseconds
    }

    mutating func completed(_ mode: PlaybackPace, steps: Int, dt: Double, seconds: Double, at now: Double) {
        guard steps > 0 else { return }
        let cost = seconds / Double(steps)
        // Respond immediately to slower passes, then grow batches gradually.
        secondsPerTick = max(cost, secondsPerTick + Self.recovery * (cost - secondsPerTick))
        if let target = mode.requested {
            let used = Double(steps) * dt * Self.milliseconds / target
            // Carry fractional time between draws, with bounded catch-up after stalls.
            paidThrough = max(paidThrough + used, now - Self.snapshotSeconds)
        }
    }
}
