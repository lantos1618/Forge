import Foundation

/// Native-independent createAudioTrack contract. Requests never claim that a
/// decoder or playback succeeded: only a matching provider acknowledgment can.
public struct UIAudioTrack: Sendable {
    public struct Snapshot: Equatable, Sendable {
        public var ready: Bool, playing: Bool, time: Double, duration: Double, rate: Double, volume: Double
        public init(
            ready: Bool = false, playing: Bool = false, time: Double = 0, duration: Double = 0, rate: Double = 1,
            volume: Double = 1
        ) {
            self.ready = ready
            self.playing = playing
            self.time = time
            self.duration = duration
            self.rate = rate
            self.volume = volume
        }
        public var valid: Bool {
            [time, duration, rate, volume].allSatisfy(\.isFinite) && time >= 0 && duration >= 0 && time <= duration
                && rate > 0 && rate <= 4 && volume >= 0 && volume <= 1 && (!playing || ready)
        }
    }
    public enum Operation: Equatable, Sendable {
        case load, play, pause
        case seek(Double)
        case rate(Double)
        case volume(Double)
        case release
    }
    public struct Request: Equatable, Sendable {
        public let source: String, generation: UInt64, sequence: UInt64, operation: Operation
        public init(source: String, generation: UInt64, sequence: UInt64, operation: Operation) {
            self.source = source
            self.generation = generation
            self.sequence = sequence
            self.operation = operation
        }
    }
    public enum Effect: Equatable, Sendable {
        case request(Request)
        case failure(String)
    }
    public private(set) var source: String, snapshot: Snapshot
    private(set) var lastTime = 0.0, generation: UInt64 = 1
    public private(set) var sequence: UInt64 = 0, acknowledgedSequence: UInt64 = 0, lastFailure: String?
    private var effects: [Effect] = [], loadRequested = false
    public init(source: String, duration: Double = 0) {
        self.source = String(source.prefix(16384))
        snapshot = Snapshot(duration: duration.isFinite ? max(0, duration) : 0)
    }
    private func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    public mutating func advance(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
    }
    @discardableResult public mutating func send(_ operation: Operation, at time: Double) -> Bool {
        guard accepts(time), !source.isEmpty else { return false }
        switch operation {
        case .seek(let value): guard value.isFinite else { return false }
        case .rate(let value): guard value.isFinite, value > 0, value <= 4 else { return false }
        case .volume(let value): guard value.isFinite, value >= 0, value <= 1 else { return false }
        case .load:
            guard !loadRequested else { return false }
            loadRequested = true
        default: break
        }
        lastTime = time
        lastFailure = nil
        sequence &+= 1
        let op: Operation
        if case .seek(let value) = operation {
            op = .seek(min(snapshot.duration, max(0, value)))
        } else {
            op = operation
        }
        effects.append(.request(.init(source: source, generation: generation, sequence: sequence, operation: op)))
        if operation == .release {
            generation &+= 1
            loadRequested = false
            snapshot.ready = false
            snapshot.playing = false
            snapshot.time = 0
            acknowledgedSequence = 0
        }
        return true
    }
    @discardableResult public mutating func toggle(at time: Double) -> Bool {
        send(snapshot.playing ? .pause : .play, at: time)
    }
    /// Sequence rejects delayed seek/play callbacks as well as observations from
    /// an old resource generation. Repeated current-sequence observations are valid.
    @discardableResult public mutating func acknowledge(
        _ request: Request, snapshot next: Snapshot, error: String? = nil, at time: Double
    ) -> Bool {
        guard accepts(time), request.source == source, request.generation == generation, request.sequence == sequence,
            request.sequence >= acknowledgedSequence, next.valid
        else { return false }
        lastTime = time
        acknowledgedSequence = request.sequence
        snapshot = next
        loadRequested = true
        if let error {
            let message = String(error.prefix(2048))
            lastFailure = message
            effects.append(.failure(message))
        }
        return true
    }
    public mutating func replaceSource(_ value: String, duration: Double = 0, at time: Double) {
        guard accepts(time), value != source else { return }
        _ = send(.release, at: time)
        source = String(value.prefix(16384))
        snapshot = Snapshot(duration: duration.isFinite ? max(0, duration) : 0)
        lastFailure = nil
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
}
