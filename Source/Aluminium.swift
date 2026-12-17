import Foundation

// Lumped, insulated 32 × 5 × 10 mm gauge. Enthalpy uses the NIST WebBook
// Shomate curves for aluminium, both on the solid 298.15 K reference.
struct AluminiumGauge {
    static let mass = 2700.0 * 0.032 * 0.005 * 0.010
    static let melt = 933.45
    static let molarMass = 0.0269815386
    static func solid(_ T: Double) -> Double {
        let t = T / 1000
        return 28.08920 * t - 5.414849 * t * t / 2 + 8.560423 * t * t * t / 3 + 3.427370 * t * t * t * t / 4
            + 0.277375 / t - 9.147187
    }
    static let base = solid(298.15)
    static let onset = solid(melt)
    // Higher-order liquid terms give less than 0.001 J/mol here.
    static let liquid = 31.75104 * melt / 1000 - 0.945684
    var joules = 0.0
    var kelvin = 298.15
    var fraction = 0.0
    var enabled = true
    mutating func advance(watts: Double, duration: Double, mass: Double = Self.mass, initial: Double = 298.15) {
        guard enabled else { return }
        joules += watts * duration
        let h = Self.solid(initial) + joules * Self.molarMass / (1000 * mass)
        if h < Self.onset {
            var lo = 298.15
            var hi = Self.melt
            for _ in 0..<28 {
                let t = 0.5 * (lo + hi)
                if Self.solid(t) < h { lo = t } else { hi = t }
            }
            kelvin = (lo + hi) / 2
        } else {
            fraction = clamp((h - Self.onset) / (Self.liquid - Self.onset))
            kelvin = Self.melt + max(0, h - Self.liquid) * 1000 / 31.75104
        }
    }
}
