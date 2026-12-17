import CoreML
import Foundation
import Metal

private enum CycleProfile {
    static let warmup = 2_048, window = 1_024
    static let idleWindows = 2, activeWindows = 10
    static let hold = "--hold"
    static let phases: [(name: String, command: Double?, windows: Int, holdWindows: Int)] = [
        ("idle", nil, idleWindows, idleWindows), ("supply", 1, activeWindows, 128), ("vent", 0, activeWindows, 32)
    ]
}

// Time complete, sequential snapshots. Playback may overlap these stages.
// Take equally spaced samples across each phase, advancing all intervening
// gas and motion intervals without paying for every intermediate render.
private enum FrameBudget {
    static let option = "--frame-budget"
    static let ticks = 16, samples = 64, targetFPS = 120.0
    static let budget = 1.0 / targetFPS, milliseconds = 1_000.0
    static let quantiles = [0.50, 0.95, 0.99], precision = 4
    static let centrePlane = 0.0
    static let separator = ","
    static let header = "phase,stage,samples,ticks_per_frame,mean_gas_passes,target_fps,budget_ms,mean_ms,p50_ms,p95_ms,p99_ms,max_ms,over_budget_frames"
    static let noImage = "Frame profile requires a rendered valve pressure cutaway."
    static let stopped = "Frame profile stopped before completing the requested ticks."
    enum Stage: String, CaseIterable { case solver, handoff, render, combined }

    static func run(_ studio: Studio) throws {
        let display = studio.e
        let worker = try Engine(playbackFor: display)
        studio.clip = true
        studio.showPlane = true
        studio.arrows = true
        studio.field = .pressure
        studio.z = centrePlane
        studio.refreshSection()
        studio.setView(true)
        studio.frameValve(studio.canvasSize)
        guard studio.valveCamera, studio.planeVisible, studio.surface != nil else {
            throw EngineFailure(noImage)
        }
        let clock = PerformanceCounters.clock
        print(header)
        for phase in CycleProfile.phases {
            if let command = phase.command { display.setManual(command) }
            worker.copyState(from: display)
            worker.cadence.automatic = true
            let start = worker.steps
            let intervals = phase.windows * CycleProfile.window / ticks
            var durations = [Stage: [Double]]()
            var passes = 0
            for sample in 1...samples {
                let target = start + (sample * intervals / samples) * ticks
                let skip = target - worker.steps - ticks
                if skip > 0 { worker.advance(skip) }
                if let failure = worker.failure { throw EngineFailure(failure) }
                try autoreleasepool {
                    let before = worker.cadence.iterations
                    let begin = clock()
                    worker.advance(ticks)
                    let solved = clock()
                    if let failure = worker.failure { throw EngineFailure(failure) }
                    guard worker.steps == target else { throw EngineFailure(stopped) }
                    display.copyState(from: worker)
                    let copied = clock()
                    studio.render()
                    let rendered = clock()
                    guard studio.surface != nil else { throw EngineFailure(noImage) }
                    passes += worker.cadence.iterations - before
                    durations[.solver, default: []].append(solved - begin)
                    durations[.handoff, default: []].append(copied - solved)
                    durations[.render, default: []].append(rendered - copied)
                    durations[.combined, default: []].append(rendered - begin)
                }
            }
            for stage in Stage.allCases {
                guard let values = durations[stage]?.sorted(), let maximum = values.last else {
                    throw EngineFailure(stopped)
                }
                let n = Double(values.count)
                let percentiles = quantiles.map { values[Int(ceil($0 * n)) - 1] }
                let times = [budget, values.reduce(0, +) / n] + percentiles + [maximum]
                let prefix = [phase.name, stage.rawValue, String(values.count), String(ticks),
                              fmt(Double(passes) / n, precision), String(Int(targetFPS))]
                let over = values.filter { $0 > budget }.count
                let row = prefix + times.map { fmt($0 * milliseconds, precision) } + [String(over)]
                print(row.joined(separator: separator))
            }
            fflush(stdout)
        }
    }
}

private enum PlaybackProfile {
    static let option = "--playback"
    private static let smooth = "--smooth", requested = "--target-ms-s"
    private static let invalid = "Expected a positive target in simulated ms per real second."
    static let duration = 8.0, poll = 0.005
    static let header = "wall_s,sim_ms,sim_ms_s,gas_passes,batch,steps"
    static let noProgress = "Playback stopped without completing a gas pass"
    static let separator = ","
    static let precision = 5

    // Drive the live playback worker and main-queue handoff. Includes the full
    // field render and copies, but no window compositor or user input.
    static func run(_ studio: Studio, args: [String]) throws {
        if let index = args.firstIndex(of: requested) {
            guard args.indices.contains(index + 1), let rate = PlaybackPace.parseTarget(args[index + 1])
            else { throw EngineFailure(invalid) }
            studio.selectPace(.target(rate))
        } else {
            studio.selectPace(args.contains(smooth) ? .smooth : .fastest)
        }
        studio.setTarget(1)
        let initial = studio.e.steps
        let start = PerformanceCounters.clock()
        var vented = false
        studio.playing = true
        defer { studio.playing = false }
        print(header)
        for sample in 1...Int(duration) {
            while PerformanceCounters.clock() - start < Double(sample) {
                if let failure = studio.e.failure { throw EngineFailure(failure) }
                guard studio.playing else { throw EngineFailure(noProgress) }
                studio.tick()
                _ = RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: poll))
            }
            let elapsed = PerformanceCounters.clock() - start
            let ticks = studio.e.steps - initial
            let ms = Double(ticks) * studio.e.timeStep * 1000
            let data = [elapsed, ms, ms/elapsed, Double(studio.e.cadence.iterations),
                        Double(studio.playbackBatch), Double(ticks)]
            print(data.map { fmt($0, precision) }.joined(separator: separator))
            fflush(stdout)
            if !vented && elapsed >= duration / 2 {
                studio.setTarget(0)
                vented = true
            }
        }
        if studio.e.steps == initial { throw EngineFailure(noProgress) }
    }
}

struct PerformanceCounters {
    var device = 0.0, submit = 0.0, diagnostics = 0.0, motion = 0.0
    static func clock() -> Double { ProcessInfo.processInfo.systemUptime }
}

// Benchmark exactly the same initial states, mechanical cadence and step counts across builds.
func profileLab() throws {
    let e = try Engine()
    let studio = try Studio(e)
    let hasANE = MLComputeDevice.allComputeDevices.contains {
        if case .neuralEngine = $0 { return true }
        return false
    }
    print("Neural Engine available:", hasANE, "· ANE inference: off")
    print("Gas: Metal · diagnostics:", e.usesMetalDiagnostics ? "Metal" : "CPU", "· moving bodies: CPU")
    print("Device", e.device.name, "· variable grid", "· per-case dt in ns")
    let clock = PerformanceCounters.clock
    func distribution(_ a: [Double]) -> String {
        let values = a.sorted()
        return [0.5, 0.95, 0.99].map { fmt(values[Int($0 * Double(values.count - 1))] * 1000, 3) }.joined(
            separator: " / ")
    }
    for (index, n) in [
        (initialAssembly, 128), (initialAssembly, 16), (1, 16),
    ] {
        e.design = try Design(examples[index].1)
        e.reset()
        studio.refreshSection()
        e.advance(512)
        var solver = [Double]()
        var raster = [Double]()
        var total = [Double]()
        e.perf = PerformanceCounters()
        e.profiling = true
        let frames = 8192 / n
        for _ in 0..<frames {
            let t = clock()
            e.advance(n)
            let middle = clock()
            studio.render()
            let end = clock()
            if let error = e.failure { throw EngineFailure(error) }
            solver.append(middle - t)
            raster.append(end - middle)
            total.append(end - t)
        }
        e.profiling = false
        let seconds = solver.reduce(0, +)
        let p = e.perf
        print(
            examples[index].0, e.nx, "×", e.ny, "+", e.design.ring?.extra ?? 0, fmt(e.timeStep * 1e9, 0), "ns",
            n, "steps/tick · steps/s",
            fmt(8192 / seconds, 0), "· ms p50/95/99 solver",
            distribution(solver), "field", distribution(raster), "combined", distribution(total))
        print(
            " % wall submit+wait", fmt(100 * p.submit / seconds, 1), "including GPU",
            fmt(100 * p.device / seconds, 1), "diagnostics", fmt(100 * p.diagnostics / seconds, 1), "motion",
            fmt(100 * p.motion / seconds, 1))
    }
    studio.load(0)
    let worker = try Engine(playbackFor: e)
    var ui = [Double]()
    var completed = [Double]()
    for _ in 0..<128 {
        let begin = clock()
        worker.copyState(from: e)
        let submitted = clock()
        worker.advance(16)
        let handoff = clock()
        e.copyState(from: worker)
        studio.render()
        let finish = clock()
        ui.append((submitted - begin) + (finish - handoff))
        completed.append(finish - begin)
    }
    print("Playback copies + field ms p50/95/99", distribution(ui), "including worker", distribution(completed))
    studio.field = .curl
    var curl = [Double]()
    for _ in 0..<64 {
        let begin = clock()
        studio.render()
        curl.append(clock() - begin)
    }
    print("Metal vorticity + field ms p50/95/99", distribution(curl))
    studio.field = .speed
    studio.setView(true)
    var orbit = [Double]()
    for _ in 0..<80 {
        studio.yaw += 0.01
        let t = clock()
        studio.renderCamera()
        orbit.append(clock() - t)
    }
    print("3D orbit ms p50/95/99", distribution(orbit))
}

func profileCycle(_ args: [String]) throws {
    // Compare dispatch implementations on the same full-resolution stencil.
    // Other profiles measure the starter unless uniform exterior air is requested.
    let uniform = args.contains(DispatchProfile.option) || args.contains(QEVFixture.uniformOption)
    let model = try Design(QEVFixture.source(uniform: uniform))
    let e = try Engine(initialDesign: model)
    if args.contains(DispatchProfile.option) { return try DispatchProfile.run(e) }
    let studio = try Studio(e)
    if args.contains(PlaybackProfile.option) { return try PlaybackProfile.run(studio, args: args) }
    // Keep the original warm-up in the benchmark only.
    e.advance(CycleProfile.warmup)
    if let failure = e.failure { throw EngineFailure(failure) }
    if args.contains(FrameBudget.option) { return try FrameBudget.run(studio) }
    guard let ram = e.design.guides.firstIndex(where: { $0.cylinder != nil }) else {
        throw EngineFailure("Missing cylinder")
    }
    let worker = try Engine(playbackFor: e)
    studio.field = .speed
    studio.setView(args.contains("--3d"))
    let batch = args.contains("--smooth") ? 32 : 128
    let clock = PerformanceCounters.clock
    print(
        "phase,step,sim_ms,steps_s,sim_ms_s,solver_ms,gas_gpu_ms,motion_ms,diagnostics_ms,handoff_ms,render_ms,ram_mm,ram_m_s,head_bar,spring_bar,pad_mm,peak_mach,top_um,lower_um,top_g_s,lower_g_s,stem_um"
    )
    for phase in CycleProfile.phases {
        if let command = phase.command { e.setManual(command) }
        worker.copyState(from: e)
        worker.cadence.automatic = args.contains("--auto")
        worker.profiling = true
        let windows = args.contains(CycleProfile.hold) ? phase.holdWindows : phase.windows
        for _ in 0..<windows {
            var solver = 0.0
            var copy = 0.0
            var render = 0.0
            worker.perf = PerformanceCounters()
            for _ in 0..<(CycleProfile.window / batch) {
                let t = clock()
                worker.advance(batch)
                if let f = worker.failure { throw EngineFailure("Step \(worker.steps): " + f) }
                let m = clock()
                e.copyState(from: worker)
                let h = clock()
                studio.render()
                solver += m - t
                copy += h - m
                render += clock() - h
            }
            let a = e.slides[ram]
            let p = worker.perf
            let hz = Double(CycleProfile.window) / solver
            let perBatch = 1000 * Double(batch) / Double(CycleProfile.window)
            let values: [Double] = [
                Double(e.steps), e.sample.time * 1000, hz, hz * e.timeStep * 1000,
                solver * perBatch, p.device * perBatch, p.motion * perBatch, p.diagnostics * perBatch,
                copy * perBatch, render * perBatch,
                a.x * 1000, a.speed, a.cylinderBar.x, a.cylinderBar.y, e.slides[1].x * 1000, e.sample.peak,
                e.slides[2].inward * 1e6, e.slides[3].inward * 1e6, e.slides[2].lipFlow, e.slides[3].lipFlow,
                (e.slides[6].x - e.slides[1].x) * 1e6,
            ]
            print(phase.name + "," + values.map { fmt($0, 5) }.joined(separator: ","))
            fflush(stdout)
        }
    }
}
