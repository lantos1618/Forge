import Foundation

/// Positive-overlap sliding distributor. The groove translates as a constant
/// volume. Its lands fill the rest of the bore. Coordinates in mm.
struct Spool {
    let body: Part, stroke: Double, top: Double, bottom: Double, transit: Double
    var x0: Int { Int((body.x * 4).rounded()) }
    var x1: Int { Int(((body.x + body.w) * 4).rounded()) }
    var first: Int { Int((top * 4).rounded()) }
    var end: Int { Int((bottom * 4).rounded()) }
    var length: Int { Int((body.h * 4).rounded()) }
    func row(_ position: Double) -> Int { Int(((body.y + stroke * position) * 4).rounded()) }
    func validate(_ d: Design) throws {
        let values = [body.x, body.w, body.y, body.h, top, bottom, stroke]
        guard values.allSatisfy({ $0.isFinite && abs($0 * 4 - ($0 * 4).rounded()) < 1e-6 }),
            x0 > 0, x1 < nx, x1 > x0, first >= 0, end <= ny, stroke > 0, length >= 1,
            row(0) > first, row(1) + length < end, (1...10000).contains(transit),
            case .manual = d.drive
        else {
            throw EngineFailure(
                "Spool requires manual control, grid-aligned dimensions and clearance inside its bore.")
        }
        for y in first..<end {
            for x in x0..<x1 {
                let i = y * nx + x
                guard d.wall[i] == 0, d.zone[i] == d.zone[first * nx + x0], x == x0 || d.faces[i] == 0 else {
                    throw EngineFailure("Keep the entire spool bore clear of fixed geometry.")
                }
            }
        }
        let ports = d.ports.filter { controls($0) }
        guard ports.count == 3, ports.allSatisfy({ $0.route == "fixed" && d.links[$0.name] == nil }) else {
            throw EngineFailure(
                "Place three fixed port windows on the bore walls. Spool travel controls the overlap.")
        }
        for f in d.flaps
        where f.grid().contains(where: { (x0..<x1).contains($0 % nx) && (first..<end).contains($0 / nx) }) {
            throw EngineFailure("Move hinged parts outside the spool bore.")
        }
    }
    func controls(_ p: Port) -> Bool {
        (p.x == x0 || p.x == x1) && p.y - p.size / 2 >= Double(first) && p.y + p.size / 2 <= Double(end)
    }
    func window(_ p: Port, _ position: Double) -> (Double, Double) {
        let a = (body.y + position * stroke) * 4
        let l = max(a, p.y - p.size / 2)
        let r = min(a + body.h * 4, p.y + p.size / 2)
        return r > l ? ((l + r) / 2, (r - l) / 2) : (p.y, 0)
    }
    func lands(_ position: Double) -> [CGRect] {
        let y = body.y + position * stroke
        return [
            CGRect(x: body.x, y: top, width: body.w, height: y - top),
            CGRect(x: body.x, y: y + body.h, width: body.w, height: bottom - y - body.h),
        ]
    }
}
extension Engine {
    func portWindow(_ p: Port) -> (Double, Double) {
        if let spool = design.spool, spool.controls(p) { return spool.window(p, fraction) }
        if design.settings.device?.kind == "solenoid" {
            let half = p.size * opening(p) / 2
            return (p.y + p.size / 2 - half, half)
        }
        return (p.y, p.size * opening(p) / 2)
    }
    func maskSpool() {
        guard let a = design.spool else { return }
        let y0 = a.row(fraction)
        let y1 = y0 + a.length
        for y in a.first..<a.end where y < y0 || y >= y1 {
            for x in a.x0..<a.x1 { solid[y * nx + x] = 1 }
        }
    }
    func moveSpool() {
        guard let a = design.spool, manual != lift else { return }
        let old = a.row(lift)
        let delta = 16 * dt * 1e6 / a.transit
        lift += clamp(manual - lift, -delta, delta)
        let new = a.row(lift)
        guard new != old else { return }
        // Shift the groove's conserved cells in overlap-safe order. Never copy
        // gas across a seat. Total mass and energy are unchanged by this remap.
        let order = new > old ? Array((0..<a.length).reversed()) : Array(0..<a.length)
        let field = cells
        for j in order {
            for x in a.x0..<a.x1 {
                let src = (old + j) * nx + x
                let dst = (new + j) * nx + x
                field[dst] = field[src]
                field[dst].s.y = 0
                solid[src] = 1
                solid[dst] = 0
            }
        }
    }
}
