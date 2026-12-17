import Foundation

// Packed as float4 on Metal. All cell and table indices fit exactly in a Float.
// The first perimeter entries hold gather ranges. Then come direct links for
// every edge voxel, then the same links grouped by destination section cell.
struct CavityPorts {
    private static let cellsPerUnit = 4.0
    private static let centre = 0.5
    private static let mirrored = 2
    let records: [SIMD4<Float>]
    let perimeter: Int
    let rows: Int
    let width: Int

    init(_ block: RingGrid, design: Design, solid: TurnSolid) {
        let h = block.rows, w = block.width
        rows = h
        width = w
        let size = 2 * (h + w)
        perimeter = size
        let count = size * (block.layers + 2)
        var table = [SIMD4<Float>](repeating: .zero, count: count)
        var bins = [[(slot: Int, voxel: Int, copies: Int)]](repeating: [], count: size)
        let x0 = block.x0, y0 = block.y0
        for edge in 0..<size {
            let axial = edge < 2*h
            let col = axial ? (edge < h ? 0 : w-1) : (edge-2*h) % w
            let row = axial ? edge % h : (edge < 2*h+w ? 0 : h-1)
            let x = x0 + col, y = y0 + row
            let xx = axial ? x + (edge < h ? -1 : 1) : x
            let yy = axial ? y : y + (edge < 2*h+w ? -1 : 1)
            let px = (Double(xx) + Self.centre) / Self.cellsPerUnit
            let py = (Double(yy) + Self.centre) / Self.cellsPerUnit
            let tools = solid.tools.filter { px >= $0.rect.minX && px <= $0.rect.maxX }
            for k in 0...block.layers {
                let i = block.index(x,y,k)
                if k == 0 ? !block.contains(x,y) : block.mask[i-design.planeCount] != 0 { continue }
                // The axial continuation of a revolved cavity meets the
                // section at the same radius, never straight through its bore.
                var destination = yy
                var cosine: Float = 1, sine: Float = 0
                if axial {
                    let dy = Double(y - block.axis) + Self.centre
                    let r = hypot(dy, Double(k))
                    destination = block.axis + (dy < 0 ? -1-Int(r) : Int(r))
                    cosine = Float(abs(dy)/r)
                    sine = Float((dy < 0 ? -1.0 : 1.0) * Double(k)/r)
                }
                let planar = destination * block.nx + xx
                guard design.wall[planar] == 0 else { continue }
                // A radial drill or end cap can restrict the 3D side even
                // when the corresponding midplane sample is open.
                var blocked = false
                for tool in tools where tool.distance(px, py, Double(k)/Self.cellsPerUnit) < 0 {
                    blocked = !tool.cut
                }
                if blocked { continue }
                let bucket = edge + destination - yy
                let slot = (k+1)*size + edge
                table[slot] = SIMD4(Float(planar), 0, cosine, sine)
                bins[bucket].append((slot, i, k == 0 ? 1 : Self.mirrored))
            }
        }
        // A shared face has one physical area. Reflect the unused portion
        // on the larger side. Negative Z duplicates mass, never momentum Z.
        for bucket in bins.indices {
            let entries = bins[bucket]
            guard !entries.isEmpty else { continue }
            let copies = entries.reduce(0) { $0 + $1.copies }
            let aperture = min(1, 1 / (Float(copies) * block.ratio))
            let first = table.count
            for link in entries {
                table[link.slot].y = aperture
                let src = table[link.slot]
                table.append(SIMD4(Float(link.voxel), aperture * block.ratio * Float(link.copies), src.z, src.w))
            }
            table[bucket] = SIMD4(Float(first), Float(table.count), 0, 0)
        }
        records = table
    }

    func sources(_ edge: Int) -> ArraySlice<SIMD4<Float>> {
        let span = records[edge]
        return records[Int(span.x)..<Int(span.y)]
    }
}
