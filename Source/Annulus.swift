import Foundation

private enum VolumeLimit {
    static let middle = "middle", upper = "upper"
    static func capacity(_ requested: Int) -> String {
        "3D grid requires \(requested) stored cells. Limit \(Engine.capacity). Reduce the domain or use a local 3D block."
    }
    static let alignmentTolerance = 1e-6
    static let minimumLayers = 3.0
    static let invalidDepth = "Use an odd number of Z layers with a cell at Z = 0."
    static let alignment = "Align the 3D block to the fluid grid."
    static let extents = "Check 3D block extents."
    static let unsupported = "Whole-volume 3D supports fixed geometry. Use a local 3D block with moving slides."
    static let axis = "The cavity axis must match a revolution."
    static let clearance = "Keep the 3D block clear of walls, moving faces and supply weights."
    static let sectionScale = 4.0
    static let gramsPerKg = 1000.0
    static let pascalsPerBar = 100000.0
}
struct Annulus: Codable {
    let x, length, axis, inner, outer: Double
}

// Cartesian cells. The midplane stays in the XY array. Store positive Z once
// and reflect the normal momentum for the other half of symmetric designs.
struct RingGrid {
    let x0, width, axis, inner, nr, nx, ny, y0, rows, layers: Int
    let ratio: Float
    let whole: Bool
    var mask = [UInt8]()
    var ports: CavityPorts?
    var extra: Int { width * rows * layers }
    var parameters: [SIMD4<UInt32>] {
        [.init(UInt32(x0), UInt32(width), UInt32(y0), UInt32(rows)),
         .init(UInt32(layers), UInt32(inner), ratio.bitPattern, whole ? 1 : 0)]
    }
    init(_ a: Annulus?, spacing: Double, depth: Double, nx: Int, ny: Int) throws {
        self.nx = nx
        self.ny = ny
        whole = a == nil
        ratio = Float(spacing / depth)
        if let a {
            let values = [a.x, a.length, a.axis, a.inner, a.outer].map { $0 / spacing }
            guard values.allSatisfy({ $0 > 0 && $0 <= Double(max(nx, ny)) && abs($0.rounded() - $0) < VolumeLimit.alignmentTolerance })
            else { throw EngineFailure(VolumeLimit.alignment) }
            let v = values.map { Int($0.rounded()) }
            x0 = v[0]; width = v[1]; axis = v[2]; inner = v[3]
            nr = v[4] - inner
            y0 = axis - v[4]; rows = v[4] * 2; layers = v[4]
            guard x0 + width < nx, y0 > 0, y0 + rows < ny, nr > 0, width > 1
            else { throw EngineFailure(VolumeLimit.extents) }
        } else {
            let n = depth / spacing
            guard n >= VolumeLimit.minimumLayers, abs(n.rounded() - n) < VolumeLimit.alignmentTolerance, Int(n.rounded()) % 2 == 1
            else { throw EngineFailure(VolumeLimit.invalidDepth) }
            x0 = 0; width = nx; axis = ny / 2; inner = 0; nr = ny / 2
            y0 = 0; rows = ny; layers = Int(n.rounded()) / 2
        }
        guard nx * ny + extra <= Engine.capacity else {
            throw EngineFailure(VolumeLimit.capacity(nx * ny + extra))
        }
    }
    func index(_ x: Int, _ y: Int, _ z: Int) -> Int {
        z == 0 ? y * nx + x : nx * ny + ((abs(z) - 1) * rows + y - y0) * width + x - x0
    }
    func contains(_ x: Int, _ y: Int) -> Bool {
        x >= x0 && x < x0 + width && y >= y0 && y < y0 + rows &&
            (whole || y < axis - inner || y >= axis + inner)
    }
    mutating func voxelize(_ d: Design, swept: Set<Int>) throws -> [Int] {
        if whole {
            guard d.guides.isEmpty, d.settings.generator == nil else {
                throw EngineFailure(VolumeLimit.unsupported)
            }
        } else {
            guard d.settings.turns?.contains(where: { abs($0.axis / d.scale * VolumeLimit.sectionScale - Double(axis)) < VolumeLimit.alignmentTolerance }) == true
            else { throw EngineFailure(VolumeLimit.axis) }
            for y in y0..<(y0 + rows) {
                for x in x0..<(x0 + width) where contains(x,y) {
                    let i = y * nx + x
                    guard d.wall[i] == 0, !swept.contains(i), !swept.contains(i+1), !swept.contains(i-1),
                          !d.supplyCells.contains(i) else {
                        throw EngineFailure(VolumeLimit.clearance)
                    }
                }
            }
        }
        let solid = TurnSolid(d, parts: d.parts.filter { !$0.moving })
        let fills = d.settings.fills ?? []
        let ambient = d.air!
        var zones = [Int]()
        mask.reserveCapacity(extra)
        for z in 1...layers {
            for y in y0..<(y0 + rows) {
                let py = (Double(y) + 0.5) / VolumeLimit.sectionScale
                for x in x0..<(x0 + width) {
                    let px = (Double(x) + 0.5) / VolumeLimit.sectionScale
                    let r = hypot(Double(y - axis) + 0.5, Double(z))
                    var wall = false
                    if !whole && (r < Double(inner) || r >= Double(inner + nr)) { wall = true }
                    else {
                        for t in solid.tools where px >= t.rect.minX && px <= t.rect.maxX {
                            if t.distance(px, py, Double(z)/VolumeLimit.sectionScale) < 0 { wall = !t.cut }
                        }
                    }
                    mask.append(wall ? 1 : 0)
                    let k = fills.firstIndex { px >= $0.x && py >= $0.y && px < $0.x+$0.width && py < $0.y+$0.height }
                    zones.append(wall ? -1 : k.map { $0 + 1 } ?? ambient)
                }
            }
        }
        if !whole { ports = CavityPorts(self, design: d, solid: solid) }
        return zones
    }
    func prepare(mesh: UnsafeMutablePointer<SIMD4<Float>>) {
        for i in nx*ny..<(nx*ny+extra) { mesh[i].x = 2 * ratio }
        for y in y0..<(y0+rows) {
            for x in x0..<(x0+width) where contains(x,y) {
                let i = index(x,y,0)
                mesh[i].x = ratio
            }
        }
    }
}

extension Cell {
    var speed3: Float { (q.y*q.y + q.z*q.z + s.y*s.y).squareRoot() / q.x }
    var pressure3: Float { pressure - 0.5 * gm1 * s.y * s.y / q.x }
}
extension Engine {
    func layerOffset(_ z: Double) -> Int {
        guard let block = design.ring, block.whole else { return 0 }
        let k = min(block.layers, Int((abs(z) * VolumeLimit.sectionScale).rounded()))
        return k * design.planeCount
    }
    func annularPressure(_ position: String) -> Double {
        guard let a = design.ring, !a.whole else { return 0 }
        var total = 0.0, weight = 0.0
        for r in a.inner..<(a.inner + a.nr) {
            for x in a.x0..<(a.x0+a.width) {
                if position == VolumeLimit.middle {
                    for y in [a.axis-1,a.axis] {
                        let i = a.index(x,y,r)
                        if solid[i] == 0 { total += Double(cells[i].pressure3); weight += 1 }
                    }
                } else {
                    let y = position == VolumeLimit.upper ? a.axis-1-r : a.axis+r
                    total += Double(cells[a.index(x,y,0)].pressure)
                    weight += 1
                }
            }
        }
        return total / max(weight,1) / VolumeLimit.pascalsPerBar
    }
    // Signed flux in kg/s through an X face of the Cartesian block.
    func volumeFlux(_ x: Int, _ y: Int, _ block: RingGrid) -> Double {
        func wave(_ c: Cell) -> Float {
            abs(c.q.y / c.q.x) + ((1+c.gm1)*c.pressure3/c.q.x).squareRoot()
        }
        // The right end of a local block stores Z momentum in s.y.
        // Recompute its current mass flux using the same aperture weights
        // and radial groups as the section side of the Metal interface.
        if let ports = block.ports, x == block.x0 + block.width - 1 {
            let outside = y*nx + x+1
            guard solid[outside] == 0 else { return 0 }
            let r = cells[outside]
            let speed = abs(r.q.y/r.q.x) + ((1+r.gm1)*r.pressure/r.q.x).squareRoot()
            var flow = 0.0
            for entry in ports.sources(block.rows+y-block.y0) {
                let l = cells[Int(entry.x)]
                let twice = l.q.y+r.q.y-max(wave(l),speed)*(r.q.x-l.q.x)
                flow += Double(twice * entry.y) * 0.5
            }
            return flow * design.spacing * design.sectionDepth
        }
        var sum = 0.0
        for z in 0...block.layers {
            let i = block.index(x,y,z)
            if solid[i] != 0 || solid[i+1] != 0 { continue }
            let l = cells[i], r = cells[i+1]
            let twice = l.q.y+r.q.y-max(wave(l),wave(r))*(r.q.x-l.q.x)
            sum += Double(twice) * (z == 0 ? 0.5 : 1)
        }
        return sum * design.spacing * design.spacing
    }

    // Rusanov mass flux through the Y midline. Double for mirrored Z.
    func annularFlow() -> Double {
        guard let a = design.ring, !a.whole else { return 0 }
        func wave(_ c: Cell) -> Float {
            abs(c.q.z / c.q.x) + ((1+c.gm1)*c.pressure3/c.q.x).squareRoot()
        }
        var sum = 0.0
        for z in 1...a.layers {
            for x in a.x0..<(a.x0+a.width) {
                let i = a.index(x,a.axis-1,z), j = i + a.width
                if solid[i] != 0 || solid[j] != 0 { continue }
                let l = cells[i], r = cells[j]
                sum -= Double(l.q.z+r.q.z-max(wave(l),wave(r))*(r.q.x-l.q.x))
            }
        }
        return sum * design.spacing * design.spacing * VolumeLimit.gramsPerKg
    }
}
