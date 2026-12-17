import Foundation

// A dimensionless steady ZND reference. Mass and momentum give p(v).
// Energy including the remaining chemical energy selects the compressed branch.
// Integrate in particle age and tabulate distance behind the front.
struct WavePoint {
    let p: Double, v: Double, progress: Double
    var temperature: Double { p * v }
}
enum ReferenceWave {
    static let gamma = 1.4, heat = 1.0
    static let a = gamma + (gamma * gamma - 1) * heat
    static let d2 = a + sqrt(a * a - gamma * gamma)
    static let speed = sqrt(d2)
    static func state(_ progress: Double) -> WavePoint {
        let v = (gamma * (1 + d2) - (d2 - gamma) * sqrt(max(0, 1 - progress))) / ((gamma + 1) * d2)
        return WavePoint(p: 1 + d2 * (1 - v), v: v, progress: progress)
    }
    static let front = state(0)
    static let fresh = WavePoint(p: 1, v: 1, progress: 0)
    static let table: [(Double, WavePoint)] = {
        var values = [(0.0, front)]
        var x = 0.0
        for i in 1...1200 {
            let point = state(1 - exp(-Double(i) * 0.01))
            x += 0.005 * speed * (point.v + values[i - 1].1.v)
            values.append((x, point))
        }
        return values
    }()
    // The unwrapped diagram has a prescribed fresh sector. There is no
    // simulated injector, engine performance, or feedback from one pass to the next.
    static func sample(_ phase: Double, at position: Double) -> WavePoint {
        let distance = phase - position - floor(phase - position)
        if distance >= 0.67 { return fresh }
        let x = distance / 0.67 * table.last!.0
        var lo = 0
        var hi = table.count - 1
        while hi - lo > 1 {
            let mid = (hi + lo) / 2
            if table[mid].0 > x { hi = mid } else { lo = mid }
        }
        let f = (x - table[lo].0) / (table[hi].0 - table[lo].0)
        return state(table[lo].1.progress * (1 - f) + table[hi].1.progress * f)
    }
    static func check() throws {
        let h = gamma / (gamma - 1)
        for (x, q) in table {
            let energy = h * q.temperature + 0.5 * d2 * q.v * q.v + heat * (1 - q.progress)
            guard x.isFinite, abs(energy - (h + 0.5 * d2 + heat)) < 1e-9, abs(q.p + d2 * q.v - (1 + d2)) < 1e-10
            else {
                throw EngineFailure("Wave balance failed")
            }
        }
        let end = state(1)
        guard abs(d2 * end.v * end.v - gamma * end.temperature) < 1e-10 else {
            throw EngineFailure("CJ condition")
        }
    }
}
extension Experiment {
    var wave: Bool { kind == "wave" }
    var diagram: Bool { indexed || fuel != nil }
    var plotNames: [String]? {

        if heaterWatts != nil { return ["Stress", "Temp", "Liquid", "Heat"] }
        if tensile { return ["Stress", "Strain", "Plastic", "Damage"] }
        if venturi { return ["Gas", "Fixed ρ", "Pressure", "Density"] }
        if viscous { return ["Speed", "Axial", "Cross", "Curl"] }
        if wave { return ["Pressure", "Density", "Temp", "Progress"] }
        if fuel != nil {
            return fuel == "methane" ? ["CH₄", "O₂", "CO₂", "H₂O"] : ["H₂", "O₂", "H₂O", "Extent"]
        }
        return nil
    }
    var chartUnits: [String] {

        if heaterWatts != nil { return ["MPa", "K", "%", "J"] }
        if tensile { return ["MPa", "%", "%", "%"] }
        if venturi { return ["u / uᵢ", "u / uᵢ", "p / pᵢ", "ρ / ρᵢ"] }
        if viscous { return ["lu / step", "lu / step", "lu / step", "1 / step"] }
        if wave { return ["p / p₀", "ρ / ρ₀", "T / T₀", "%"] }
        return ["mass %", "mass %", "mass %", fuel == "methane" ? "mass %" : "%"]
    }
}
extension Engine {
    var phase: Double { Double(steps % 4096) / 4096 }
    func diagramState(_ a: Experiment) {
        sample = Sample()
        sample.time = Double(steps) * dt
        if a.viscous {
            let q = latticeValue(FlowGrid.probe(a))
            sample.channels[0] = Double(hypot(q.x, q.y))
            sample.channels[1] = Double(q.x)
            sample.channels[2] = Double(q.y)
            sample.channels[3] = Double(q.z)
        } else if a.venturi {
            let q = Venturi(a.throatMach!).at(phase)
            sample.opening = phase
            sample.channels[0] = q.speed
            sample.channels[1] = q.fixed
            sample.channels[2] = q.pressure
            sample.channels[3] = q.density
        } else if a.wave {
            let sensor = ReferenceWave.sample(phase, at: 0.35)
            sample.opening = phase
            sample.channels[0] = sensor.p
            sample.channels[1] = 1 / sensor.v
            sample.channels[2] = sensor.temperature
            sample.channels[3] = 100 * sensor.progress
        } else {
            // Integer atomic weights for the two closed, normalized inventories.
            let f = progress(a)
            sample.opening = f
            let methane = a.fuel == "methane"
            let initial = methane ? 0.2 : 1.0 / 9
            sample.channels[0] = 100 * initial * (1 - f)
            sample.channels[1] = 100 * (1 - initial) * (1 - f)
            sample.channels[2] = 100 * (methane ? 0.55 : 1) * f
            sample.channels[3] = 100 * (methane ? 0.45 : 1) * f
        }
    }
}
