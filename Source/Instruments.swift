import Foundation

struct ActionControl: Codable {
    var label: String, action: String
    var key: String?, target: Double?
}
struct Gauge: Codable {
    var item: Int?
    var property, title, displayUnit: String?
    var plot: Bool?
    var window: Double?
    var name: String, field: String, region: String?
    var x: Double?, y: Double?, height: Double?
    var threshold: Double?, direction: String?, action: String?
    var unit: String {
        if let displayUnit { return displayUnit }
        switch field {
        case "flux", "lipFlow", "annulusFlow", "refill": return "g/s"
        case "lipOpening": return "mm"
        case "shear": return "µm"
        case "pressure", "annulus": return "bar abs"
        case "temperature", "gaugeK": return "K"
        case "inputJ": return "J"
        case "mass": return "mg"
        case "density": return "kg/m³"
        case "stress": return "MPa"
        case "friction": return "N"
        case "angle": return "°"
        case "lift": return "mm"
        case "time": return "µs"
        default: return "%"
        }
    }
}
extension Design {
    var actions: [ActionControl] { settings.actions ?? [] }
    var signals: [Gauge] { settings.signals ?? [] }
    var highPressure: Bool { gases.contains { $0.bar > 10 } || (settings.generator?.target ?? 0) > 10 }
    func checkPanel() throws {
        guard actions.count <= 12, signals.count <= 16 else {
            throw EngineFailure("Use up to 12 buttons and 16 signals.")
        }
        var keys = Set<String>()
        if settings.generator != nil { keys.insert("g") }
        for b in actions {
            guard ["play", "pause", "toggle", "step", "reset", "mark", "manual", "vectors"].contains(b.action),
                !b.label.isEmpty, b.label.count <= 50
            else { throw EngineFailure("Invalid button action") }
            if let key = b.key {
                guard key.count == 1, key != "m", key != " ", keys.insert(key).inserted else {
                    throw EngineFailure("Use a unique shortcut. M and Space are reserved.")
                }
            }
            if b.action == "manual" {
                guard case .manual = drive, (0...1).contains(b.target ?? -1) else {
                    throw EngineFailure("A manual button needs a manual actuator and a target between 0 and 1.")
                }
            }
        }
        if settings.device?.tensile == true
            && signals.prefix(4).map({ $0.field })
                != (settings.device?.heaterWatts == nil
                    ? ["stress", "strain", "plastic", "damage"] : ["stress", "gaugeK", "liquid", "inputJ"])
        {
            throw EngineFailure("Use the four built-in tensile traces.")
        }
        for id in settings.draggables ?? [] where !flaps.contains(where: { $0.part.id == id }) {
            throw EngineFailure("Unknown draggable hinge " + id)
        }
        for g in signals {
            guard g.name.identifier, ["pause", "mark"].contains(g.action ?? "pause") else {
                throw EngineFailure("Check the measurement name and trigger.")
            }
            let ok: Bool
            switch g.field {
            case "mass", "density", "temperature", "pressure":
                ok = gases.contains { $0.name == g.region } && settings.device?.tensile != true
            case "flux":
                guard let x = g.x, let y = g.y, let height = g.height else {
                    throw EngineFailure("Missing measurement line")
                }
                ok =
                    spatial && x >= 0.25 && x <= width - 0.25 && y >= 0 && height >= 0.25
                    && y + height <= self.height
                    && [x, y, height].allSatisfy { ($0 * 4).rounded() == $0 * 4 }
            case "annulusFlow": ok = ring?.whole == false
            case "annulus": ok = ring?.whole == false && ["upper", "middle", "lower"].contains(g.region ?? "")
            case "refill": ok = settings.generator != nil
            case "lipOpening", "lipFlow": ok = guides.contains { $0.id == g.region && $0.flex != nil }
            case "shear": ok = guides.contains { $0.id == g.region && $0.parent != nil }
            case "angle": ok = flaps.contains { $0.part.id == g.region }
            case "gaugeK", "liquid", "inputJ": ok = settings.device?.heaterWatts != nil
            case "stress", "strain", "plastic", "damage": ok = settings.device?.tensile == true
            case "reactant", "product": ok = settings.device?.reactor == true
            case "friction", "lift": ok = membrane != nil
            case "physical": ok = settings.device?.scene != nil
            case "time", "travel": ok = true
            default: ok = false
            }
            if !ok { throw EngineFailure("No matching region or model for " + g.name) }
        }
    }
}
extension Engine {
    func sense() {
        for (i, g) in design.signals.enumerated() {
            let k = design.gases.firstIndex { $0.name == g.region } ?? 0
            let v: Double
            switch g.field {
            case "flux":
                let col = Int(g.x! * 4) - 1
                let first = Int(g.y! * 4)
                var sum = 0.0
                for y in first..<(first + Int(g.height! * 4)) {
                    let j = y * nx + col
                    if let block = design.ring, block.contains(col,y), col + 1 < nx, (block.contains(col+1,y) || !block.whole) {
                        sum += volumeFlux(col,y,block)
                    } else if solid[j] == 0 && solid[j+1] == 0 {
                        sum += Double(cells[j].s.y) * design.spacing * design.sectionDepth
                    }
                }
                v = sum * 1000
            case "annulusFlow": v = annularFlow()
            case "annulus":
                v = annularPressure(g.region ?? "")
            case "refill": v = generator.flow
            case "lipFlow": v = slides[design.guides.firstIndex { $0.id == g.region }!].lipFlow
            case "lipOpening": v = slides[design.guides.firstIndex { $0.id == g.region }!].inward * 1000
            case "shear": v = slides[design.guides.firstIndex { $0.id == g.region }!].shear * 1e6
            case "mass": v = sample.inventory[k] * 1e6
            case "pressure": v = sample.pressure[k]
            case "temperature":
                v =
                    design.spatial
                    ? sample.temperature[k]
                    : sample.pressure[k] * 1e5 / max(1e-30, sample.density[k] * gasR(design.gases[k].oxygen))
            case "density": v = sample.density[k]
            case "angle": v = sample.angles[design.flaps.firstIndex { $0.part.id == g.region } ?? 0]
            case "friction": v = seal.friction
            case "lift": v = seal.travel * 1000
            case "reactant": v = (1 - fraction) * 100
            case "gaugeK": v = materialState.gauge.kelvin
            case "liquid": v = 100 * materialState.gauge.fraction
            case "inputJ": v = materialState.gauge.joules
            case "physical": v = design.settings.device?.scene?.reading(g, materialState.solids) ?? 0
            case "stress": v = materialState.stress
            case "strain": v = materialState.strain * 100
            case "plastic": v = materialState.plastic * 100
            case "damage": v = materialState.damage * 100
            case "time": v = sample.time * 1e6
            default: v = fraction * 100
            }
            sample.channels[i] = v
        }
    }
    func recordSample() {
        sense()
        if watching, let prev = history.last {
            for (i, g) in design.signals.enumerated() {
                guard let level = g.threshold else { continue }
                let was = prev.channels[i]
                let now = sample.channels[i]
                if g.direction == "below" ? (was >= level && now < level) : (was <= level && now > level) {
                    hits.append((steps, g.name))
                    if g.action == "pause" { breakpoint = true }
                }
            }
        }
        history.append(sample)
        let interval = design.spatial ? 2048 : 128
        if steps % interval == 0 { cache() }
        let maxRows = design.settings.device?.scene == nil ? interval * 2 : 4096
        if history.count > maxRows { history.removeFirst(16) }
    }
}
extension Studio {
    func fireKey(_ key: String) -> Bool {
        if key == "g", e.design.settings.generator != nil {
            toggleGenerator()
            return true
        }
        guard let a = e.design.actions.first(where: { $0.key == key }) else { return false }
        perform(a)
        return true
    }
    func perform(_ button: ActionControl) {
        guard live, !changed else { return }
        switch button.action {
        case "toggle": playing.toggle()
        case "play": playing = true
        case "pause": playing = false
        case "mark": mark()
        case "step": jog(1)
        case "manual": setTarget(button.target ?? 0)
        case "vectors": arrows.toggle()
        case "reset": reset()
        default: break
        }
    }
    func acceptEvents(_ source: Engine) {
        marks.removeAll { $0 < timeRange.lowerBound }
        for (t, _) in source.hits where !marks.contains(t) { marks.append(t) }
        if source.breakpoint {
            playing = false
            message =
                "Paused at " + fmt(Double(source.steps) * source.timeStep * 1e6) + " µs · "
                + (source.hits.last?.1 ?? "Trigger")
        }
        source.hits.removeAll()
        source.breakpoint = false
    }
}
