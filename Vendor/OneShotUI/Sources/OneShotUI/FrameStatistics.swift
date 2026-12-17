import Foundation

/// Counts submitted frames, not a configured refresh rate. CPU time includes
/// layout and command encoding; it deliberately does not claim to measure GPU time.
public struct FrameStatistics: Sendable {
    public private(set) var framesPerSecond = 0.0
    public private(set) var cpuMilliseconds = 0.0
    private var windowStart: Double?
    private var frames = 0
    private var cpuSeconds = 0.0

    public init() {}

    public mutating func record(at time: Double, cpuDuration: Double) {
        guard time.isFinite, cpuDuration.isFinite, cpuDuration >= 0 else { return }
        guard let start = windowStart else {
            windowStart = time
            return
        }
        guard time >= start else {
            self = Self()
            windowStart = time
            return
        }
        frames += 1
        cpuSeconds += cpuDuration
        refresh(at: time)
    }

    /// The lightweight HUD can publish an idle interval without rendering content.
    public mutating func refresh(at time: Double) {
        guard time.isFinite, let start = windowStart, time >= start else { return }
        let elapsed = time - start
        guard elapsed >= 1 else { return }
        framesPerSecond = Double(frames) / elapsed
        cpuMilliseconds = frames > 0 ? cpuSeconds * 1_000 / Double(frames) : 0
        windowStart = time
        frames = 0
        cpuSeconds = 0
    }

    public var label: String {
        String(format: "%.0f FPS · %.1f ms CPU", framesPerSecond, cpuMilliseconds)
    }
}
