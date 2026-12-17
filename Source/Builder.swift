import CoreGraphics
import Foundation

struct Part {
    var id: String, kind: String, line: Int, x: Double, y: Double, w: Double, h: Double
    var polygon: PolygonProfile?
    var low = -5.0, high = 5.0
    func active(_ z: Double) -> Bool { z >= low && z < high }
    var moving: Bool {
        kind == "guided" || kind == "paper" || kind == "block" || kind == "diaphragm" || kind == "spool"
    }
    var circular: Bool { kind == "disk" || kind == "bore" }
    var bounds: CGRect {
        if kind == "diaphragm" { return CGRect(x: x - 0.5, y: y - h / 2, width: w + 1, height: h) }
        if circular { return CGRect(x: x - w, y: y - w, width: w + w, height: w + w) }
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
struct Flap {
    var part: Part, mg: Double, hinge = "", limit = Double.pi / 2, damping = 800.0, angle = 0.0, omega = 0.0,
        torque = 0.0
    var lowerArm = 0.0
    var upperArm: Double { part.h - lowerArm }
    var pivot: CGPoint { .init(x: part.x + part.w / 2, y: part.y + upperArm) }
    func grid() -> [Int] {
        let s = sin(angle)
        let c = cos(angle)
        let r = part.h + part.w
        var out = [Int]()
        let p = pivot
        for j in max(0, Int((p.y - r) * 4))..<min(ny, Int((p.y + r) * 4) + 1) {
            for i in max(0, Int((p.x - r) * 4))..<min(nx, Int((p.x + r) * 4) + 1) {
                let x = (Double(i) + 0.5) / 4 - p.x
                let y = (Double(j) + 0.5) / 4 - p.y
                let a = c * x + s * y
                let b = c * y - s * x
                if a >= -part.w / 2 && a < part.w / 2 && b >= -upperArm && b < lowerArm {
                    out.append(j * nx + i)
                }
            }
        }
        return out
    }
}

extension Design {
    var levels: [Double] {
        if let grid = ring, grid.whole {
            let depth = Double(grid.layers) / 4
            return [-depth,0,depth + 0.001]
        }
        if settings.turns != nil {
            let r = max(5, turned.bodies.map { $0.solid.extent }.max() ?? 5)
            return [-r, 0, r]
        }
        return Set(parts.flatMap { [$0.low, $0.high] } + [-5.0, 5.0]).sorted()
    }
    // An intersecting later cut uses the existing gridded Boolean surface.
    func planarProfiles(_ z: Double) -> [Part] {
        var holes = [CGRect]()
        var profiles = [Part]()
        for p in parts.reversed() where !p.moving && p.active(z) {
            if p.kind == "cut" || p.kind == "bore" { holes.append(p.bounds) }
            if p.polygon != nil && !holes.contains(where: { $0.intersects(p.bounds) }) { profiles.append(p) }
        }
        return profiles.reversed()
    }
    func section(_ z: Double, omitting profiles: [Part] = []) -> [UInt8] {
        if z != 0, let body = turned.bodies.first { return body.solid.slice(z) }
        var out = [UInt8](repeating: 0, count: planeCount)
        for p in parts where !p.moving && p.active(z) {
            if p.polygon != nil && profiles.contains(where: { $0.id == p.id }) { continue }
            let add: UInt8 = p.kind == "cut" || p.kind == "bore" ? 0 : 1
            let b = p.bounds
            let i0 = Int(clamp(floor(b.minX * 4), 0, Double(nx)))
            let i1 = Int(clamp(ceil(b.maxX * 4), 0, Double(nx)))
            let j0 = Int(clamp(floor(b.minY * 4), 0, Double(ny)))
            let j1 = Int(clamp(ceil(b.maxY * 4), 0, Double(ny)))
            for j in j0..<j1 {
                for i in i0..<i1 {
                    if let outline = p.polygon {
                        if outline.covers(i, j) { out[j * nx + i] = add }
                        continue
                    }
                    let x = Double(i) / 4 + 0.125 - p.x
                    let y = Double(j) / 4 + 0.125 - p.y
                    if p.circular ? x * x + y * y <= p.w * p.w : (x >= 0 && y >= 0 && x < p.w && y < p.h) {
                        out[j * nx + i] = add
                    }
                }
            }
        }
        return out
    }
}
