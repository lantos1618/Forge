import Foundation
import simd

// Negative inside. A meridian profile describes an annulus, whereas a
// radial drill has its own axis and removes material only near that bore.
struct Tool3 {
    let rect: CGRect
    let axis: Double?
    let vertical, cut, sphere: Bool
    let half: Int
    let polygon: PolygonProfile?
    init(_ p: Part, _ d: Design) {
        sphere = p.circular
        rect = p.bounds
        cut = p.kind == "cut" || p.kind == "bore"
        polygon = p.polygon
        let t = d.turn(for: p.id)
        axis = t.map { $0.axis / d.scale }
        vertical = t.map { $0.ports.contains(p.id) || $0.vertical.contains(p.id) } ?? false
        half = p.polygon == nil ? 0 : (rect.midY < (axis ?? 0) ? -1 : 1)
    }
    init(_ bounds: CGRect, axis: Double, drill: Bool) {
        sphere = false
        rect = bounds
        self.axis = axis
        vertical = drill
        cut = drill
        half = 0
        polygon = nil
    }
    func distance(_ x: Double, _ y: Double, _ z: Double) -> Double {
        let r = rect
        if sphere {
            let a = x - r.midX
            let b = y - r.midY
            return sqrt(a * a + b * b + z * z) - r.width / 2
        }
        let u = abs(x - r.midX) - r.width / 2
        guard let axis else { return max(u, abs(y - r.midY) - r.height / 2, abs(z) - 5) }
        if vertical {
            return max(sqrt((x - r.midX) * (x - r.midX) + z * z) - r.width / 2, abs(y - r.midY) - r.height / 2)
        }
        let v = y - axis
        let radius = sqrt(v * v + z * z)
        if let polygon {
            let point = CGPoint(x: x, y: axis + Double(half) * radius)
            var best = Double.infinity
            let a = polygon.vertices
            for j in a.indices {
                let p = a[j]
                let q = a[(j + 1) % a.count]
                let ax = q.x - p.x
                let ay = q.y - p.y
                let t = clamp(((point.x - p.x) * ax + (point.y - p.y) * ay) / (ax * ax + ay * ay))
                let dx = point.x - p.x - t * ax
                let dy = point.y - p.y - t * ay
                best = min(best, dx * dx + dy * dy)
            }
            return max(-Double(half) * v, (polygon.contains(point) ? -1 : 1) * sqrt(best))
        }
        let outer = max(abs(r.minY - axis), abs(r.maxY - axis))
        let inner = max(r.minY - axis, axis - r.maxY)
        return max(u, inner > 0 ? inner - radius : -100, radius - outer)
    }
}

struct TurnSolid {
    let nx, ny: Int
    let tools: [Tool3]
    let bounds: CGRect
    let extent: Double
    init(_ d: Design, parts: [Part], guide: Guide? = nil) {
        nx = d.nx
        ny = d.ny
        var list = parts.map { Tool3($0, d) }
        if let guide, let turn = d.turn(for: guide.id), let band = turn.bridge {
            let a = turn.axis / d.scale
            let x = band.x / d.scale
            let width = band.width / d.scale
            let inner = band.inner / d.scale
            let outer = band.outer / d.scale
            list.append(
                Tool3(CGRect(x: x, y: a + inner, width: width, height: outer - inner), axis: a, drill: false))
            list.append(
                Tool3(
                    CGRect(x: x, y: a - outer - 0.5, width: width, height: 2 * outer + 1), axis: a, drill: true)
            )
        }
        var b = CGRect.null
        var depth = 0.0
        for t in list where !t.cut {
            b = b.union(t.rect)
            if let a = t.axis {
                let r = max(abs(t.rect.minY - a), abs(t.rect.maxY - a))
                if !t.vertical && t.half == 0 {
                    b = b.union(CGRect(x: t.rect.minX, y: a - r, width: t.rect.width, height: 2 * r))
                }
                depth = max(depth, t.vertical ? t.rect.width / 2 : r)
            } else {
                depth = max(depth, 5)
            }
        }
        tools = list
        bounds = b
        extent = depth
    }
    func slice(_ z: Double, offset: Double = 0) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: nx * ny)
        for t in tools {
            let l = max(0, Int(floor((t.rect.minX + offset) * 4)))
            let h = min(nx, Int(ceil((t.rect.maxX + offset) * 4)))
            if l >= h { continue }
            for j in 0..<ny {
                let y = (Double(j) + 0.5) / 4
                for i in l..<h where t.distance((Double(i) + 0.5) / 4 - offset, y, z) < 0 {
                    out[j * nx + i] = t.cut ? 0 : 1
                }
            }
        }
        return out
    }

    // Surface nets. Cache a single indexed surface per rigidly moving set of
    // profiles. A cell vertex averages all signed edge intersections.
    func surface(_ tint: SIMD3<Float>) -> [Vertex3] {
        guard !bounds.isNull else { return [] }
        let h: Double = extent > 18 ? 0.75 : (bounds.width > 64 ? 0.5 : (bounds.width > 35 ? 0.25 : 0.125))
        let x0 = bounds.minX - 1.5 * h
        let y0 = bounds.minY - 1.5 * h
        let z0 = -ceil(extent / h) * h - 1.5 * h
        let w = Int(ceil(bounds.width / h)) + 4
        let n = Int(ceil(bounds.height / h)) + 4
        let layers = Int(round(-2 * z0 / h)) + 1
        let plane = w * n
        let total = plane * layers
        guard total < 12_000_000 else { return [] }
        var field = [Float](repeating: 1, count: total)
        for t in tools {
            let lo = max(0, Int(floor((t.rect.minX - x0) / h)) - 1)
            let hi = min(w, Int(ceil((t.rect.maxX - x0) / h)) + 2)
            guard lo < hi else { continue }
            for k in 0..<layers {
                let z = z0 + Double(k) * h
                for j in 0..<n {
                    let y = y0 + Double(j) * h
                    let row = k * plane + j * w
                    for i in lo..<hi {
                        let p = row + i
                        let d = Float(t.distance(x0 + Double(i) * h, y, z))
                        field[p] = t.cut ? max(field[p], -d) : min(field[p], d)
                    }
                }
            }
        }
        var points = [SIMD3<Float>](repeating: .zero, count: plane * 2)
        let step = [1, w, plane]
        var vs = [Vertex3]()
        let offsets = [0, 1, w, w + 1, plane, plane + 1, plane + w, plane + w + 1]
        let light = simd_normalize(SIMD3<Float>(-0.35, 0.8, 0.63))
        func tri(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) {
            let normal = simd_cross(b - a, c - a)
            if simd_length_squared(normal) < 1e-15 { return }
            let unit = simd_normalize(normal)
            let lum: Float = 0.64 + 0.38 * simd_dot(unit, light) + 0.09 * abs(unit.z)
            let color = SIMD4(tint * lum, 1)
            vs.append(.init(point: .init(a, 1), color: color))
            vs.append(.init(point: .init(b, 1), color: color))
            vs.append(.init(point: .init(c, 1), color: color))
        }
        for k in 0..<(layers - 1) {
            for j in 0..<(n - 1) {
                for i in 0..<(w - 1) {
                    let id = k * plane + j * w + i
                    var bits = 0
                    for corner in 0..<8 where field[id + offsets[corner]] < 0 { bits |= 1 << corner }
                    if bits == 0 || bits == 255 { continue }
                    var p = SIMD3<Float>.zero
                    var hits: Float = 0
                    for axis in 0..<3 {
                        let bit = 1 << axis
                        for q in 0..<8 where q & bit == 0 {
                            let s = id + offsets[q]
                            let a = field[s]
                            let b = field[s + step[axis]]
                            if (a < 0) == (b < 0) { continue }
                            p += SIMD3(Float(q & 1), Float((q >> 1) & 1), Float(q >> 2))
                            p[axis] += a / (a - b)
                            hits += 1
                        }
                    }
                    let u = SIMD3(Float(i), Float(j), Float(k)) + p / hits
                    let v = SIMD3(Float(x0 - 32), Float(14 - y0), Float(z0)) + SIMD3(u.x, -u.y, u.z) * Float(h)
                    let ring = 2 * plane
                    points[id % ring] = v
                    if min(i, j, k) == 0 { continue }
                    for axis in 0..<3 where (field[id] < 0) != (field[id + step[axis]] < 0) {
                        let a = step[(axis + 1) % 3]
                        let b = step[(axis + 2) % 3]
                        let m = points[(id - a) % ring]
                        let f = points[(id - a - b) % ring]
                        let r = points[(id - b) % ring]
                        if field[id] < 0 {
                            tri(v, r, f)
                            tri(v, f, m)
                        } else {
                            tri(v, m, f)
                            tri(v, f, r)
                        }
                    }
                }
            }
        }
        return vs
    }
}

final class TurnCache {
    struct Body {
        let solid: TurnSolid
        let tint: SIMD3<Float>
        let name: String
        var vertices: [Vertex3]?
    }
    var bodies = [Body]()
    var shells = [TurnSolid]()
    var cut: Double?
    var visible = [([Vertex3], String)]()
    func prepare(_ d: Design) {
        if d.settings.domain != nil {
            let loose = d.parts.filter { !$0.moving && d.turn(for: $0.id) == nil }
            shells = (d.settings.turns ?? []).map { t in
                TurnSolid(
                    d,
                    parts: d.parts.filter { !$0.moving && $0.id.hasPrefix(t.path) }
                        + loose.filter { $0.kind == "cut" || $0.kind == "bore" })
            }
            if !loose.isEmpty { shells.append(TurnSolid(d, parts: loose)) }
        }
        bodies = [
            Body(
                solid: TurnSolid(d, parts: d.parts.filter { !$0.moving }), tint: [0.59, 0.66, 0.74],
                name: "Housing")
        ]
        for b in d.guides {
            let tint: SIMD3<Float> =
                b.spec.tint ?? (b.spec.coil == nil ? [0.93, 0.56, 0.18] : [0.42, 0.47, 0.81])
            bodies.append(Body(solid: TurnSolid(d, parts: b.parts, guide: b), tint: tint, name: b.id))
        }
    }
    private var bent = [Int: Int]()
    func prepareCut(_ z: Double, engine: Engine) {
        let previous = cut == z ? visible : []
        var changed = Set<Int>()
        for (k, g) in engine.design.guides.enumerated() {
            guard let flex = g.flex else { continue }
            let state = engine.slides[k]
            let pose = flex.index(state.bend)
            guard bent[k] != pose else { continue }
            let old = bodies[k + 1]
            bodies[k + 1] = Body(
                solid: TurnSolid(engine.design, parts: g.posed(state).parts), tint: old.tint, name: old.name)
            bent[k] = pose
            changed.insert(k + 1)
        }
        if cut == z && changed.isEmpty { return }
        cut = z
        visible = []
        for index in bodies.indices {
            if previous.indices.contains(index) && !changed.contains(index) {
                visible.append(previous[index])
                continue
            }
            if bodies[index].vertices == nil {
                let tint = bodies[index].tint
                bodies[index].vertices =
                    index == 0 && !shells.isEmpty
                    ? shells.flatMap { $0.surface(tint) } : bodies[index].solid.surface(tint)
            }
            let body = bodies[index]
            let nx = body.solid.nx
            let ny = body.solid.ny
            let vs = body.vertices!
            if z >= body.solid.extent {
                visible.append((vs, body.name))
                continue
            }
            var vertices = [Vertex3]()
            let plane = Float(z)
            for k in stride(from: 0, to: vs.count, by: 3) {
                let a = vs[k]
                let b = vs[k + 1]
                let c = vs[k + 2]
                if max(a.point.z, b.point.z, c.point.z) <= plane {
                    vertices.append(a)
                    vertices.append(b)
                    vertices.append(c)
                    continue
                }
                if min(a.point.z, b.point.z, c.point.z) >= plane { continue }
                var polygon = [Vertex3]()
                var prev = c
                for next in [a, b, c] {
                    if (next.point.z <= plane) != (prev.point.z <= plane) {
                        let t = (plane - prev.point.z) / (next.point.z - prev.point.z)
                        polygon.append(.init(point: prev.point + (next.point - prev.point) * t, color: a.color))
                    }
                    if next.point.z <= plane { polygon.append(next) }
                    prev = next
                }
                if polygon.count >= 3 {
                    for j in 2..<polygon.count { vertices += [polygon[0], polygon[j - 1], polygon[j]] }
                }
            }
            // Cap the centre cut with the solved polygon, preserving thin arms.
            // A raster cap can disconnect a sloped, one-cell-wide lip visually.
            if abs(z) < 1e-8, index > 0,
                let flex = engine.design.guides[index - 1].flex,
                let shape = flex.poses[flex.index(engine.slides[index - 1].bend)].part.polygon
            {
                for (a, b, c) in shape.triangles {
                    for q in [a, b, c] {
                        let p = shape.vertices[q]
                        vertices.append(
                            .init(
                                point: .init(Float(p.x) - 32, 14 - Float(p.y), plane, 1),
                                color: .init(body.tint, 1)))
                    }
                }
                visible.append((vertices, body.name))
                continue
            }
            let mask = body.solid.slice(z)
            let tint = SIMD4(body.tint, Float(1))
            for y in 0..<ny {
                var x = 0
                while x < nx {
                    if mask[y * nx + x] == 0 {
                        x += 1
                        continue
                    }
                    let first = x
                    while x < nx && mask[y * nx + x] != 0 { x += 1 }
                    for (a, b) in [(first, y), (first, y + 1), (x, y + 1), (first, y), (x, y + 1), (x, y)] {
                        let pos = SIMD4(Float(a) / 4 - 32, 14 - Float(b) / 4, plane, Float(1))
                        vertices.append(.init(point: pos, color: tint))
                    }
                }
            }
            visible.append((vertices, body.name))
        }
    }
}

extension Hull {
    mutating func helix(
        _ c: CompressionSpring, axis: Double, offset: Double, scale: Double, limit: Double, name: String
    ) {
        let radius = abs(c.y - axis) / scale
        let span = c.direction * min(c.freeLength, c.length(offset)) / scale
        let start = c.fixedX / scale - 32
        let center = 14 - axis / scale
        let wire = min(0.32 / scale, abs(span) / 15)
        var prev = [SIMD3<Float>]()
        let initial = vertices.count
        for i in 0...240 {
            let f = Double(i) / 240
            let t = f * 12 * Double.pi
            var ring = [SIMD3<Float>]()
            for j in 0..<8 {
                let angle = Double(j) * Double.pi / 4
                let r = radius + wire * sin(angle)
                ring.append(
                    SIMD3(
                        Float(start + f * span + wire * cos(angle)), Float(center + r * cos(t)),
                        Float(r * sin(t))))
            }
            if i > 0 {
                for j in 0..<8 {
                    let k = (j + 1) % 8
                    let a = prev[j]
                    let b = prev[k]
                    let c = ring[k]
                    let d = ring[j]
                    if min(a.z, b.z, c.z, d.z) > Float(limit) { continue }
                    let light = Float(0.82 + 0.18 * cos(Double(j) * Double.pi / 4))
                    for var p in [a, b, c, a, c, d] {
                        p.z = min(p.z, Float(limit))
                        vertices.append(
                            .init(point: SIMD4(p, 1), color: [light, light * 0.7, light * 0.23, 1]))
                    }
                }
            }
            prev = ring
        }
        if vertices.count > initial { groups.append((initial, name)) }
    }
}
