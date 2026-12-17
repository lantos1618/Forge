import Foundation
import simd

// Axial profiles use the same coordinates as the centre section. Ports are
// cylindrical cross-drillings along Y, and vertical bosses turn about Y.
struct Turn: Codable {
    struct Bridge: Codable { let x, width, inner, outer: Double }
    let bridge: Bridge?
    let path: String
    let axis: Double
    let ports, vertical: [String]
}
extension Design {
    func turn(for id: String) -> Turn? {
        settings.turns?.first { id.hasPrefix($0.path) }
    }
    func validateTurns() throws {
        var seen = Set<String>()
        for t in settings.turns ?? [] {
            if let b = t.bridge,
                !(b.x >= 0 && b.width > 0 && b.x + b.width <= width * scale && b.inner > 0 && b.inner < b.outer
                    && b.outer <= height / 2 * scale)
            {
                throw EngineFailure("Check vent band dimensions.")
            }
            let list = parts.filter { $0.id.hasPrefix(t.path) }
            guard t.axis.isFinite, (0...height * scale).contains(t.axis), !list.isEmpty,
                list.allSatisfy({
                    seen.insert($0.id).inserted && (!$0.circular || abs($0.y * scale - t.axis) < 1e-6)
                        && ($0.polygon == nil || $0.moving)
                }),
                (t.ports + t.vertical).allSatisfy({ id in list.contains { $0.id == id && !$0.moving } })
            else { throw EngineFailure("Check the axis, parts and radial bores for " + t.path) }
        }
    }
    // Each side of the section represents half the circumference. Integrate
    // π |y − axis| dA exactly over disjoint rectangles and simple polygons.
    func turnedVolume(_ pieces: [Part], axis: Double) throws -> Double {
        var moment = 0.0
        for (i, p) in pieces.enumerated() {
            for q in pieces.prefix(i) {
                let common = p.bounds.intersection(q.bounds)
                if !common.isNull && common.width * common.height > 1e-9 {
                    throw EngineFailure("Use non-overlapping profile bounds for calculated mass at " + p.id)
                }
            }
            let r = p.bounds
            let vertices =
                p.polygon?.vertices ?? [
                    CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY),
                    CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY),
                ]
            for i in vertices.indices {
                let a = vertices[i]
                let b = vertices[(i + 1) % vertices.count]
                let u = a.y - axis
                let v = b.y - axis
                let integral: Double
                if abs(v - u) < 1e-10 {
                    integral = u * abs(u) / 2
                } else {
                    integral = (abs(v * v * v) - abs(u * u * u)) / (6 * (v - u))
                }
                moment -= (b.x - a.x) * integral
            }
        }
        return Double.pi * moment * scale * scale * scale
    }
}
