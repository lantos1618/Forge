import SwiftUI

struct DiagramView: View {
    @ObservedObject var s: Studio
    let a: Experiment
    let ink = rgb(0x223449), blue = rgb(0x1466c4), green = rgb(0x008375), orange = rgb(0xbf4915)
    var body: some View {
        let sample = s.e.sample
        let phase = s.e.phase
        VStack(spacing: 10) {
            if a.viscous {
                if let img = s.image {
                    Image(decorative: img, scale: 1).resizable().interpolation(.high)
                        .aspectRatio(224 / 96.0, contentMode: .fit)
                        .overlay {
                            Canvas { c, size in
                                let i = FlowGrid.probe(a)
                                let u = size.width / 224
                                let x = (Double(i % 224) + 0.5) * u
                                let y = (Double(i / 224) + 0.5) * u
                                let spot = Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8))
                                c.fill(spot, with: .color(.white))
                                c.stroke(spot, with: .color(ink), lineWidth: 2)
                            }
                        }.clipShape(RoundedRectangle(cornerRadius: 6))
                }
                HStack {
                    Text("Probe  ·  2D lattice flow")
                    Spacer()
                    Text(s.field == .curl ? "−0.0083" : "0")
                    LinearGradient(colors: s.palette.stops.map(rgb), startPoint: .leading, endPoint: .trailing)
                        .frame(width: 105, height: 5)
                    Text(s.field == .curl ? "+0.0083 / step" : "0.1 lu / step")
                }.font(.system(size: 11)).foregroundStyle(muted)
            } else {
                Canvas { c, size in
                    let w = size.width
                    let h = size.height
                    func text(
                        _ str: String, _ x: Double, _ y: Double, _ size: Double = 12, _ color: Color? = nil,
                        _ anchor: UnitPoint = .leading
                    ) {
                        c.draw(
                            Text(str).font(.system(size: size, weight: .medium)).monospacedDigit()
                                .foregroundColor(color ?? ink), at: CGPoint(x: x, y: y), anchor: anchor)
                    }
                    func line(
                        _ x: Double, _ y: Double, _ xx: Double, _ yy: Double, _ color: Color,
                        _ width: Double = 1.0
                    ) {
                        strokeLine(&c, CGPoint(x: x, y: y), CGPoint(x: xx, y: yy), color, width)
                    }
                    func plot(_ l: Double, _ width: Double, _ color: Color, _ f: (Double) -> Double) {
                        var p = Path()
                        for i in 0...360 {
                            let t = Double(i) / 360
                            let pt = CGPoint(x: l + t * width, y: f(t))
                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                        }
                        c.stroke(p, with: .color(color), lineWidth: 2.1)
                    }
                    if a.wave {
                        let cx = 0.19 * w
                        let cy = h * 0.49
                        let r = min(w * 0.131, h * 0.30)
                        let thick = 0.36 * r
                        let l = w * 0.39
                        let span = w - l - 26
                        func pt(_ pos: Double, _ rr: Double) -> CGPoint {
                            let angle = 2 * Double.pi * pos
                            return CGPoint(x: cx + rr * sin(angle), y: cy - rr * cos(angle))
                        }
                        func ray(_ t: Double, _ col: Color) {
                            strokeLine(&c, pt(t, r - thick * 0.70), pt(t, r + thick * 0.70), col, 2.5)
                        }
                        for i in 0..<480 {
                            let t = Double(i) / 480
                            let q = ReferenceWave.sample(phase, at: t)
                            let col: Color =
                                q.p == 1
                                ? rgb(0xc3d5e6)
                                : Color(
                                    red: 0.95 - 0.84 * q.progress, green: 0.28 + 0.25 * q.progress,
                                    blue: 0.12 + 0.48 * q.progress)
                            strokeLine(&c, pt(t, r), pt(t + 1.6 / 480, r), col, thick)
                            c.fill(
                                Path(
                                    CGRect(
                                        x: l + span * t, y: 0.23 * h, width: span / 480 + 1, height: h * 0.15)),
                                with: .color(col))
                        }
                        ray(phase, orange)
                        ray(0.35, ink)
                        text("Annulus", cx, 0.11 * h, 13, ink, .center)
                        text(fmt(phase * 360, 1) + "°", cx, cy, min(23, r * 0.33), ink, .center)
                        text("Probe 126°", cx, 0.89 * h, 12, ink, .center)
                        text("Unwrapped", l, h * 0.11, 13)
                        text("Shock →", w - 25, h * 0.11, 13, orange, .trailing)
                        for k in 0...3 {
                            let y = h * (0.49 + Double(k) * 0.115)
                            line(l, y, l + span, y, ink.opacity(0.16))
                        }
                        plot(l, span, blue) {
                            h
                                * (0.835 - 0.345 * (ReferenceWave.sample(phase, at: $0).p - 1)
                                    / (ReferenceWave.front.p - 1))
                        }
                        plot(l, span, green) {
                            h * (0.835 - 0.345 * ReferenceWave.sample(phase, at: $0).progress)
                        }
                        line(l + span * phase, 0.20 * h, l + span * phase, h * 0.84, orange, 1.7)
                        line(l + span * 0.35, 0.20 * h, l + span * 0.35, h * 0.84, ink, 1.5)
                        text("Pressure", l, h * 0.92, 12, blue)
                        text("Progress", w - 25, h * 0.92, 12, green, .trailing)
                    } else if a.venturi {
                        let duct = Venturi(a.throatMach!)
                        let q = duct.at(phase)
                        let l = 28.0
                        let span = w - 56
                        let mid = h * 0.32
                        func radius(_ t: Double) -> Double { h * 0.165 * sqrt(Venturi.area(t)) }
                        text("Flow  →", l, h * 0.075, 12)
                        text(
                            "Throat   M " + fmt(duct.throat) + (duct.throat == 1 ? "   ·   Sonic" : ""), w - l,
                            h * 0.075, 12, ink, .trailing)
                        let peak = duct.at(0.5).speed
                        for i in 0..<320 {
                            let x = Double(i) / 320
                            let d = radius(x)
                            let fraction = (duct.at(x).speed - 1) / (peak - 1)
                            let color = Color(
                                red: 0.71 + 0.27 * fraction, green: 0.86 - 0.34 * fraction,
                                blue: 0.98 - 0.76 * fraction)
                            c.fill(
                                Path(CGRect(x: l + x * span, y: mid - d, width: span / 320 + 1, height: 2 * d)),
                                with: .color(color))
                        }
                        for j in -3...3 {
                            plot(l, span, abs(j) == 3 ? ink : ink.opacity(0.33)) {
                                mid + Double(j) * radius($0) / 3
                            }
                        }
                        text("Speed / inlet", l, h * 0.565, 12)
                        for j in 0...2 {
                            let y = h * (0.64 + Double(j) * 0.11)
                            line(l, y, w - l, y, ink.opacity(0.16))
                        }
                        plot(l, span, blue) { h * (0.86 - 0.22 * (duct.at($0).speed - 1) / (peak - 1)) }
                        plot(l, span, green) { h * (0.86 - 0.22 * (1 / Venturi.area($0) - 1) / (peak - 1)) }
                        line(l + span * phase, h * 0.14, l + span * phase, h * 0.87, ink, 1.5)
                        text("Compressible  " + fmt(q.speed) + "×", l, 0.94 * h, 12, blue)
                        text("Incompressible  " + fmt(q.fixed) + "×", w - l, 0.94 * h, 12, green, .trailing)
                    } else {
                        let methane = a.fuel == "methane"
                        text(
                            methane ? "Methane oxidation" : "Hydrogen to water", w * 0.07, h * 0.14,
                            min(22, w * 0.04))
                        text(
                            fmt(sample.opening * 100, 1) + "% converted", w * 0.93, h * 0.14, 13, green,
                            .trailing)
                        for j in 0..<(methane ? 4 : 3) {
                            let y = h * (0.32 + 0.16 * Double(j))
                            let v = sample.channels[j]
                            text(a.plotNames![j], w * 0.07, y, 14)
                            let rect = CGRect(x: w * 0.21, y: y - 7, width: w * 0.52, height: 14)
                            c.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(ink.opacity(0.08)))
                            c.fill(
                                Path(
                                    roundedRect: CGRect(
                                        x: rect.minX, y: y - 7, width: rect.width * v / 100, height: 14),
                                    cornerRadius: 3), with: .color(j < 2 ? blue : green))
                            text(fmt(v, 2) + "%", w * 0.93, y, 14, ink, .trailing)
                        }
                        text("Mass fractions   ·   Total 100%", w * 0.07, h * 0.92, 12)
                    }
                }.aspectRatio(2.22, contentMode: .fit).background(rgb(0xeaf0f4)).clipShape(
                    RoundedRectangle(cornerRadius: 6))
                Text(
                    a.wave
                        ? "Prescribed rotation and refill  ·  Steady shock and reaction profile"
                        : a.venturi
                            ? "Play scans the probe along the passage  ·  Ideal flow without losses"
                            : "Prescribed conversion  ·  No ignition or flame propagation"
                )
                .font(.system(size: 11)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}
