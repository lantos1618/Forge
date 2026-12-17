import Foundation

struct SolidState {
    var strain = 0.0, plastic = 0.0, damage = 0.0, stress = 0.0
    var solids = [PhysicalState]()
    var held: Int?
    var gauge = AluminiumGauge()
    var product = 0.0
    var target: Double?
}
extension Engine {
    // Imposed engineering strain, automatic ramp or held grip. Uniaxial elastic-plastic return
    // with linear isotropic hardening, then a prescribed post-yield damage law.
    func tensileState(_ a: Experiment, _ paint: Bool) {
        let f = a.timeConstant.map { clamp(Double(steps) * dt * 1e6 / $0) } ?? 0
        let target = materialState.target
        let strain = max(materialState.plastic, target ?? (a.heaterWatts == nil ? f * a.maxStrain! : 0))
        let plastic = max(materialState.plastic, (a.young! * strain - a.yieldMPa!) / (a.young! + a.hardening!))
        let damage = clamp((plastic - a.damageStart!) / (a.fracture! - a.damageStart!))
        let stress = (1 - damage) * a.young! * (strain - plastic)
        materialState.strain = strain
        materialState.plastic = plastic
        materialState.damage = damage
        materialState.stress = stress * (1 - materialState.gauge.fraction)
        sample = Sample()
        sample.time = Double(steps) * timeStep
        sample.opening = strain / a.maxStrain!
        sense()
    }
    func specimen() -> [(CGRect, SIMD3<Float>, String)] {
        let state = materialState
        let t = Float(state.damage)
        var surface: SIMD3<Float> = [0.29 + 0.60 * t, 0.58 - 0.30 * t, 0.77 - 0.59 * t]
        let end = 48 + 32 * state.strain
        let grip: SIMD3<Float> = [0.26, 0.32, 0.39]
        var shapes: [(CGRect, SIMD3<Float>, String)] = [
            (.init(x: 4, y: 6, width: 8, height: 16), grip, "Fixed grip"),
            (.init(x: 12, y: 9, width: 4, height: 10), surface, "Left shoulder"),
            (.init(x: end, y: 9, width: 4, height: 10), surface, "Right shoulder"),
            (.init(x: end + 4, y: 6, width: 2, height: 16), grip, "Moving grip"),
        ]
        let half = (end - 16) / 2
        let h = 5 / sqrt(1 + state.strain)
        let length = state.damage >= 1 ? half - 0.8 : half
        if design.settings.device?.heaterWatts != nil {
            let hot = Float(clamp((state.gauge.kelvin - 298.15) / (AluminiumGauge.melt - 298.15)))
            let glow = SIMD3<Float>(1, 0.43 + 0.43 * Float(state.gauge.fraction), 0.18)
            surface = surface * (1 - hot) + glow * hot
        }
        for x in [16.0, end - length] {
            shapes.append((.init(x: x, y: 14 - h / 2, width: length, height: h), surface, "Gauge section"))
        }
        return shapes
    }
}

extension Studio {
    func grip(_ strain: Double) {
        guard let a = e.design.settings.device, a.tensile, !changed, live else { return }
        playing = false
        branch()
        e.materialState.target = clamp(strain, e.materialState.plastic, a.maxStrain!)
        if a.heaterWatts != nil {
            e.tensileState(a, true)
            if e.history.last?.time == e.sample.time { e.history[e.history.count - 1] = e.sample }
            render()
        } else {
            run(16)
        }
        e.cache()
    }
}
