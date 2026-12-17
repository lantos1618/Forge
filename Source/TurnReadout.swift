import SwiftUI

private enum ReadoutStyle {
    static let turns = "Turn flow", unit = "g/s"
    static let upper = "Upper", lower = "Lower", around = "Around ↑"
    static let delivery = "Delivery", outlet = "Exhaust", rightward = "g/s (+ →)"
    static let pressure = "Cylinder", speed = "Peak gas", pad = "Pad offset"
    static let bar = " bar abs", speedUnit = " m/s", mass = " mg", micro = " µm", degree = "°"
    static let plus = "+", space = "  ", split = " · "
    static let flow = "flux", measuring = "Measuring…", paused = "Paused", replay = "Replay"
    static let ui = "UI ", sim = "  Sim ", field = "  Field ", fps = " fps", rate = " ms/s"
    static let passes = " passes/s", ns = " ns"
    static let held = " held at end stop", extended = " at end stop", home = " at start"
    static let returning = " returning", extending = " extending", still = " stationary"
    static let gas = "Gas ", force = " N", spring = "Spring "
    static let forcePlaces = 1, speedPlaces = 3
    static let width = 208.0, widthShare = 0.325, gap = 4.0, columnGap = 12.0
    static let textSize = 11.0, minScale = 0.73, faint = 0.72
    static let inset = 9.0, radius = 9.0, opacity = 0.94, rule = 0.25
    static let microPerM = 1_000_000.0, mgPerKg = 1_000_000.0, nsPerSecond = 1e9
    static let degreesPerRadian = 180.0 / Double.pi
    static let zero = 0.005
}

struct FrameRates {
    var frames: String = ReadoutStyle.measuring
    var work: String = ReadoutStyle.measuring
    init() {}
    init(ui: Double, fields: Double, solves: Double, speed: Double, passes: Double) {
        frames = ReadoutStyle.ui + fmt(ui, 0) + ReadoutStyle.field + fmt(fields, 0) +
            ReadoutStyle.sim + fmt(solves, 0) + ReadoutStyle.fps
        work = fmt(passes, 0) + ReadoutStyle.passes + ReadoutStyle.split + fmt(speed, 3) + ReadoutStyle.rate
    }
}

// Use the two actual section probes. Delivery is signed along the pilot tube
// and exhaust along the outlet. Neither is the derivative of cylinder mass.
struct CylinderReadout: View {
    private let flows: String?
    private let charge: String?
    private let motion, loads: String
    private let compact: Bool

    init?(_ e: Engine, compact: Bool) {
        guard let k = e.design.guides.firstIndex(where: { $0.cylinder != nil }),
              e.slides.indices.contains(k) else { return nil }
        self.compact = compact
        let guide = e.design.guides[k], slide = e.slides[k]
        let readings = [ReadoutStyle.delivery, ReadoutStyle.outlet].compactMap { name -> String? in
            guard let i = e.design.signals.firstIndex(where: {
                $0.name == name && $0.field == ReadoutStyle.flow
            }) else { return nil }
            return name + ReadoutStyle.space + TurnReadout.signed(e.sample.channels[i])
        }
        flows = readings.isEmpty ? nil : readings.joined(separator: ReadoutStyle.split)
        charge = e.headRegion.map { region in
            fmt(e.sample.pressure[region]) + ReadoutStyle.bar + ReadoutStyle.split +
                fmt(e.sample.inventory[region] * ReadoutStyle.mgPerKg) + ReadoutStyle.mass
        }

        // Contact is the solver's signed stop reaction. The first negative
        // velocity is a return even before rounded travel changes on screen.
        let state: String
        if slide.speed < 0 { state = ReadoutStyle.returning }
        else if slide.speed > 0 { state = ReadoutStyle.extending }
        else if slide.x == guide.limit { state = slide.contact < 0 ? ReadoutStyle.held : ReadoutStyle.extended }
        else if slide.x == guide.minimum { state = ReadoutStyle.home }
        else { state = ReadoutStyle.still }
        motion = guide.id.shortID + state + (slide.speed == 0 ? String() :
            ReadoutStyle.split + fmt(slide.speed, ReadoutStyle.speedPlaces) + ReadoutStyle.speedUnit)
        let gas = ReadoutStyle.gas + fmt(slide.gasDrive, ReadoutStyle.forcePlaces) + ReadoutStyle.force
        let spring = ReadoutStyle.spring + fmt(guide.spec.springForce(slide.x), ReadoutStyle.forcePlaces) + ReadoutStyle.force
        loads = gas + ReadoutStyle.split + spring
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ReadoutStyle.gap) {
            if let flows { Text(flows + ReadoutStyle.space + ReadoutStyle.rightward) }
            if let charge { Text(ReadoutStyle.pressure + ReadoutStyle.space + charge) }
            if compact {
                Text(motion)
                Text(loads)
            } else {
                Text(motion + ReadoutStyle.split + loads)
            }
        }
        .lineLimit(1).minimumScaleFactor(ReadoutStyle.minScale)
    }
}

struct TurnReadout: View {
    @ObservedObject var s: Studio
    let turn: SeatFlow
    let width: Double
    static func signed(_ v: Double) -> String {
        if abs(v) < ReadoutStyle.zero { return fmt(0) }
        return (v > 0 ? ReadoutStyle.plus : String()) + fmt(v)
    }
    private func row(_ label: String, _ value: String) -> some View {
        HStack(spacing: ReadoutStyle.gap) {
            Text(label).foregroundStyle(.white.opacity(ReadoutStyle.faint))
            Spacer(minLength: 0)
            Text(value)
        }
    }
    private var rule: some View { Divider().overlay(Color.white.opacity(ReadoutStyle.rule)) }
    var body: some View {
        let e = s.e
        VStack(alignment: .leading, spacing: ReadoutStyle.gap) {
            row(ReadoutStyle.turns, ReadoutStyle.unit)
            HStack(spacing: ReadoutStyle.columnGap) {
                row(ReadoutStyle.upper, Self.signed(turn.upper))
                row(ReadoutStyle.lower, Self.signed(turn.lower))
            }
            HStack(spacing: ReadoutStyle.columnGap) {
                row(ReadoutStyle.around, Self.signed(e.annularFlow()))
                row(ReadoutStyle.speed, fmt(turn.ramPeak) + ReadoutStyle.speedUnit)
            }
            if let display = CylinderReadout(e, compact: true) { display }
            rule
            ForEach(e.design.guides.indices, id: \.self) { k in
                let g = e.design.guides[k]
                let a = e.slides[k]
                if g.flex != nil {
                    row(g.id.shortID, fmt(a.inward * ReadoutStyle.microPerM, 1) + ReadoutStyle.micro +
                        ReadoutStyle.space + fmt(a.bend * ReadoutStyle.degreesPerRadian, 1) + ReadoutStyle.degree +
                        ReadoutStyle.space + fmt(a.lipFlow) + ReadoutStyle.space + ReadoutStyle.unit)
                }
            }
            if let i = e.design.guides.indices.last(where: { e.design.guides[$0].bondCircumference != nil }) {
                row(ReadoutStyle.pad, fmt(e.deflection(i) * ReadoutStyle.microPerM, 1) + ReadoutStyle.micro)
            }
            rule
            let running = s.playing && s.recording == nil
            let mode = s.playbackModeLabel + ReadoutStyle.space + String(s.playbackBatch)
            let status = s.recording == nil ? ReadoutStyle.paused : ReadoutStyle.replay
            row(running ? mode : status, fmt(e.timeStep * ReadoutStyle.nsPerSecond * e.cadence.lastFraction, 1) + ReadoutStyle.ns)
            if running {
                Text(s.metrics.rates.frames)
                Text(s.metrics.rates.work)
            }
        }
        .font(.system(size: ReadoutStyle.textSize, weight: .medium).monospacedDigit())
        .lineLimit(1).minimumScaleFactor(ReadoutStyle.minScale)
        .foregroundStyle(.white).frame(width: min(ReadoutStyle.width, width * ReadoutStyle.widthShare))
        .padding(ReadoutStyle.inset)
        .background(base.opacity(ReadoutStyle.opacity), in: RoundedRectangle(cornerRadius: ReadoutStyle.radius))
    }
}
