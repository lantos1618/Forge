import Foundation

/// Reduced-order diaphragm. Equal-area strips slide axially, connected by
/// transverse springs. SI internally. The driver is a support, not the seal.
struct Elastomer {
    static let n = 17
    var mass = 0.000012
    var stiffness = 42000.0
    var damping = 0.86
    var mu = 0.0, radial = 0.0, compression = 0.0
    var shear: Double { 2 * stiffness }
}
struct SealState {
    var displacement = [Double](repeating: 0, count: Elastomer.n)
    var speed = [Double](repeating: 0, count: Elastomer.n)
    var load = 0.0, friction = 0.0, contact = 0.0
    var travel: Double { displacement[Elastomer.n / 2] }
    var bow: Double { (displacement.max() ?? 0) - (displacement.min() ?? 0) }
    init(position: Double = 0) {
        displacement = Array(repeating: position, count: Elastomer.n)
    }
    func profile(_ p: Part) -> [CGPoint] {
        displacement.indices.map { i in
            let t = Double(i) / Double(Elastomer.n - 1) - 0.5
            let lip = max(0, (abs(t) - 0.31) / 0.19)
            let axis = p.x + p.w - displacement[i] * 1000
            let x = axis - 0.40 + min(p.w * 0.28, p.h * 0.16) * lip
            return CGPoint(x: x, y: p.y + t * p.h * 0.94)
        }
    }
    func pad(_ p: Part) -> CGRect {
        let h = min(3.7, p.h * 0.37)
        return CGRect(
            x: p.x + p.w - travel * 1000 - 0.40, y: p.y - h / 2, width: min(2.55, p.w * 0.45), height: h)
    }
}
extension Engine {
    var actualTravel: Double {
        guard let m = design.membrane else { return fraction }
        let squeeze = design.elastomer.compression
        return clamp((seal.travel - squeeze) / (m.w / 1000 - squeeze))
    }
    // Integrate at each control boundary using the same pressure field as
    // the gas solver. Sample opposite faces at the nominal sealing plane.
    func advanceSeal() {
        guard let m = design.membrane else { return }
        let material = design.elastomer
        let n = Elastomer.n
        let stroke = m.w * 0.001
        let target = fraction * stroke
        let area = m.h * 0.001 * depth
        let x = Int((m.x * 4).rounded())
        let data = cells
        let mask = solid
        var pressure = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let row = Int(floor((m.y + m.h * ((Double(i) + 0.5) / Double(n) - 0.5)) * 4))
            guard x > 0, x < nx, row >= 0, row < ny else { continue }
            let idx = row * nx + x
            guard mask[idx - 1] == 0, mask[idx] == 0 else { continue }
            pressure[i] = Double(data[idx].pressure - data[idx - 1].pressure)
        }
        seal.load = pressure.reduce(0, +) * area / Double(n)
        // Subcycle the stiffest spatial mode. Damping is implicit in velocity.
        let interval = dt * 16
        let count = max(
            1, Int(ceil(interval * sqrt((material.stiffness + 4 * material.shear) / material.mass) / 0.4)))
        let h = interval / Double(count)
        for _ in 0..<count {
            seal.friction = 0
            for i in 0..<n {
                let u = seal.displacement[i]
                let lap = seal.displacement[max(0, i - 1)] + seal.displacement[min(n - 1, i + 1)] - 2 * u
                let t = Double(i) / Double(n - 1) - 0.5
                let support = material.stiffness * (1 - 2.5 * t * t)
                // Compressed seat reacts axially. The driver balances the initial preload.
                let reaction = material.stiffness * max(0, material.compression - u)
                let preload = material.stiffness * material.compression * (1 - fraction)
                let force =
                    support * (target - u) + material.shear * lap + area * pressure[i] + reaction - preload
                // Coulomb impulse at the two lip regions. Stick when the
                // available impulse cancels momentum, otherwise slide.
                let momentum = material.mass * seal.speed[i] + h * force
                let normal = abs(t) >= 0.375 ? material.stiffness * material.radial * Double(n) / 6 : 0
                let limit = h * material.mu * normal
                let impulse = clamp(momentum, -limit, limit)
                seal.friction += abs(impulse) / (h * Double(n))
                seal.speed[i] = (momentum - impulse) / (material.mass + h * material.damping)
            }
            for i in 0..<n {
                let u = seal.displacement[i] + h * seal.speed[i]
                if u <= 0 || u >= stroke { seal.speed[i] = 0 }
                seal.displacement[i] = clamp(u, 0, stroke)
            }
        }
        seal.contact = material.stiffness * max(0, material.compression - seal.travel)
    }
}
