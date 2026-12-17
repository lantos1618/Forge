import CoreGraphics
import Foundation

// Test and preview inputs are always built from the bundled source. The tank
// and generator have independent sliders, even when their defaults coincide.
enum QEVFixture {
    static let initialBar = 100, lowBar = 4, previewBar = 60
    static let lod = 4, uniformOption = "--uniform"
    static let gridWidth = 1_408, gridHeight = 560
    static let feedColumns = 272..<282, feedRows = 180...198
    static let upperRow = 146, lowerRow = 181
    static let unexpectedDefaults = "Unexpected QEV pressure or free-air settings"
    private static let defaultLOD = "freeAirLOD:\(lod)", uniformLOD = "freeAirLOD:1"
    private static func charge(_ bar: Int) -> String { "const charge = slider(bar(\(bar)))" }

    static func source(bar: Int = initialBar, uniform: Bool = false) throws -> String {
        let text = examples[initialAssembly].1
        let start = charge(initialBar)
        guard text.contains(start), text.contains(defaultLOD) else { throw EngineFailure(unexpectedDefaults) }
        let input = text.replacingOccurrences(of: start, with: charge(bar))
        return uniform ? input.replacingOccurrences(of: defaultLOD, with: uniformLOD) : input
    }
}

private enum ReleaseWindow {
    static let shortSupply = 12_288, fullSupply = 65_536
    static let observation = 65_536
    static let balanceSupply = 39_936, balanceEnd = 229_376
    static let columns = "steps ms wall_s gas_passes dt_ns travel_mm pressure_bar gas_mg exhaust_g_s valve_mm upper_g_s lower_g_s ram_peak_m_s"
    static let turns = "Expected simultaneous inward flow through both turns and gas motion in the cylinder"
    static let shortFlag = "--short"
    static let tapsFlag = "--taps", tapRow = "tap", delivery = "Delivery"
    static let missingDelivery = "The design has no Delivery gauge."
    static let chunk = 1024, milliseconds = 1_000.0
}

func checkSpatial(_ e: Engine) throws {
    func run(_ source: String, _ n: Int) throws {
        e.design = try Design(source)
        e.reset()
        try advance(n)
    }
    func advance(_ n: Int) throws {
        e.advance(n)
        if let f = e.failure { throw EngineFailure("Spatial step \(e.steps) · " + f) }
    }
    func check(_ condition: Bool, _ reason: String) throws {
        if !condition { throw EngineFailure("Spatial regression · " + reason) }
    }
    try run(QEVFixture.source(bar: QEVFixture.lowBar), 0)
    let d = e.design
    guard let ram = d.guides.firstIndex(where: { $0.cylinder != nil }) else {
        throw EngineFailure("Cylinder missing")
    }
    let capacity = Double(d.supplyCells.count) * d.cellVolume * Double(d.supplyWeight)
    try check(
        d.nx == QEVFixture.gridWidth && d.ny == QEVFixture.gridHeight && d.ring?.extra == 8 * 44 * 22
            && abs(capacity - 68 * pow(0.0254, 3)) < 1e-9,
        "large domain and tank capacity")
    try check(
        d.gases[1].bar == Double(QEVFixture.lowBar) && d.settings.freeAirLOD == QEVFixture.lod
            && e.generator.target == Double(QEVFixture.initialBar) && !e.generator.active,
        QEVFixture.unexpectedDefaults)
    let bore = d.parts.first(where: { $0.id == "Cylinder.Bore" })
    try check(
        abs((bore?.h ?? 0) * d.scale - 12.7) < 1e-6 && abs(d.guides[ram].limit - 0.15) < 1e-9,
        "ram bore and usable travel")
    for y in QEVFixture.feedRows {
        for x in QEVFixture.feedColumns { try check(e.solid[y * e.nx + x] == 0, "flush feed") }
    }
    e.setManual(1)
    try advance(12288)
    print(
        "Large assembly · capacity L", capacity * 1000, "stroke mm", d.guides[ram].limit * 1000, "pilot bar",
        e.sample.pressure[2], "ram mm", e.slides[ram].x * 1000)
    try check(
        e.slides[0].x > 0.005 && e.slides[1].x > 0.001 && e.sample.pressure[2] > 1.1 && e.slides[ram].x > 0,
        "large assembly response")
    let lips = e.slides[2...3]
    let bow = e.slides[6].x - e.slides[1].x
    print(
        "4 bar · gaps μm", lips.map { $0.inward * 1e6 }, "flux g/s", lips.map { $0.lipFlow }, "stem offset μm",
        bow * 1e6)
    try check(
        lips.allSatisfy { $0.lipFlow > 0 && $0.inward > 0 } && abs(bow) > 1e-9 && e.sample.pressure[3] > 1.02,
        "gas through lifted lips and elastic stem")
    if CommandLine.arguments.contains("--refine") {
        let barrel = e.sample.pressure[3]
        let step = e.timeStep
        e.reset()
        e.design.runningStep = step / 2
        e.setManual(1)
        try advance(24576)
        print(
            "4 bar refinement · barrel bar", barrel, "→", e.sample.pressure[3],
            "stem μm", e.deflection(6) * 1e6, "gaps μm", e.slides[2...3].map { $0.inward * 1e6 },
            "flux g/s", e.slides[2...3].map { $0.lipFlow })
        try check(
            e.slides[2...3].allSatisfy { $0.lipFlow > 0 && $0.inward > 0 }
                && e.sample.pressure[3] > 1.02, "refined gas through lips")
    }
    try run(examples[initialAssembly].1, 0)
    try check(e.design.gases[1].bar == Double(QEVFixture.initialBar), QEVFixture.unexpectedDefaults)
    try check(e.slides[2].inward == 0 && e.slides[3].inward == 0, "unloaded lips")
    e.setManual(1)
    try advance(4096)
    let loaded = e.slides
    try check(
        loaded[1].x == d.guides[1].limit && loaded[2].inward > 0.00025 && loaded[3].inward > 0.00025,
        "lip travel past pad stop")
    for k in 2...3 {
        let b = e.design.guides[k]
        let a = loaded[k]
        let pose = b.posed(a)
        let outerRow = k == 2 ? QEVFixture.upperRow : QEVFixture.lowerRow
        try check(
            b.grid.contains(where: { $0 / e.nx == outerRow }), "resting lip reaches the bore")
        if pose.grid.contains(where: { $0 / e.nx == outerRow }) {
            let edge = pose.grid.first(where: { $0 / e.nx == outerRow })! + a.shift
            try check(e.mesh[edge].z > 0 && e.mesh[edge].z <= 1, "fractional lip clearance")
        }
        try check(pose.grid.allSatisfy { e.solid[$0 + a.shift] == UInt8(k + 2) }, "bent cells")
        try check(abs(a.x - loaded[1].x) < 1e-10 && a.torque.isFinite, "bonded root")
    }
    print(
        "100 bar supply · seated pad, upper / lower lip inward mm", loaded[2].inward * 1000,
        loaded[3].inward * 1000)
    e.cache()
    try advance(128)
    let replay = e.sample
    e.rewind(4096)
    try advance(128)
    try check(
        e.sample.pressure == replay.pressure && e.slides[2].bend == replay.slides[2].bend, "bent lip rewind")
    try advance(8064)
    print(
        "100 bar · pilot and barrel bar", e.sample.pressure[2], e.sample.pressure[3], "ram mm",
        e.slides[ram].x * 1000)
    try check(e.sample.pressure[3] > 5 && e.slides[ram].x > 0.001, "high pressure transmission")
    e.setManual(0)
    try advance(12288)
    print(
        "After vent · sleeve mm", e.slides[0].x * 1000, "inward mm", e.slides[2].inward * 1000,
        e.slides[3].inward * 1000)
    try check(e.slides[2].inward < loaded[2].inward && e.slides[3].inward < loaded[3].inward, "lip recovery")
    let vent = e.history.filter { $0.time > 12288 * e.timeStep }
    try check(
        vent.contains { $0.slides[1].gasDrive < 0 && $0.slides[1].speed < 0 }
            && vent.contains { $0.slides[1].x < loaded[1].x - d.spacing / 2 },
        "gas pressure must unseat the pad after pilot venting")
    let deflection = e.deflection(6)
    let circumferential = e.annularFlow()
    print("After vent · centre μm", deflection * 1e6, "around g/s", circumferential)
    try check(vent.contains { $0.slides[6].x < -1e-8 }, "reverse band travel under pressure")
    try check(vent.contains { abs($0.channels[d.signals.firstIndex { $0.field == "annulusFlow" }!]) > 1e-6 }, "measured annular flow")
    print("PASS · spatial coupling, QEV travel, rubber, load, vent and replay")
}

// Exercise moving-wall crossings through the full stroke, including the
// regression reported near step 74,496. Use the same controller as the UI.
func checkSustainedFlow(_ e: Engine, _ args: [String]) throws {
    let pressures = args.dropFirst(2).compactMap { Int($0) }
    for pressure in pressures.isEmpty ? [60, 100, 300] : pressures {
        let source = try QEVFixture.source(bar: pressure, uniform: args.contains(QEVFixture.uniformOption))
        e.design = try Design(source)
        e.reset()
        guard let ram = e.design.guides.firstIndex(where: { $0.cylinder != nil }),
            e.design.gases[1].bar == Double(pressure)
        else { throw EngineFailure("Check QEV inputs") }
        let start = PerformanceCounters.clock()
        var peak = 0.0
        while e.steps < 98304 {
            if e.steps == 4096 { e.setManual(1) }
            if e.steps == 81920 { e.setManual(0) }
            e.advance(1024)
            let a = e.slides[ram]
            peak = max(peak, a.x)
            if e.steps % 4096 == 0 || e.failure != nil {
                print(
                    pressure, "bar step", e.steps, "ram mm", fmt(a.x * 1000, 3), "m/s", fmt(a.speed), "retries",
                    e.retries, "substeps", e.substeps, "wall s", fmt(PerformanceCounters.clock() - start))
                fflush(stdout)
            }
            if let f = e.failure { throw EngineFailure("Flow check at \(pressure) bar step \(e.steps) · " + f) }
            guard e.sample.mass.isFinite, e.sample.energy.isFinite, e.sample.heliumMass == 0,
                a.x >= 0, a.x <= e.design.guides[ram].limit
            else { throw EngineFailure("Invalid sustained flow") }
        }
        guard peak > 0.001, e.slides[0].x < 0.001 else { throw EngineFailure("Actuator did not respond") }
        print("PASS sustained flow", pressure, "bar")
    }
}

// Measure release at the outlet and inside the moving cylinder independently.
func checkRelease(_ e: Engine, _ args: [String]) throws {
    let bar = args.compactMap { Int($0) }.first ?? QEVFixture.previewBar
    let source = try QEVFixture.source(bar: bar, uniform: args.contains(QEVFixture.uniformOption))
    e.design = try Design(source)
    e.reset()
    guard e.design.gases[1].bar == Double(bar) else { throw EngineFailure(QEVFixture.unexpectedDefaults) }
    e.cadence.automatic = !args.contains("--fixed")
    guard let ram = e.design.guides.firstIndex(where: { $0.cylinder != nil }),
        let outlet = e.design.signals.firstIndex(where: { $0.name == "Exhaust" })
    else { throw EngineFailure("Missing outlet or ram") }
    let start = PerformanceCounters.clock()
    var loaded = 0.0, peak = 0.0, loadedPressure = 0.0
    var bothTurns = false
    let audit = args.contains("--balance")
    let taps = args.contains(ReleaseWindow.tapsFlag)
    let delivery = e.design.signals.firstIndex { $0.name == ReleaseWindow.delivery }
    if taps && delivery == nil { throw EngineFailure(ReleaseWindow.missingDelivery) }
    // A shorter supply pulse still needs the full observation window. Gas
    // continues entering the cylinder while the sleeve and seal are moving.
    let pulse = args.contains(ReleaseWindow.shortFlag) ? ReleaseWindow.shortSupply : ReleaseWindow.fullSupply
    let release = audit ? ReleaseWindow.balanceSupply : pulse
    let end = audit ? ReleaseWindow.balanceEnd : release + ReleaseWindow.observation
    var initialMass: Double?, discharged = 0.0
    var returning = false, last = e.sample.time, previous = 0.0
    e.setManual(1)
    print(ReleaseWindow.columns)
    while e.steps < end {
        let before = e.sample.time
        e.advance(ReleaseWindow.chunk)
        if let problem = e.failure { throw EngineFailure(problem) }
        guard let head = e.headGas() else { throw EngineFailure("Missing head gas") }
        guard let region = e.headRegion,
            abs(e.sample.inventory[region] * 1e6 - head.mg) < 0.0001 * head.mg,
            abs(e.sample.pressure[region] - head.bar) < 0.0001 * head.bar
        else { throw EngineFailure("Moving cylinder measurement disagrees with direct integration") }
        let flow = e.sample.channels[outlet]
        // Emit the accepted diagnostic history without inserting extra solves.
        if taps, let delivery {
            for row in e.history.reversed().prefix(while: { $0.time > before }).reversed() {
                print(ReleaseWindow.tapRow, row.time * ReleaseWindow.milliseconds, row.channels[delivery], row.channels[outlet])
            }
        }
        if e.steps > release, let readout = SeatFlow(e), readout.upper > 0, readout.lower > 0,
            readout.ramPeak > 0, flow > 0 { bothTurns = true }
        if audit && e.steps > release + 12288 {
            for sample in e.history.suffix(8) where sample.time > last {
                if initialMass != nil {
                    discharged += 500 * (sample.time - last) * (sample.channels[outlet] + previous)
                }
                last = sample.time
                previous = sample.channels[outlet]
            }
            let a = e.slides[ram]
            if a.speed < -0.001 { returning = true }
            if initialMass == nil || e.steps % 4096 == 0 {
                let mass = try ventInventory(e, e.design.signals[outlet])
                if initialMass == nil { initialMass = mass }
                let residual = mass + discharged - initialMass!
                print("balance", e.steps, "mg", fmt(mass, 3), "out", fmt(discharged, 3),
                      "residual", fmt(residual, 3), "N gas", fmt(a.gasDrive, 3),
                      "spring", fmt(e.design.guides[ram].spec.springForce(a.x), 3),
                      "stop", fmt(a.contact, 3), "speed", fmt(a.speed, 4))
            }
        }
        if e.steps % 4096 == 0 || e.steps == release {
            let turn = SeatFlow(e)
            print(e.steps, fmt(e.sample.time * 1000, 3), fmt(PerformanceCounters.clock() - start),
                  e.cadence.iterations, fmt(e.timeStep * 1e9 * e.cadence.lastFraction, 1),
                  fmt(e.slides[ram].x * 1000, 3), fmt(head.bar, 3), fmt(head.mg, 3),
                  fmt(flow, 3), fmt(e.slides[1].x * 1000, 3),
                  fmt(turn?.upper ?? .nan, 3), fmt(turn?.lower ?? .nan, 3), fmt(turn?.ramPeak ?? .nan, 3))
            fflush(stdout)
        }
        if e.steps == release {
            loaded = head.mg
            loadedPressure = head.bar
            e.setManual(0)
        } else if e.steps > release { peak = max(peak, flow) }
    }
    guard let head = e.headGas(), peak > 0, head.mg < loaded, head.bar < loadedPressure else {
        throw EngineFailure("Expected outflow and falling cylinder mass and pressure")
    }
    guard bothTurns else { throw EngineFailure(ReleaseWindow.turns) }
    if audit {
        guard let initialMass, returning, discharged > 0,
            abs(try ventInventory(e, e.design.signals[outlet]) + discharged - initialMass) < initialMass * 0.01
        else { throw EngineFailure("Check return motion and integrated exhaust mass") }
    }
    print("PASS exhaust and falling cylinder mass, peak g/s", peak)
}

private enum VentDomain {
    static let cellsPerUnit = 4.0, milligramsPerKilogram = 1e6
    static let missing = "Missing exhaust section or local cavity"
    static let empty = "No open cell at the cylinder seed"
    static let leak = "Unaccounted path to atmosphere at step "
    static let disconnected = "Open exhaust is disconnected from the bore"
    static let fixedWall: UInt8 = 1

    // Gather buckets are indexed by the destination in the section. A cap
    // voxel can meet a different Y row at its own radius. Use the solver's
    // links in both directions instead of inferring a path from proximity.
    static func connections(_ ring: RingGrid, _ ports: CavityPorts) -> [Int: [Int]] {
        var links = [Int: [Int]]()
        func add(_ edge: Int, _ x: Int, _ y: Int) {
            let section = y * ring.nx + x
            for source in ports.sources(edge) where source.y > 0 {
                let voxel = Int(source.x)
                links[section, default: []].append(voxel)
                links[voxel, default: []].append(section)
            }
        }
        for row in 0..<ring.rows {
            let y = ring.y0 + row
            add(row, ring.x0 - 1, y)
            add(ring.rows + row, ring.x0 + ring.width, y)
        }
        let top = ring.rows + ring.rows
        for col in 0..<ring.width {
            let x = ring.x0 + col
            add(top + col, x, ring.y0 - 1)
            add(top + ring.width + col, x, ring.y0 + ring.rows)
        }
        return links
    }
}

// Close the planar exhaust gauge and walk only faces that can transport gas.
// The mesh weight already accounts for mirrored depth and moving boundaries.
private func ventInventory(_ e: Engine, _ gauge: Gauge) throws -> Double {
    guard let ring = e.design.ring, let ports = ring.ports,
        let x = gauge.x, let y = gauge.y, let height = gauge.height
    else { throw EngineFailure(VentDomain.missing) }
    let scale = VentDomain.cellsPerUnit
    let col = Int(x * scale), rows = Int(y * scale)..<Int((y + height) * scale)
    let (window, head) = e.cylinderWindow
    let nx = e.nx, mask = e.solid, gas = e.cells, weight = e.mesh
    let start = Int(window.x) + nx * Int((window.z + window.w) / 2)
    guard head > window.x, window.w > window.z, mask[start] == 0 else {
        throw EngineFailure(VentDomain.empty)
    }
    let links = VentDomain.connections(ring, ports)
    let plane = e.design.planeCount
    let columns = ring.x0..<(ring.x0 + ring.width)
    let bands = ring.y0..<(ring.y0 + ring.rows)
    var seen = [Bool](repeating: false, count: e.count)
    seen[start] = true
    var queue = [start], index = 0
    var mass = 0.0
    func visit(_ j: Int) {
        guard !seen[j], mask[j] == 0 else { return }
        seen[j] = true
        queue.append(j)
    }
    func visitVoxel(_ x: Int, _ y: Int, _ z: Int) {
        guard columns.contains(x), bands.contains(y), z >= 0, z <= ring.layers,
            z > 0 || ring.contains(x, y) else { return }
        visit(ring.index(x, y, z))
    }
    while index < queue.count {
        let i = queue[index]
        index += 1
        mass += Double(gas[i].q.x) * Double(weight[i].x)
        if let peers = links[i] { for j in peers { visit(j) } }
        if i >= plane || ring.contains(i % nx, i / nx) {
            let offset = i - plane
            let x = i < plane ? i % nx : ring.x0 + offset % ring.width
            let y = i < plane ? i / nx : ring.y0 + (offset / ring.width) % ring.rows
            let z = i < plane ? 0 : 1 + offset / (ring.width * ring.rows)
            visitVoxel(x - 1, y, z)
            visitVoxel(x + 1, y, z)
            visitVoxel(x, y - 1, z)
            visitVoxel(x, y + 1, z)
            visitVoxel(x, y, z - 1)
            visitVoxel(x, y, z + 1)
            continue
        }
        guard i >= nx, i < plane - nx, i % nx > 0, i % nx < nx - 1 else {
            throw EngineFailure(VentDomain.leak + String(e.steps))
        }
        for j in [i - 1, i + 1, i - nx, i + nx] where !ring.contains(j % nx, j / nx) {
            if abs(j - i) == 1 {
                if max(i, j) % nx == col && rows.contains(i / nx) { continue }
                // A partially lifted lip shares an X face across the solid run.
                if mask[j] > VentDomain.fixedWall && weight[j].z > 0 {
                    visit(j + (j - i) * Int(weight[j].y))
                    continue
                }
            }
            visit(j)
        }
    }
    guard rows.contains(where: { seen[$0 * nx + col - 1] }) else {
        throw EngineFailure(VentDomain.disconnected)
    }
    return mass * e.design.cellVolume * VentDomain.milligramsPerKilogram
}
