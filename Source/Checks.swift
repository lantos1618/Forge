import Foundation

private enum PlaybackCheck {
    static let interval = 16
    static let maximum = 128
    static let initialCost = 0.016, costlyPaint = 0.050, slowSolve = 0.096, fastSolve = 0.002
    static let paceStep = 112e-9, requested = 0.05, measured = 0.02
    static let waiting = 0.03, ready = 0.04, completed = 0.06, fastBatch = 80
    static let nonPositive = "0", invalid = "NaN"
    static let cadenceError = "Playback batch did not adapt to solve and paint costs"
    static let dispatchError = "Partitioned and full-grid gas updates differ"

    static func verify(_ e: Engine) throws {
        var schedule = PlaybackSchedule(at: 0)
        let pace = PlaybackPace.target(requested)
        guard !schedule.ready(pace, batch: interval, dt: paceStep, at: waiting),
              schedule.ready(pace, batch: interval, dt: paceStep, at: ready),
              PlaybackPace.parseTarget(nonPositive) == nil, PlaybackPace.parseTarget(invalid) == nil
        else { throw EngineFailure(cadenceError) }
        schedule.completed(pace, steps: interval, dt: paceStep, seconds: measured, at: completed)
        guard schedule.batch(.fastest, step: interval, dt: paceStep, smooth: interval) == fastBatch,
              schedule.batch(pace, step: interval, dt: paceStep, smooth: interval) == 2 * interval,
              schedule.batch(.fastest, step: interval + 1, dt: paceStep, smooth: interval) == interval - 1
        else { throw EngineFailure(cadenceError) }
        let metrics = PlaybackMetrics()
        let initial = metrics.batch
        metrics.completed(interval, seconds: initialCost)
        let normal = metrics.batch
        metrics.painted(seconds: costlyPaint)
        let painted = metrics.batch
        metrics.completed(2 * interval, seconds: slowSolve)
        let fast = PlaybackMetrics()
        fast.completed(interval, seconds: fastSolve)
        guard initial == interval, normal == 2 * interval, painted == 3 * interval,
              metrics.batch == interval, fast.batch == maximum else { throw EngineFailure(cadenceError) }

        let starter = e.design
        try AirGridCheck.verify(e)
        e.design = try Design(QEVFixture.source(uniform: true))
        e.reset()
        // Compare every conserved value and wall impulse for the same input.
        guard let plan = e.design.gasPartition, plan.indices.count == e.count,
              plan.regularCount > plan.coupledCount else { throw EngineFailure(dispatchError) }
        let full = try Engine(playbackFor: e)
        full.copyState(from: e)
        full.design.gasPartition = nil
        for solver in [e, full] {
            solver.setManual(1)
            solver.cadence.automatic = true
        }
        for _ in 0..<(maximum / interval) {
            e.advance(interval)
            full.advance(interval)
            guard DispatchProfile.identical(e, full) else { throw EngineFailure(dispatchError) }
        }
        e.design = starter
        e.reset()
    }
}

private enum VolumeCheck {
    static let through = "vertical:[\"Post\"]"
    static let closed = "vertical:[]"
    static let program = """
    const e = createEngine().view({mode:View.Section,plane:Plane.XY,z:mm(0.5)})
    e.domain({solver:FlowSolver.Volume3D, width:mm(64),height:mm(28),
        resolution:mm(0.25),depth:mm(5.25),sponge:mm(1)})
    const body = assembly("Fixture").revolve(mm(14),{vertical:["Post"]})
        .add(rectangle(mm(1),mm(26)).at(mm(32),mm(1)).name("Post"))
        .fill("Pulse",{x:mm(30),y:mm(12),width:mm(2),height:mm(4),pressure:bar(1.4)})
    e.scene([body,freeAir(mm(3),mm(3))])
    """
    static let steps = 160
    static let probeX = 134, probeY = 56, barrierX = 129, offPlane = 4
    static let minRisePa = 10.0, maxDriftPa = 1.0
    static func verify(_ e: Engine) throws {
        var rises = [Double]()
        for open in [true,false] {
            let text = open ? program : program.replacingOccurrences(of: through, with: closed)
            e.design = try Design(text)
            e.reset()
            guard let grid = e.design.ring, grid.whole,
                e.solid[grid.index(barrierX,probeY,0)] != 0,
                (e.solid[grid.index(barrierX,probeY,offPlane)] == 0) == open
            else { throw EngineFailure("3D obstacle mask") }
            let i = grid.index(probeX,probeY,0)
            let p = e.cells[i].pressure
            e.advance(steps)
            if let f = e.failure { throw EngineFailure(f) }
            rises.append(Double(e.cells[i].pressure - p))
        }
        print("3D pressure change beyond obstruction (Pa), bypass and sealed", rises)
        guard rises[0] > minRisePa, abs(rises[1]) < maxDriftPa else { throw EngineFailure("XYZ bypass test") }
    }
}

func checkComponents() throws {
    try checkCatalog()
    let e = try Engine()
    try VolumeCheck.verify(e)
    let s = try Studio(e)
    func open(_ name: String) throws {
        guard let text = examples.first(where: { $0.0 == name })?.1, s.apply(text, remember: false)
        else { throw EngineFailure("Could not load " + name + " " + s.message) }
    }
    try open("QEV")
    guard s.adaptive, e.design.spatial else { throw EngineFailure("Missing adaptive playback") }
    try PlaybackCheck.verify(e)
    try CavityTest.verify(e)
    let testWall: [UInt8] = [0, 1, 0, 0, 0, 0, 0]
    try testWall.withUnsafeBufferPointer { mask in
        guard vectorSpan(3, 0, 1, 0, 6, mask.baseAddress!, 7, 1) == 3,
            vectorSpan(3, 0, 0, -1, 4, mask.baseAddress!, 7, 1) == 1,
            vectorSpan(3, 0, -1, 0, 2, mask.baseAddress!, 7, 1) == 2
        else { throw EngineFailure("Flow vector crossed a solid or domain boundary") }
    }
    guard e.headRegion != nil else { throw EngineFailure("Missing moving cylinder gauge") }
    e.cadence.automatic = true
    e.advance(128)
    e.cache()
    e.advance(128)
    let snapshot = e.sample
    let passes = e.cadence.iterations
    guard e.failure == nil, passes < 256, snapshot.time == 256 * e.timeStep else {
        throw EngineFailure("Adaptive timestep failed to reduce gas work")
    }
    e.rewind(128)
    e.advance(128)
    guard e.cadence.iterations == passes, e.sample.pressure == snapshot.pressure else {
        throw EngineFailure("Adaptive replay mismatch")
    }
    e.reset()
    var clock = RunClock()
    clock.setRunning(true, at: 10)
    clock.setRunning(true, at: 25)
    clock.setRunning(false, at: 50)
    clock.setRunning(true, at: 100)
    guard clock.seconds(at: 146) == 86, RunClock.display(86.25) == "01:26.2",
        RunClock.display(3600.5) == "1:00:00.5" else { throw EngineFailure("Run clock") }
    let cadence = PlaybackMetrics()
    cadence.completed(64, seconds: 0.008)
    let fast = cadence.batch
    for _ in 0..<12 { cadence.completed(16, seconds: 0.025) }
    guard fast == 128 && cadence.batch == 16 else { throw EngineFailure("Adaptive cadence") }
    // Stress the retry path from one step inside a coupling interval.
    // Compare against the same interval advanced at half the requested dt.
    let dt = e.timeStep
    e.advance(1)
    let reference = try Engine(playbackFor: e)
    reference.copyState(from: e)
    let face = e.design.guides[0].faces.first(where: { e.solid[$0.0] == 0 })!.0
    let previous = e.mesh[face]
    e.design.runningStep = dt * 8
    reference.design.runningStep = dt * 4
    e.advance(1)
    reference.advance(2)
    let impulse = e.mesh[face] - previous
    let finer = (reference.mesh[face] - previous) / 2
    guard e.failure == nil, reference.failure == nil, e.steps == 2,
        e.retries == 1, e.substeps == 2, e.sample.heliumMass == 0,
        abs(e.sample.mass - reference.sample.mass) < 1e-8,
        abs(impulse.y - finer.y) + abs(impulse.z - finer.z) < 0.5,
        abs(impulse.y) + abs(impulse.z) > 0
    else {
        throw EngineFailure("Adaptive gas retry or wall impulse mismatch")
    }
    let stable = e.cells[face]
    let acceptedMesh = e.mesh[face]
    e.design.runningStep = dt * 256
    e.advance(1)
    guard e.failure != nil, e.steps == 2, stable.q == e.cells[face].q,
        stable.s == e.cells[face].s, acceptedMesh == e.mesh[face]
    else {
        throw EngineFailure("Rejected gas interval changed the committed state")
    }
    e.reset()
    for field in Field.allCases where field.supportsCurve {
        let scale = field.scale
        for curved in [true, false] {
            let map = ColourTransfer(field, scale, curved)
            guard map.index(Float(scale.0)) == 0, map.index(Float(scale.1)) == 1023,
                abs(map.index(Float(map.midpoint)) - 512) <= 1
            else { throw EngineFailure("Colour transfer") }
        }
    }
    let original = e.steps
    let mask = e.design.wall
    let pressure = e.sample.pressure
    s.setView(false)
    s.showCells = true
    s.zoomAt(32)
    guard s.inspectCells, s.image?.width == e.nx, s.outline != nil else {
        throw EngineFailure("Section inspection")
    }
    s.showCells = false
    s.fit()
    guard e.steps == original, e.design.wall == mask, e.sample.pressure == pressure else {
        throw EngineFailure("Camera changed solver state")
    }
    for old in ["lab.air(\"A\").at(1,1)", "cad.mount()", "part Body() {}", "p.engine()"] {
        guard (try? Design(old)) == nil else { throw EngineFailure("Retired grammar accepted") }
    }
    try open("Car")
    e.advance(1000)
    guard abs(e.materialState.solids[1].center.y - 65) < 1e-7 else { throw EngineFailure("Cart contact") }
    let mass = e.sample.channels[0]
    let inertia = e.sample.channels[1]
    e.materialState.solids[1].velocity.x = 150
    e.advance(150)
    let cart = e.materialState.solids
    guard cart[1].velocity.x > 0, cart[1].velocity.x < 150,
        [2, 3].allSatisfy({ cart[$0].omega < 0 && abs(cart[$0].omega * 35 + cart[1].velocity.x) < 0.01 })
    else { throw EngineFailure("Rolling contact on both wheels") }
    s.adjust(e.design.knobs[0], 50)
    let ratio = 50.0 / 35.0
    guard let scene = e.design.settings.device?.scene, scene.bodies[2].w == 100, scene.bodies[3].w == 100,
        abs(e.sample.channels[0] / mass - ratio * ratio) < 1e-7,
        abs(e.sample.channels[1] / inertia - pow(ratio, 4)) < 1e-7,
        Hull(e, limit: nil).vertices.count > 100
    else { throw EngineFailure("Shared wheel signal") }
    guard (try? Design("square(slider(watts(1)))")) == nil else {
        throw EngineFailure("Unit mismatch accepted")
    }
    try open("QEV")
    print("PASS · two designs, cell inspection, removed bindings, axle contact, shared radius and units")
}
