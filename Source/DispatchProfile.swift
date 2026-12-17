import Foundation

// Compare two live copies of the same cycle in one process. Reverse the
// order every batch to give both kernels the same share of warm GPU time.
enum DispatchProfile {
    static let option = "--compare-dispatch"
    private static let warmup = 2_048, batch = 128, window = 1_024
    private static let idleWindows = 2, activeWindows = 10
    private static let phases: [(name: String, command: Double?, windows: Int)] = [
        ("idle", nil, idleWindows), ("supply", 1, activeWindows), ("vent", 0, activeWindows)
    ]
    private static let header = "phase,step,full_s,split_s,full_ms_s,split_ms_s,speedup"
    private static let separator = ",", precision = 6
    private static let missing = "No gas partition on this design"
    private static let mismatch = "Full and partitioned gas updates differ at tick "

    private static let differingCell = "Dispatch difference at x, y, zone, mesh, cells"
    private static let differingCounts = "Accepted ticks, passes and retries by engine"
    private static let unexpectedError = "Solver failure"
    static func identical(_ a: Engine, _ b: Engine) -> Bool {
        if let failure = a.failure ?? b.failure { print(unexpectedError, failure); return false }
        if a.steps != b.steps || a.count != b.count || a.cadence.iterations != b.cadence.iterations || a.retries != b.retries {
            print(differingCounts, a.steps, a.cadence.iterations, a.retries, b.steps, b.cadence.iterations, b.retries)
            return false
        }
        if memcmp(a.cells, b.cells, a.count * MemoryLayout<Cell>.stride) == 0 &&
            memcmp(a.solid, b.solid, a.count) == 0 &&
            memcmp(a.mesh, b.mesh, a.count * MemoryLayout<SIMD4<Float>>.stride) == 0 { return true }
        for i in 0..<a.count {
            if memcmp(a.cells + i, b.cells + i, MemoryLayout<Cell>.stride) != 0 || a.solid[i] != b.solid[i]
                || memcmp(a.mesh + i, b.mesh + i, MemoryLayout<SIMD4<Float>>.stride) != 0 {
                print(differingCell, i % a.nx, i / a.nx, a.design.zone[i], a.mesh[i], b.mesh[i], a.cells[i], b.cells[i])
                break
            }
        }
        return false
    }

    private static func timedBatch(_ e: Engine) throws -> Double {
        let start = PerformanceCounters.clock()
        e.advance(batch)
        let duration = PerformanceCounters.clock() - start
        if let failure = e.failure { throw EngineFailure(failure) }
        return duration
    }

    static func run(_ split: Engine) throws {
        guard split.design.gasPartition != nil else { throw EngineFailure(missing) }
        split.advance(warmup)
        if let failure = split.failure { throw EngineFailure(failure) }
        split.cadence.automatic = true
        let full = try Engine(playbackFor: split)
        full.copyState(from: split)
        full.design.gasPartition = nil
        let windowMS = Double(window) * split.timeStep * 1_000
        print(header)
        for phase in phases {
            if let command = phase.command {
                full.setManual(command)
                split.setManual(command)
            }
            for _ in 0..<phase.windows {
                var baseline = 0.0, optimized = 0.0
                for i in 0..<(window / batch) {
                    if i.isMultiple(of: 2) {
                        baseline += try timedBatch(full)
                        optimized += try timedBatch(split)
                    } else {
                        optimized += try timedBatch(split)
                        baseline += try timedBatch(full)
                    }
                }
                guard identical(full, split) else { throw EngineFailure(mismatch + String(split.steps)) }
                let data = [baseline, optimized, windowMS / baseline, windowMS / optimized, baseline / optimized]
                print(([phase.name, String(split.steps)] + data.map { fmt($0, precision) }).joined(separator: separator))
                fflush(stdout)
            }
        }
    }
}
