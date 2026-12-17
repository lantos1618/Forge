import Foundation

// A coaxial head and rod have different projected areas on each face.
// Coordinates for the drawing use quarter-grid units. Integrals use metres.
struct CylinderProfile {
    let head, rod, bore: CGRect
    let axis, radius, stem: Double
    init?(_ parts: [Part], turn: Turn?, design d: Design) {
        guard let turn, parts.count == 2, parts.allSatisfy({ $0.polygon == nil }) else { return nil }
        let boxes = parts.map(\.bounds).sorted { $0.minX < $1.minX }
        let h = boxes[0]
        let r = boxes[1]
        let mid = turn.axis / d.scale
        guard abs(h.midY - mid) < 1e-6, abs(r.midY - mid) < 1e-6,
            abs(h.maxX - r.minX) < 1e-6, h.height > r.height,
            let barrel = d.parts.first(where: {
                $0.id.hasPrefix(turn.path) && $0.kind == "cut" && abs($0.h - h.height) < 1e-6
                    && abs($0.y - h.minY) < 1e-6 && $0.x <= h.minX && $0.x + $0.w >= h.maxX
            })
        else { return nil }
        head = h
        rod = r
        bore = barrel.bounds
        axis = turn.axis * 0.001
        radius = h.height * d.scale * 0.0005
        stem = r.height * d.scale * 0.0005
    }

    // Classify a row by which face it touches. Clip the last annulus to the
    // nominal bore so the pressure integrates to pi*r^2 even off-grid.
    func face(_ j: Int, _ sign: Double, nx: Int, pitch: Double) -> (Int, Double) {
        let tip = sign < 0 && Double(j % nx) / 4 > head.maxX + 0.125
        let side = sign > 0 ? 0 : (tip ? 2 : 1)
        let r = abs((Double(j / nx) + 0.5) * pitch - axis)
        let outer = min(r + pitch / 2, tip ? stem : radius)
        let inner = max(r - pitch / 2, side == 1 ? stem : 0)
        return (side, Double.pi * 0.5 * max(0, outer * outer - inner * inner))
    }
}

extension Engine {
    // A named fill that initially spans the full bore up to the piston
    // follows the piston in diagnostics. Do not grow arbitrary seed patches.
    var headRegion: Int? {
        guard let cylinder = design.guides.compactMap({ $0.cylinder }).first,
            let fill = design.settings.fills?.first(where: {
                abs($0.x - cylinder.bore.minX) < 1e-5 &&
                abs($0.y - cylinder.bore.minY) < 1e-5 &&
                abs($0.height - cylinder.bore.height) < 1e-5 &&
                abs($0.x + $0.width - cylinder.head.minX) < 1e-5
            }) else { return nil }
        return design.gases.firstIndex { $0.name == fill.id }
    }
    var cylinderWindow: (SIMD4<Int32>, Int32) {
        guard let k = design.guides.firstIndex(where: { $0.cylinder != nil }),
            let ram = design.guides[k].cylinder
        else { return (.zero, 0) }
        let r = ram.bore
        func index(_ v: Double) -> Int32 { Int32(ceil(4 * v - 0.5)) }
        return (
            .init(index(r.minX), index(r.maxX), index(r.minY), index(r.maxY)),
            index(ram.head.minX) + Int32(slides[k].shift)
        )
    }
}

extension Engine {
    // Integrate up to the actual moving head. An initial gas fill describes
    // only the starting extent, so it cannot measure an extended cylinder.
    func headGas() -> (bar: Double, mg: Double)? {
        let (w, head) = cylinderWindow
        guard head > w.x, w.w > w.z else { return nil }
        let gas = cells, mask = solid, weights = mesh
        var volume = 0.0, mass = 0.0, pressure = 0.0
        for row in Int(w.z)..<Int(w.w) {
            let offset = row * nx
            for i in (offset + Int(w.x))..<(offset + Int(min(head, w.y))) where mask[i] == 0 {
                let weight = Double(weights[i].x)
                volume += weight
                mass += weight * Double(gas[i].q.x)
                pressure += weight * Double(gas[i].pressure)
            }
        }
        guard volume > 0 else { return nil }
        return (pressure / volume * 1e-5, mass * design.cellVolume * 1e6)
    }
}
