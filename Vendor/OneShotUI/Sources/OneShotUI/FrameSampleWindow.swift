import Foundation

/// Samples in the preceding second of host time. Asynchronous Metal callbacks
/// can arrive out of timestamp order, including after a HUD refresh.
public struct FrameSampleWindow: Sendable {
    private struct Sample: Sendable {
        let time: Double
        let duration: Double?
    }
    private var samples: [Sample] = []
    private var latest = -Double.infinity

    public init() {}

    public mutating func record(at time: Double, duration: Double? = nil) {
        guard time.isFinite, time > 0 else { return }
        expire(at: time)
        guard time > latest - 1 else { return }
        samples.append(
            Sample(
                time: time,
                duration: duration.flatMap {
                    $0.isFinite && $0 >= 0 ? $0 : nil
                }))
    }

    public mutating func snapshot(at time: Double) -> (fps: Int, milliseconds: Double?) {
        expire(at: time)
        var frames = 0
        var timed = 0
        var seconds = 0.0
        for sample in samples where sample.time <= time && sample.time > time - 1 {
            frames += 1
            if let duration = sample.duration {
                seconds += duration
                timed += 1
            }
        }
        return (frames, timed == 0 ? nil : seconds * 1000 / Double(timed))
    }

    private mutating func expire(at time: Double) {
        guard time > latest else { return }
        latest = time
        samples.removeAll { $0.time <= time - 1 }
    }
}
