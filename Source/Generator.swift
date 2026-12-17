import Foundation

struct AirGenerator: Codable {
    let region: String
    let target: Double  // absolute bar
    let rate: Double  // g/s
    let active: Bool
}

struct GeneratorState {
    var target = 0.0, rate = 0.0
    var active = false
    var pendingSteps = 0
    var injected = 0.0  // kg
    var flow = 0.0  // g/s
}

extension Engine {
    func setGenerator(_ active: Bool) {
        guard design.settings.generator != nil, active != generator.active else { return }
        generator.active = active
        generator.flow = 0
        updateReadouts()
        if history.last?.time == sample.time { history[history.count - 1] = sample }
        cache()
    }

    // A distributed, one-way air source in a named fill. Integrate on the
    // same 16-step boundaries as wall motion, independent of UI tick size.
    func refill() {
        guard design.settings.generator != nil else { return }
        let elapsed = Double(generator.pendingSteps) * timeStep
        generator.pendingSteps = 0
        generator.flow = 0
        if elapsed == 0 { return }
        let mask = solid
        let gas = cells
        let weights = mesh
        var capacity = 0.0
        var pressure = 0.0
        for i in design.supplyCells where mask[i] == 0 {
            let v = Double(weights[i].x)
            capacity += v
            pressure += v * Double(gas[i].pressure)
        }
        let ceiling = generator.target * 1e5
        guard capacity > 0, pressure < ceiling * capacity else { return }
        let volume = design.cellVolume
        let demand = generator.rate * 0.001 * elapsed / (capacity * volume)
        let enthalpy = 3.5 * gasR(0.23) * design.temperature
        var mass = 0.0
        for i in design.supplyCells where mask[i] == 0 {
            let a = gas[i]
            let head = ceiling - Double(a.pressure)
            if head <= 0 { continue }
            // Mixing stationary air into moving gas also converts some bulk
            // kinetic energy into heat. Its initial slope bounds the increment.
            let v = Double(a.speed)
            let added = min(demand, head / (Double(a.gm1) * (enthalpy + 0.5 * v * v)))
            let rho = a.q.x + Float(added)
            let dr = rho - a.q.x
            if dr <= 0 { continue }
            gas[i].q.x = rho
            gas[i].q.w += dr * Float(enthalpy)
            gas[i].s.x += dr * 0.23
            mass += Double(dr) * Double(weights[i].x) * volume
        }
        generator.injected += mass
        generator.flow = 1000 * mass / (16 * timeStep)
    }
}

extension Studio {
    func applyControl(_ text: String, remember: Bool = true) {
        editInPlace(text, remember: remember)
    }
    func toggleGenerator() {
        guard live, !changed, e.design.settings.generator != nil else { return }
        branch()
        e.setGenerator(!e.generator.active)
        render()
    }
}
