import Foundation

// Pressure and velocity are sampled from the accepted state. These cuts
// integrate rho*v_n on each side of a turn. They are instantaneous estimates,
// independent of the time-averaged inventory change inside the cylinder.
struct SeatFlow {
    private static let gramsPerKg = 1_000.0
    let upper, lower, ramPeak: Double
    init?(_ e: Engine) {
        guard let a = e.design.ring, !a.whole, e.headRegion != nil else { return nil }
        let pitchArea = e.design.spacing * e.design.sectionDepth * Self.gramsPerKg
        let mask = e.solid, gas = e.cells
        let w = e.nx
        func inward(_ side: Int) -> Double? {
            // Find the solid separating the annulus and the central bore.
            // Follow that wall upstream to the first open pair of cells.
            var y = side < 0 ? a.axis - 1 : a.axis
            while abs(y - a.axis) <= a.inner && mask[y*w+a.x0] == 0 { y += side }
            guard abs(y - a.axis) <= a.inner, mask[y*w+a.x0] == 1 else { return nil }
            var x = a.x0
            while x > 0 && mask[y*w+x] == 1 { x -= 1 }
            var flux = 0.0
            while x > 0 {
                let i = y*w + x, j = i - side*w
                if mask[i] != 0 || mask[j] != 0 { break }
                flux += 0.5 * Double(gas[i].q.z + gas[j].q.z)
                x -= 1
            }
            return -Double(side) * flux * pitchArea
        }
        guard let u = inward(-1), let l = inward(1) else { return nil }
        upper = u
        lower = l
        ramPeak = Double(e.sample.speeds.z)
    }
}

enum CavityTest {
    private static let missing = "Missing off-plane cavity link"
    private static let failed = "Off-plane tag must reach the correct side without bypassing the seat"
    private static let loss = "Mirrored cavity interface lost tracer mass"
    private static let tagFraction: Float = 0.25
    private static let tolerance = 1e-5
    private static let result = "PASS · both off-plane pulses reached their radial sections, tracer conserved"

    // Put a tagged gas sample in a voxel whose XY projection lies over the
    // bore. One gas step can only deliver that tag to a face neighbour.
    static func verify(_ e: Engine) throws {
        guard let b = e.design.ring, let map = b.ports else { throw EngineFailure(missing) }
        defer { e.reset() }
        for sign in [-1,1] {
            e.reset()
            let y = sign < 0 ? b.axis-1 : b.axis
            let k = b.inner + b.nr / 2
            let source = b.index(b.x0,y,k)
            let row = b.axis + (sign < 0 ? -k-1 : k)
            let dest = row*b.nx + b.x0-1
            let wrong = y*b.nx + b.x0-1
            guard e.solid[source] == 0, e.solid[dest] == 0, e.solid[wrong] == 0,
                  !b.contains(b.x0,y), map.sources(row-b.y0).contains(where: { Int($0.x) == source })
            else { throw EngineFailure(missing) }
            for i in 0..<e.count { e.cells[i].s.w = 0 }
            e.cells[source].s.w = e.cells[source].q.x * tagFraction
            let initial = Double(e.cells[source].s.w * e.mesh[source].x)
            e.advance(1)
            guard e.failure == nil, e.cells[dest].s.w > 0, e.cells[wrong].s.w == 0
            else { throw EngineFailure(failed) }
            var total = 0.0
            for i in 0..<e.count where e.solid[i] == 0 {
                total += Double(e.cells[i].s.w * e.mesh[i].x)
            }
            guard abs(total-initial) < tolerance * initial else { throw EngineFailure(loss) }
        }
        print(result)
    }
}
