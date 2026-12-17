import Foundation

// A single immutable ordering per design. List complex cells first, followed by
// ordinary four-neighbour stencils and merged air tiles. All passes read the same source and write
// disjoint destinations. Only the coupled pass can accumulate wall impulses.
struct GasPartition {
    private static let distanceShift = 20
    private static let minimumCells = 100_000
    static let cellsPerUnit = 4.0
    let indices: [UInt32]
    let coarseMask: [Bool]
    let coupledCount: Int
    let regularCount: Int, tileSide: Int
    var tileStart: Int { coupledCount + regularCount }
    var tileCount: Int { indices.count - tileStart }
    var tileKeys: ArraySlice<UInt32> { indices[tileStart...] }
    var tileParams: UInt32 { UInt32(tileStart | (tileSide << AirGrid.faceShift)) }

    // Gas remapped after a drag may no longer be uniform across a new tile.
    // Restrict conserved quantities once before the next GPU pass.
    func restrictAir(_ cells: UnsafeMutablePointer<Cell>, columns w: Int) {
        for key in tileKeys {
            let base = Int(key) & AirGrid.cellMask
            var q = SIMD4<Double>.zero, s = SIMD4<Double>.zero
            for y in 0..<tileSide {
                for x in 0..<tileSide {
                    let c = cells[base + y*w + x]
                    q += SIMD4<Double>(c.q)
                    s += SIMD4<Double>(c.s)
                }
            }
            let area = Double(tileSide * tileSide)
            s.y = 0
            let avg = Cell(q: SIMD4<Float>(q / area), s: SIMD4<Float>(s / area))
            for y in 0..<tileSide {
                for x in 0..<tileSide { cells[base + y*w + x] = avg }
            }
        }
    }

    init?(_ d: Design, swept: Set<Int>) {
        tileSide = d.settings.freeAirLOD ?? AirGrid.fine
        guard d.planeCount >= Self.minimumCells || tileSide > AirGrid.fine, d.ring?.whole != true else { return nil }
        let w = d.nx, h = d.ny
        var special = d.wall
        // Cover every possible pose, including subcell offsets and bending lips.
        for i in swept { special[i] = 1 }
        if let block = d.ring {
            for y in block.y0..<(block.y0 + block.rows) {
                for x in block.x0..<(block.x0 + block.width) { special[y*w+x] = 1 }
            }
        }
        // Only transitions between tank and tube need the area correction.
        if d.supplyWeight != 1 {
            var tank = [Bool](repeating: false, count: d.planeCount)
            for i in d.supplyCells { tank[i] = true }
            for i in d.supplyCells where !tank[i-1] || !tank[i+1] || !tank[i-w] || !tank[i+w] {
                special[i] = 1
            }
        }
        let sponge = (d.settings.sponge ?? 0) * Self.cellsPerUnit
        let tiles = AirGrid.plan(d, blocked: special, side: tileSide)
        var coupled = [UInt32](), regular = [UInt32]()
        regular.reserveCapacity(d.planeCount)
        for y in 0..<h {
            let dy = min(y, h-1-y)
            for x in 0..<w {
                let i = y*w+x
                if !tiles.mask.isEmpty && tiles.mask[i] { continue }
                let distance = min(dy, min(x, w-1-x))
                if distance == 0 || special[i] != 0 || special[i-1] != 0 || special[i+1] != 0
                    || special[i-w] != 0 || special[i+w] != 0 || d.faces[i] != 0 || d.faces[i+1] != 0 {
                    coupled.append(UInt32(i))
                } else {
                    // Zero in the high bits means no sponge. The outermost row
                    // (distance zero) always runs the full boundary kernel.
                    let absorb = Double(distance) < sponge && d.zone[i] == d.air
                    regular.append(UInt32(i) | (absorb ? UInt32(distance) << Self.distanceShift : 0))
                }
            }
        }
        guard !regular.isEmpty, !tiles.keys.isEmpty || regular.count > d.planeCount / 2 else { return nil }
        coupled.append(contentsOf: (d.planeCount..<d.count).map(UInt32.init))
        coupledCount = coupled.count
        regularCount = regular.count
        coarseMask = tiles.mask
        indices = coupled + regular + tiles.keys
    }
}

