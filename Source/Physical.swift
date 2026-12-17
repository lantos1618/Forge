import Foundation
import simd

struct PhysicalBody: Codable {
    struct Cut: Codable {
        let shape: String
        let w, h: Double
        var area: Double { shape == "circle" ? .pi * w * w / 4 : w * h }
        var polar: Double { area * (shape == "circle" ? w * w / 8 : (w * w + h * h) / 12) }
    }
    let id, shape, material: String
    let x, y, w, h, depth, inner, density, mu, staticMu, bounce, power, ax, ay: Double
    let hole: Cut?
    let parent: Int
    let fixed, drag: Bool
    var round: Bool { shape == "circle" }
    var turned: Bool { shape == "turned" }
    var radius: Double { round ? w / 2 : 0 }
    var outer: Cut { .init(shape: shape, w: w, h: h) }
    var volume: Double {
        if turned { return .pi * (w * w / 4 - inner * inner) * h }
        return (outer.area - (hole?.area ?? 0)) * depth
    }
    var mass: Double { volume * density * 1e-9 }
    var inertia: Double {
        if turned { return mass * (3 * (w * w / 4 + inner * inner) + h * h) / 12 * 1e-6 }
        return (outer.polar - (hole?.polar ?? 0)) * depth * density * 1e-15
    }
    var half: SIMD2<Double> { .init(w / 2, h / 2) }
    var anchor: SIMD2<Double> { .init(ax, ay) }
}

struct PhysicalState {
    var center: SIMD2<Double>
    var velocity = SIMD2<Double>.zero
    var theta = 0.0, omega = 0.0
    var heat = AluminiumGauge()
}

struct PhysicalScene: Codable {
    let bodies: [PhysicalBody]
    let temperature, pressure, gravity: Double
    let mechanics, contact: Bool
    func validate(_ signals: [Gauge]) throws {
        guard (1...64).contains(bodies.count), (298.15...AluminiumGauge.melt).contains(temperature),
            pressure > 0, abs(gravity) <= 100, !signals.isEmpty
        else {
            throw EngineFailure("Use 1–64 bodies, a starting temperature of 298.15–933.45 K and valid gravity.")
        }
        for (i, b) in bodies.enumerated() {
            guard b.parent >= -1 && b.parent < i, b.parent < 0 || bodies[b.parent].parent < 0,
                b.id.identifier, [b.x, b.y, b.ax, b.ay, b.w, b.h, b.depth].allSatisfy({ abs($0) < 1e7 }),
                b.mass.isFinite, b.mass > 0, b.inertia.isFinite, b.inertia > 0,
                b.w > 0 && b.h > 0 && b.depth > 0, b.power >= 0
            else { throw EngineFailure("Invalid geometry or mass for " + b.id) }
            if let cut = b.hole, b.round && cut.shape != "circle" && hypot(cut.w, cut.h) >= b.w {
                throw EngineFailure("Cut corners must lie inside " + b.id)
            }
        }
        for g in signals {
            guard g.field == "physical", bodies.indices.contains(g.item ?? -1), g.property != nil,
                g.title?.isEmpty == false, g.displayUnit != nil
            else { throw EngineFailure("Invalid physical reading") }
        }
    }
    var initial: [PhysicalState] {
        var result = [PhysicalState]()
        for b in bodies {
            var state = PhysicalState(
                center: b.parent < 0 ? .init(b.x, b.y) : result[b.parent].center + b.anchor)
            state.heat.kelvin = temperature
            result.append(state)
        }
        return result
    }
    func root(_ i: Int) -> Int { bodies[i].parent < 0 ? i : bodies[i].parent }
    func placeAxles(_ states: inout [PhysicalState]) {
        for (i, b) in bodies.enumerated() where b.parent >= 0 {
            let p = states[b.parent]
            states[i].center = p.center + b.anchor
            states[i].velocity = p.velocity
        }
    }
    // Contact normals point from B to A. Profiles translate in XY. Disks can
    // spin about Z. The contact envelope excludes internal cut surfaces.
    private func overlap(_ a: PhysicalBody, _ b: PhysicalBody, _ d: SIMD2<Double>) -> (SIMD2<Double>, Double)? {
        let reach = a.half + b.half - SIMD2<Double>(abs(d.x), abs(d.y))
        guard reach.x > 0 && reach.y > 0 else { return nil }
        if !a.round && !b.round {
            return reach.x < reach.y
                ? (.init(d.x < 0 ? -1 : 1, 0), reach.x) : (.init(0, d.y < 0 ? -1 : 1), reach.y)
        }
        let rect = a.round ? (b.round ? SIMD2<Double>.zero : b.half) : a.half
        let delta = d - simd_clamp(d, -rect, rect)
        let dist = simd_length(delta)
        if dist == 0 {
            return reach.x < reach.y
                ? (.init(d.x < 0 ? -1 : 1, 0), reach.x) : (.init(0, d.y < 0 ? -1 : 1), reach.y)
        }
        let gap = a.radius + b.radius - dist
        return gap > 0 ? (delta / dist, gap) : nil
    }
    func integrate(_ state: inout [PhysicalState], dt: Double, held: Int?, reverse: Bool) {
        var mass = bodies.map(\.mass)
        for b in bodies where b.parent >= 0 { mass[b.parent] += b.mass }
        for (i, b) in bodies.enumerated() {
            if b.power > 0 {
                state[i].heat.advance(watts: b.power, duration: dt, mass: b.mass, initial: temperature)
            }
            if mechanics && !b.fixed && b.parent < 0 && held != i {
                state[i].velocity.y -= gravity * 1000 * dt
                state[i].center += state[i].velocity * dt
            }
            if mechanics { state[i].theta += state[i].omega * dt }
        }
        placeAxles(&state)
        guard mechanics && contact else { return }
        // Alternate sequential impulse order so a shared axle load cannot
        // starve one of two co-planar contacts of friction on every step.
        for _ in 0..<4 {
            for k in bodies.indices {
                let i = reverse ? bodies.count - 1 - k : k
                let a = bodies[i]
                let u = root(i)
                for l in 0..<i {
                    let j = reverse ? i - 1 - l : l
                    let b = bodies[j]
                    let v = root(j)
                    if u == v { continue }
                    let imA = bodies[u].fixed || held == u ? 0 : 1 / mass[u]
                    let imB = bodies[v].fixed || held == v ? 0 : 1 / mass[v]
                    let inv = imA + imB
                    guard inv > 0, let (n, penetration) = overlap(a, b, state[i].center - state[j].center)
                    else { continue }
                    let correction = n * (penetration / inv)
                    state[u].center += correction * imA
                    state[v].center -= correction * imB
                    let relative = state[u].velocity - state[v].velocity
                    let normal = max(0, -simd_dot(relative, n)) * (1 + min(a.bounce, b.bounce)) / inv
                    let tangent = SIMD2<Double>(-n.y, n.x)
                    let slip =
                        simd_dot(relative, tangent) - a.radius * state[i].omega - b.radius * state[j].omega
                    // The solver uses mm and kg. Convert the SI polar moment to kg mm².
                    let spinA = a.fixed ? 0 : a.radius / (a.inertia * 1e6)
                    let spinB = b.fixed ? 0 : b.radius / (b.inertia * 1e6)
                    let stop = -slip / (inv + a.radius * spinA + b.radius * spinB)
                    let friction =
                        abs(stop) <= normal * sqrt(a.staticMu * b.staticMu)
                        ? stop : (stop < 0 ? -1.0 : 1.0) * normal * sqrt(a.mu * b.mu)
                    let impulse = n * normal + tangent * friction
                    state[u].velocity += impulse * imA
                    state[v].velocity -= impulse * imB
                    state[i].omega -= spinA * friction
                    state[j].omega -= spinB * friction
                    placeAxles(&state)
                }
            }
        }
    }
    func reading(_ g: Gauge, _ states: [PhysicalState]) -> Double {
        guard let i = g.item, states.indices.contains(i) else { return 0 }
        let b = bodies[i]
        let a = states[i]
        switch g.property {
        case "mass": return b.mass * (g.displayUnit == "g" ? 1000 : g.displayUnit == "mg" ? 1e6 : 1)
        case "volume": return b.volume
        case "inertia": return b.inertia
        case "height": return a.center.y * (g.displayUnit == "m" ? 0.001 : 1)
        case "temperature": return a.heat.kelvin
        case "liquidFraction": return a.heat.fraction * 100
        default: return 0
        }
    }
}

extension Engine {
    func measurePhysical() {
        sample = Sample()
        sample.time = Double(steps) * timeStep
        sense()
    }
    func advancePhysical(_ scene: PhysicalScene, _ count: Int) {
        for _ in 0..<count {
            scene.integrate(
                &materialState.solids, dt: timeStep, held: materialState.held, reverse: steps % 2 == 1)
            steps += 1
            if materialState.solids.contains(where: {
                $0.heat.kelvin > 2790 || !$0.center.x.isFinite || !$0.center.y.isFinite
            }) {
                failure = "Body left the finite state or aluminium temperature range (2790 K)."
                return
            }
            if steps % 16 == 0 {
                measurePhysical()
                recordSample()
                if breakpoint { break }
            }
        }
        measurePhysical()
    }
}
