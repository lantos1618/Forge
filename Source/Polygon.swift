import CoreGraphics
import Foundation

/// An ordered simple outline in XY millimetres. The drawing, mesh and
/// cell-centre mask all start with the same world-space vertices.
struct PolygonProfile {
    let vertices: [CGPoint]
    let triangles: [(Int, Int, Int)]
    let bounds: CGRect

    init(_ input: [CGPoint],width:Double=64,height:Double=28) throws {
        let epsilon = 1e-9
        func cross(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> Double {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        var p = input
        if p.first == p.last && !p.isEmpty { p.removeLast() }
        guard (3...96).contains(p.count), p.allSatisfy({ (0...width).contains($0.x) && (0...height).contains($0.y) })
        else {
            throw EngineFailure("Use 3–96 polygon vertices inside this section.")
        }
        // Coalesce redundant collinear vertices, rejecting folded edges.
        var i = 0
        while i < p.count && p.count >= 3 {
            let a = p[(i + p.count - 1) % p.count]
            let b = p[i]
            let c = p[(i + 1) % p.count]
            if abs(cross(a, b, c)) > epsilon {
                i += 1
                continue
            }
            guard (b.x - a.x) * (c.x - b.x) + (b.y - a.y) * (c.y - b.y) > 0 else {
                throw EngineFailure("Polygon contains a repeated vertex or a folded edge.")
            }
            p.remove(at: i)
            i = 0
        }
        func intersects(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) -> Bool {
            guard max(min(a.x, b.x), min(c.x, d.x)) <= min(max(a.x, b.x), max(c.x, d.x)),
                max(min(a.y, b.y), min(c.y, d.y)) <= min(max(a.y, b.y), max(c.y, d.y))
            else { return false }
            return cross(a, b, c) * cross(a, b, d) <= 0 && cross(c, d, a) * cross(c, d, b) <= 0
        }
        var area = 0.0
        for j in p.indices {
            let k = (j + 1) % p.count
            area += cross(.zero, p[j], p[k])
            for m in (j + 1)..<p.count where m != k && (m + 1) % p.count != j {
                if intersects(p[j], p[k], p[m], p[(m + 1) % p.count]) {
                    throw EngineFailure("Polygon edges cross or touch. Use a single simple outline.")
                }
            }
        }
        guard abs(area) > epsilon else { throw EngineFailure("Polygon must enclose an area.") }
        if area < 0 { p.reverse() }
        // Ear clipping also handles the re-entrant corner of a bent seal.
        var ring = Array(p.indices)
        var faces = [(Int, Int, Int)]()
        while ring.count > 2 {
            let n = ring.count
            for j in ring.indices {
                let a = ring[(j + n - 1) % n]
                let b = ring[j]
                let c = ring[(j + 1) % n]
                if cross(p[a], p[b], p[c]) <= epsilon { continue }
                let occupied = ring.contains { k in
                    k != a && k != b && k != c && cross(p[a], p[b], p[k]) >= -epsilon
                        && cross(p[b], p[c], p[k]) >= -epsilon && cross(p[c], p[a], p[k]) >= -epsilon
                }
                if occupied { continue }
                faces.append((a, b, c))
                ring.remove(at: j)
                break
            }
            if ring.count == n { throw EngineFailure("Could not triangulate polygon. Check its corners.") }
        }
        vertices = p
        triangles = faces
        bounds = p.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    func contains(_ point: CGPoint) -> Bool {
        var a = vertices.last!
        var inside = false
        for b in vertices {
            if (a.y > point.y) != (b.y > point.y) {
                let x = a.x + (point.y - a.y) * (b.x - a.x) / (b.y - a.y)
                if point.x < x { inside.toggle() }
            }
            a = b
        }
        return inside
    }

    func covers(_ i: Int, _ j: Int) -> Bool {
        contains(CGPoint(x: (Double(i) + 0.5) * 0.25, y: (Double(j) + 0.5) * 0.25))
    }

    func path(in rect: CGRect, scale: Double = 1) -> CGPath {
        let path = CGMutablePath()
        path.addLines(
            between: vertices.map {
                CGPoint(
                    x: rect.minX + ($0.x - bounds.minX) * scale, y: rect.minY + ($0.y - bounds.minY) * scale)
            })
        path.closeSubpath()
        return path
    }
}

extension Hull {
    mutating func extrude(
        _ p: PolygonProfile, offset: Double, low: Double, high: Double, tint: SIMD3<Float>, name: String
    ) {
        guard high > low else { return }
        groups.append((vertices.count, name))
        func vertex(_ i: Int, _ z: Double, _ light: Float) -> Vertex3 {
            let a = p.vertices[i]
            return Vertex3(
                point: SIMD4(Float(a.x + offset - 32), Float(14 - a.y), Float(z), 1),
                color: SIMD4(tint * light, 1))
        }
        for (a, b, c) in p.triangles {
            // The model Y axis is inverted relative to the sketch.
            for i in [a, b, c] { vertices.append(vertex(i, low, 0.62)) }
            for i in [c, b, a] { vertices.append(vertex(i, high, 1)) }
        }
        for a in p.vertices.indices {
            let b = (a + 1) % p.vertices.count
            let v = p.vertices[b]
            let u = p.vertices[a]
            let light: Float = 0.85 + 0.24 * Float((v.x - u.x) / hypot(v.x - u.x, v.y - u.y))
            let l = vertex(a, low, light)
            let r = vertex(b, low, light)
            let top = vertex(a, high, light)
            let end = vertex(b, high, light)
            vertices += [l, top, end, l, end, r]
        }
    }
}
