import Foundation

// Speeds are projected onto the displayed plane and measured in m/s.
// Screen distances are in points independently of model scale and zoom.
private enum ArrowStyle {
    static let traceName = "Streamlines"
    static let boostName = "Emphasize slow flow"
    static let weakKnee = 0.015625
    static let traceStepCells = 0.45, traceStepPoints = 3.0, traceSpan = 50.0
    static let traceLimit = 44, seedStride = 2
    static let traceWidth = 0.85, traceSeparation = 4.5
    static let minimumSpeed = 0.01
    static let kneeSpeed = 0.25
    static let minimumReference = 1.0
    static let faint = 0.24, strong = 0.95
    static let shortest = 4.5, longest = 16.0, minimumVisible = 3.0
    static let spacingFraction = 0.82
    static let overviewSpacing = 20.0, detailSpacing = 12.0
    static let overviewPitch = 1.0, detailPitch = 5.0
    static let headLength = 3.6, headFraction = 0.38, headAspect = 0.58
    static let fallbackOffset = 0.30
}

struct VelocityScale {
    static let boostName = ArrowStyle.boostName
    static let traceName = ArrowStyle.traceName, traceWidth = ArrowStyle.traceWidth
    static let shades = 8
    static let stroke = 1.05
    static let ink = 0x142735
    private let range, knee: Double

    init(peak: Double, emphasize: Bool = false) {
        knee = emphasize ? ArrowStyle.weakKnee : ArrowStyle.kneeSpeed
        range = asinh(max(ArrowStyle.minimumReference, peak) / knee)
    }

    func magnitude(_ speed: Double) -> Double? {
        guard speed.isFinite, speed >= ArrowStyle.minimumSpeed else { return nil }
        return min(1, asinh(speed / knee) / range)
    }

    static func opacity(_ strength: Double) -> Double {
        ArrowStyle.faint + (ArrowStyle.strong - ArrowStyle.faint) * strength
    }

    static func length(_ strength: Double, spacing: Double) -> Double {
        let cap = min(ArrowStyle.longest, spacing * ArrowStyle.spacingFraction)
        return min(cap, ArrowStyle.shortest + (cap - ArrowStyle.shortest) * strength)
    }
}

struct VelocityArrow {
    let cell: Int
    let direction: SIMD2<Double>  // grid coordinates, Y down
    let length, strength: Double
    var head: Double { min(ArrowStyle.headLength, length * ArrowStyle.headFraction) }
    var wing: Double { head * ArrowStyle.headAspect }
    var shade: Int { Int((strength * Double(VelocityScale.shades - 1)).rounded()) }
}

// Shared sampling lattice anchored in cell space, so panning cannot change
// which gas cells are represented. Both renderers consume the same snapshot.
private final class StreamlineSpacing {
    var owners: [SIMD2<Int>:Int] = [:]
    func claim(_ point: SIMD2<Double>, _ owner: Int, _ pitch: Double) -> Bool {
        let bin = point * (pitch / ArrowStyle.traceSeparation)
        let key = SIMD2(Int(bin.x), Int(bin.y))
        if let other = owners[key] { return owner == other }
        owners[key] = owner
        return true
    }
}

struct VelocityGrid {
    private let claimed = StreamlineSpacing()
    let width, height, strideSize: Int
    private let pitch: Double
    private let scale: VelocityScale
    private let cells: UnsafePointer<Cell>
    private let mask: UnsafePointer<UInt8>

    init(_ e: Engine, layer: Int, pointsPerCell: Double, emphasize: Bool) {
        width = e.nx
        height = e.ny
        cells = UnsafePointer(e.cells.advanced(by: layer))
        mask = UnsafePointer(e.solid.advanced(by: layer))
        pitch = pointsPerCell
        scale = VelocityScale(peak: Double(e.sample.speeds.x), emphasize: emphasize)
        let detail = clamp((pointsPerCell - ArrowStyle.overviewPitch) /
                           (ArrowStyle.detailPitch - ArrowStyle.overviewPitch))
        let spacing = ArrowStyle.overviewSpacing + detail * (ArrowStyle.detailSpacing - ArrowStyle.overviewSpacing)
        strideSize = max(1, Int((spacing / pointsPerCell).rounded()))
    }

    func samples(from lo: Double, to hi: Double, count: Int) -> StrideTo<Int> {
        let start = max(0, Int(lo) / strideSize - 1) * strideSize + strideSize / 2
        return stride(from: start, to: min(count, Int(hi) + strideSize + 1), by: strideSize)
    }

    func arrow(_ x: Int, _ y: Int) -> VelocityArrow? {
        func sample(_ col: Int, _ row: Int) -> VelocityArrow? {
            guard col >= 0, col < width, row >= 0, row < height else { return nil }
            let i = row * width + col
            guard mask[i] == 0 else { return nil }
            let c = cells[i]
            let speed = Double(c.speed)
            guard let strength = scale.magnitude(speed) else { return nil }
            let dir = SIMD2(Double(c.q.y), Double(c.q.z)) / (Double(c.q.x) * speed)
            let desired = VelocityScale.length(strength, spacing: Double(strideSize) * pitch)
            let length = vectorSpan(col, row, dir.x, dir.y, desired / pitch, mask, width, height) * pitch
            guard length >= ArrowStyle.minimumVisible else { return nil }
            return VelocityArrow(cell: i, direction: dir, length: length, strength: strength)
        }
        if strideSize == 1 || mask[y * width + x] == 0 { return sample(x, y) }
        // A narrow channel can lie between sample centres. Look within this
        // tile only and draw at the actual fluid cell, never over the wall.
        let offset = max(1, Int((Double(strideSize) * ArrowStyle.fallbackOffset).rounded()))
        let positive = min(offset, (strideSize - 1) / 2)
        if let arrow = sample(x - offset, y) ?? sample(x, y - offset) { return arrow }
        guard positive > 0 else { return nil }
        return sample(x + positive, y) ?? sample(x, y + positive)
    }
}

// Integrate the instantaneous, projected velocity in cell coordinates.
// This is a streamline of one accepted state, never a particle history.
extension VelocityGrid {
    func seed(_ x: Int, _ y: Int) -> Bool {
        (x / strideSize).isMultiple(of: ArrowStyle.seedStride) &&
        (y / strideSize).isMultiple(of: ArrowStyle.seedStride)
    }

    private func open(_ x: Int, _ y: Int) -> Bool {
        x >= 0 && x < width && y >= 0 && y < height && mask[y * width + x] == 0
    }
    // Two samples are less than half a cell apart. On a diagonal crossing
    // check both orthogonal neighbours so a tip cannot pass a closed corner.
    private func clear(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool {
        let x = Int(floor(a.x)), y = Int(floor(a.y))
        let u = Int(floor(b.x)), v = Int(floor(b.y))
        return open(u,v) && ((u == x || v == y) || (open(u,y) && open(x,v)))
    }

    private func direction(_ p: SIMD2<Double>) -> SIMD2<Double>? {
        let x = Int(p.x), y = Int(p.y)
        let fx = p.x - Double(x) - 0.5, fy = p.y - Double(y) - 0.5
        let u = x + (fx < 0 ? -1 : 1), v = y + (fy < 0 ? -1 : 1)
        func sample(_ col: Int, _ row: Int) -> SIMD2<Double> {
            let c = cells[row*width + col]
            return SIMD2(Double(c.q.y),Double(c.q.z)) / Double(c.q.x)
        }
        let central = sample(x,y)
        let px = open(u,y), py = open(x,v)
        let horizontal = px ? sample(u,y) : central
        let vertical = py ? sample(x,v) : central
        let corner = px && py && open(u,v) ? sample(u,v) : central
        let a = central + (horizontal - central) * abs(fx)
        let b = vertical + (corner - vertical) * abs(fx)
        let d = a + (b - a) * abs(fy)
        let length = (d.x*d.x + d.y*d.y).squareRoot()
        return length.isFinite && length >= ArrowStyle.minimumSpeed ? d / length : nil
    }

    func trace(_ arrow: VelocityArrow, segment: (SIMD2<Double>, SIMD2<Double>, Int) -> Void) {
        let start = SIMD2(Double(arrow.cell % width), Double(arrow.cell / width)) + SIMD2(repeating: 0.5)
        guard claimed.claim(start, arrow.cell, pitch) else { return }
        let step = min(ArrowStyle.traceStepCells, ArrowStyle.traceStepPoints / pitch)
        let count = min(ArrowStyle.traceLimit, Int(ceil(ArrowStyle.traceSpan / (step * pitch))))
        for sign in [-1.0, 1.0] {
            let h = sign * step
            var p = start
            for _ in 0..<count {
                guard let d = direction(p) else { break }
                let mid = p + d * (0.5*h)
                guard clear(p, mid), let tangent = direction(mid),
                      tangent.x*d.x + tangent.y*d.y > 0 else { break }
                let q = p + tangent*h
                guard clear(p,q), claimed.claim(q, arrow.cell, pitch) else { break }
                segment(p,q,Int(p.y)*width + Int(p.x))
                p = q
            }
        }
    }
}
