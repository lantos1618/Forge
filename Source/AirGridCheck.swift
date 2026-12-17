import Foundation

enum AirGridCheck {
    private static let missing = "Missing open-air tile or overlapping gas ownership"
    private static let leak = "Air interface failed tracer conservation or transport"
    private static let header = "Air grid · fine storage, tiles, solved volumes"
    private static let pulseSpeed: Float = 25
    private static let clearance = 48
    private static let tolerance = 1e-5
    private static let steps = 4

    static func verify(_ e: Engine) throws {
        guard let p = e.design.gasPartition, p.tileSide == QEVFixture.lod, p.tileCount > 0 else {
            throw EngineFailure(missing)
        }
        let w = e.nx, n = p.tileSide
        var seen = [Bool](repeating: false, count: e.count)
        func visit(_ i: Int) throws {
            guard i < seen.count, !seen[i] else { throw EngineFailure(missing) }
            seen[i] = true
        }
        for key in p.indices.prefix(p.tileStart) { try visit(Int(key) & AirGrid.cellMask) }
        var edge: Int?
        for key in p.tileKeys {
            let base = Int(key) & AirGrid.cellMask
            if (Int(key) >> AirGrid.faceShift) == 1, base % w > clearance, base / w > clearance,
               base % w < w - clearance, base / w < e.ny - clearance { edge = base }
            for y in 0..<n {
                for x in 0..<n {
                    let i = base + y*w + x
                    guard e.solid[i] == 0, e.design.zone[i] == e.design.air, e.mesh[i].x == 1 else {
                        throw EngineFailure(missing)
                    }
                    try visit(i)
                }
            }
        }
        guard !seen.contains(false), let base = edge else { throw EngineFailure(missing) }
        print(header, e.count, p.tileCount, p.indices.count)
        for toFine in [true, false] {
            e.reset()
            for i in 0..<e.count { e.cells[i].s.w = 0 }
            let seed = toFine ? base : base - 1
            var gas = e.cells[seed]
            let density = gas.q.x
            gas.s.w = density
            gas.q.y = density * (toFine ? -pulseSpeed : pulseSpeed)
            gas.q.w += density * pulseSpeed * pulseSpeed / 2
            e.cells[seed] = gas
            p.restrictAir(e.cells, columns: w)
            e.advance(steps)
            var sum = 0.0
            for i in 0..<e.count { sum += Double(e.cells[i].s.w) }
            let destination = toFine ? base - 1 : base
            guard e.failure == nil, abs(sum / Double(density) - 1) < tolerance,
                  e.cells[destination].s.w > 0 else { throw EngineFailure(leak) }
        }
        e.reset()
    }
}
