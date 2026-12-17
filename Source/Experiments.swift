import Foundation

/// Dedicated native demonstrations. The ram and reactor have uniform states.
/// Only the solenoid drives an opening on the finite-volume mesh.
struct Experiment: Codable {
    let kind: String
    var mass: Double?, stroke: Double?, spring: Double?, damping: Double?, friction: Double?
    var pull: Double?, pulse: Double?, timeConstant: Double?
    var maxStrain: Double?, young: Double?, yieldMPa: Double?, hardening: Double?, damageStart: Double?,
        fracture: Double?, alloy: String?
    var scene: PhysicalScene?
    var heaterWatts: Double?
    var activation: Double?
    var fuel: String?, throatMach: Double?
    var venturi: Bool { kind == "venturi" }
    var viscous: Bool { ["jet", "wake", "mixing"].contains(kind) }
    var indexed: Bool { wave || venturi || viscous }
    var tensile: Bool { kind == "tension" }
    var isRam: Bool { kind == "ram" }
    var reactor: Bool { kind == "combustion" }
    var uniform: Bool { scene != nil || isRam || reactor || tensile || indexed }
    var distance: Double { (stroke ?? 0) * 0.001 }
    func validate(_ d: Design) throws {
        guard d.air == nil, d.flaps.isEmpty, d.membrane == nil, d.spool == nil, case .manual = d.drive else {
            throw EngineFailure("Use experiments in separate designs.")
        }
        if let scene {
            guard kind == "physical", d.parts.isEmpty, d.gases.isEmpty, d.ports.isEmpty else {
                throw EngineFailure("Use the physical scene on its own.")
            }
            try scene.validate(d.signals)
            return
        }
        if diagram {
            guard d.gases.count == 1, d.ports.isEmpty, d.seats.isEmpty, d.wall.allSatisfy({ $0 == 0 }),
                d.signals.isEmpty,
                viscous || wave || (venturi && (0.05...1).contains(throatMach ?? 0))
                    || (reactor && ["methane", "hydrogen"].contains(fuel ?? "")
                        && (1...10000).contains(timeConstant ?? 0))
            else {
                throw EngineFailure(
                    "Choose one standalone flow or chemistry study. Throat Mach must be 0.05–1.")
            }
            return
        }
        if tensile {
            if let power = heaterWatts, !(power > 0 && power.isFinite && alloy == "Aluminium") {
                throw EngineFailure("Use positive heater power on an aluminium specimen.")
            }
            guard d.gases.count == 1, d.ports.isEmpty, d.seats.isEmpty, d.wall.allSatisfy({ $0 == 0 }),
                (1...1e7).contains(young ?? 0), (0.01...1e6).contains(yieldMPa ?? 0),
                (0...1e6).contains(hardening ?? -1), (0.001...0.3).contains(maxStrain ?? 0),
                (0...0.3).contains(damageStart ?? -1), (fracture ?? 0) > damageStart!,
                heaterWatts != nil || (1...10000).contains(timeConstant ?? 0)
            else { throw EngineFailure("Invalid tensile specimen or material curve.") }
            return
        }
        if reactor {
            guard (0...5000).contains(activation ?? 0), (1...10000).contains(timeConstant ?? 0),
                d.gases.count == 1, d.ports.isEmpty, d.seats.isEmpty
            else { throw EngineFailure("Use one isolated constant-volume gas cell.") }
            return
        }
        guard (1...10000).contains(mass ?? 0), (0.1...20).contains(stroke ?? 0),
            (0...10000).contains(spring ?? -1),
            (0...20).contains(damping ?? -1), (0...100).contains(friction ?? -1)
        else { throw EngineFailure("Check actuator mass, travel, friction, spring and damping.") }
        if isRam {
            guard d.gases.count == 2, d.ports.isEmpty, d.seats == [92],
                d.wall.filter({ $0 == 0 }).count == 224 * 56
            else { throw EngineFailure("Use the two-chamber ram on its own.") }
        } else {
            guard kind == "solenoid", d.ports.count == 1, d.ports[0].route == "open", d.links.isEmpty,
                (0...100).contains(pull ?? -1), (1...10000).contains(pulse ?? 0)
            else { throw EngineFailure("A solenoid drives one open-route port.") }
        }
    }
}
extension Engine {
    var coilOn: Bool {
        let t = Double(steps - steps % 16) * dt * 1e6
        return manual > 0 && t >= design.trigger && t < design.trigger + (design.settings.device?.pulse ?? 0)
    }
    func integrateActuator(_ a: Experiment) {
        let h = dt * 16
        let m = a.mass! * 1e-6
        let force =
            a.isRam
            ? (sample.pressure[0] - sample.pressure[1]) * 1e5 * 0.014 * depth : (coilOn ? manual * a.pull! : 0)
        let p = m * velocity + h * (force - a.spring! * lift)
        let friction = a.friction! * h
        velocity = (p - clamp(p, -friction, friction)) / (m + h * a.damping!)
        lift = clamp(lift + h * velocity, 0, a.distance)
        if lift == 0 || lift == a.distance { velocity = 0 }
    }
    func progress(_ a: Experiment) -> Double {
        if a.activation != nil { return materialState.product }
        return 1 - exp(-Double(steps) * dt * 1e6 / a.timeConstant!)
    }
    func uniformState(_ a: Experiment, paint: Bool) {
        if a.scene != nil {
            measurePhysical()
            return
        }
        if a.diagram {
            diagramState(a)
            return
        }
        if a.tensile {
            tensileState(a, paint)
            return
        }
        var state = Sample()
        state.time = Double(steps) * dt
        state.opening = fraction
        var fields = [Cell]()
        for (k, g) in design.gases.enumerated() {
            let initialVolume =
                a.isRam
                ? (k == 0 ? 0.019 : 0.037) * 0.014 * depth
                : Double(design.wall.filter { $0 == 0 }.count) * volume
            let v = a.isRam ? initialVolume + (k == 0 ? lift : -lift) * 0.014 * depth : initialVolume
            let p0 = g.bar * 1e5
            let mass = p0 * initialVolume / (gasR(g.oxygen) * design.temperature)
            let p =
                a.isRam ? p0 * pow(initialVolume / v, 1.4) : p0 * (1 + progress(a) * 100 / design.temperature)
            let rho = mass / v
            state.pressure[k] = p * 1e-5
            state.density[k] = rho
            state.inventory[k] = mass
            state.mass += mass
            state.species += mass * g.oxygen
            state.energy += p * v / 0.4
            if k == 0 { state.taggedMass = mass }
            fields.append(
                Cell(
                    q: .init(Float(rho), 0, 0, Float(p / 0.4)),
                    s: .init(Float(rho * g.oxygen), 0, 0, k == 0 ? Float(rho) : 0)))
        }
        sample = state
        sense()
        if paint {
            let boundary = 23 + lift * 1000
            for i in 0..<count where design.wall[i] == 0 {
                cells[i] = fields[a.isRam && (Double(i % nx) + 0.5) / 4 >= boundary ? 1 : 0]
            }
        }
    }
    func advanceUniform(_ a: Experiment, _ n: Int) {
        var remaining = n
        while remaining > 0 && !breakpoint && failure == nil {
            let stride = min(16 - steps % 16, remaining)
            remaining -= stride
            if let watts = a.heaterWatts {
                materialState.gauge.advance(watts: watts, duration: Double(stride) * timeStep)
                if materialState.gauge.kelvin > 2790 {
                    failure = "Aluminium heat data ends at 2790 K. Vapour is outside this model."
                    return
                }
            }
            if let activation = a.activation {
                for _ in 0..<stride {
                    let T = design.temperature + 100 * materialState.product
                    let rate = exp(activation * (1 / design.temperature - 1 / T)) / a.timeConstant!
                    materialState.product += (1 - materialState.product) * (-expm1(-rate * dt * 1e6))
                }
            }
            steps += stride
            if a.isRam && steps % 16 == 0 { integrateActuator(a) }
            uniformState(a, paint: remaining == 0 || steps % 128 == 0)
            if steps % 16 == 0 {
                recordSample()
            }
        }
    }
    func mechanism() -> [(CGRect, SIMD3<Float>, String, PolygonProfile?)] {
        if design.spatial {
            let palette: [SIMD3<Float>] = [[0.91, 0.57, 0.17], [0.09, 0.60, 0.54], [0.42, 0.47, 0.81]]
            return design.guides.enumerated().flatMap { (k, b) in
                let tint: SIMD3<Float> =
                    b.spec.tint
                    ?? (b.parent != nil
                        ? [0.06, 0.40, 0.37]
                        : palette[(design.guides[...k].filter { $0.parent == nil }.count - 1) % 3])
                return b.posed(slides[k]).parts.map {
                    (
                        $0.bounds.offsetBy(dx: slides[k].x * 1000 / design.scale, dy: 0),
                        tint, $0.id, $0.polygon
                    )
                }
            }
        }
        return legacyMechanism().map { ($0.0, $0.1, $0.2, nil) }
    }
    private func legacyMechanism() -> [(CGRect, SIMD3<Float>, String)] {
        guard let a = design.settings.device, !a.reactor, !a.diagram else { return [] }
        if a.scene != nil { return [] }
        if a.tensile { return specimen() }
        let teal = SIMD3<Float>(0.30, 0.70, 0.64)
        let dark = SIMD3<Float>(0.12, 0.29, 0.32)
        if a.isRam {
            let x = 23 + lift * 1000
            return [
                (.init(x: x - 1.5, y: 7, width: 3, height: 14), teal, "Piston"),
                (.init(x: x - 1, y: 7, width: 0.4, height: 14), dark, "Seal"),
                (.init(x: x + 0.6, y: 7, width: 0.4, height: 14), dark, "Seal"),
                (.init(x: x + 1.5, y: 13, width: 62 - x, height: 2), teal, "Rod"),
            ]
        }
        guard let p = design.ports.first else { return [] }
        let x = Double(p.x) / 4
        let y = (p.y + p.size / 2) / 4
        let base = y - p.size / 4 * fraction
        var parts: [(CGRect, SIMD3<Float>, String)] = [
            (.init(x: x - 1, y: base - 11, width: 2, height: 11), teal, "Plunger"),
            (.init(x: x - 1.4, y: base - 1, width: 2.8, height: 1), dark, "Pad"),
        ]
        for j in 0..<8 {
            for side in [-3.4, 1.2] {
                parts.append(
                    (
                        .init(x: x + side, y: y - 15 + Double(j) * 1.05, width: 2.2, height: 0.8),
                        coilOn ? [1, 0.66, 0.24] : [0.6, 0.36, 0.24], "Coil"
                    ))
            }
        }
        return parts
    }
}
