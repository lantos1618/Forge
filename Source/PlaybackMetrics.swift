import SwiftUI

// Auto only changes the number of complete gas/mechanics intervals per snapshot.
private enum SnapshotCadence {
    static let ticksPerInterval = 16
    static let maximumTicks = 128
    static let targetSeconds = 1.0 / 30
    static let maximumSeconds = 1.0 / 20
    static let renderMargin = 1.15
    static let renderWeight = 0.2
    static let solveWeight = 0.25
}

// This clock measures live playback, including time waiting for Metal. Its
// lifetime is a run, independent of the one-second performance samples.
struct RunClock {
    private var accumulated = 0.0
    private var started: Double?

    mutating func setRunning(_ active: Bool, at now: Double = ProcessInfo.processInfo.systemUptime) {
        if active {
            if started == nil { started = now }
        } else if let start = started {
            accumulated += max(0, now - start)
            started = nil
        }
    }

    func seconds(at now: Double = ProcessInfo.processInfo.systemUptime) -> Double {
        accumulated + max(0, now - (started ?? now))
    }

    static func display(_ elapsed: Double) -> String {
        let ticks = Int(max(0, elapsed) * 10)
        let minutes = ticks / 600
        let tail = String(format: "%02d:%02d.%d", minutes % 60, (ticks / 10) % 60, ticks % 10)
        return minutes >= 60 ? String(minutes / 60) + ":" + tail : tail
    }
}

// Mutated on the main queue. Reading these counters never invalidates the Metal view.
final class PlaybackMetrics {
    private var start = ProcessInfo.processInfo.systemUptime
    private var frames = 0, fields = 0, solves = 0, steps = 0
    private var passes = 0
    private var busy = 0.0
    private var stepCost = 0.0, renderCost = 0.0
    // Solve and paint overlap. Amortize the handoff across roughly one
    // display interval, allowing slower draws to finish before the next copy.
    var batch: Int {
        let ticks = SnapshotCadence.ticksPerInterval
        guard stepCost > 0 else { return ticks }
        let intervalCost = stepCost * Double(ticks)
        let budget = max(SnapshotCadence.targetSeconds, renderCost * SnapshotCadence.renderMargin)
        let requested = (budget / intervalCost).rounded()
        let affordable = (SnapshotCadence.maximumSeconds / intervalCost).rounded(.down)
        let limit = Double(SnapshotCadence.maximumTicks / ticks)
        return Int(clamp(min(requested, affordable), 1, limit)) * ticks
    }
    func painted(seconds: Double) {
        renderCost = renderCost == 0 ? seconds : renderCost + SnapshotCadence.renderWeight * (seconds - renderCost)
    }
    private(set) var rates = FrameRates()
    private(set) var speed: Double?
    private(set) var line = "Measuring…"
    private(set) var detail = ""
    func didRender() { fields += 1 }
    func didPresent() { frames += 1 }
    func completed(_ count: Int, seconds: Double, gasPasses: Int = 0) {
        passes += gasPasses
        if count > 0 && seconds > 0 {
            let cost = seconds / Double(count)
            // Shrink immediately on an expensive solve. Grow more gradually
            // when the gas calms down to avoid oscillating between sizes.
            stepCost = cost >= stepCost ? cost : stepCost + SnapshotCadence.solveWeight * (cost - stepCost)
        }
        steps += count
        solves += 1
        busy += seconds
    }
    func sample(dt: Double) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = now - start
        guard elapsed >= 1 else { return false }
        let rate = Double(steps) / elapsed
        speed = rate * dt * 1000
        rates = FrameRates(ui: Double(frames) / elapsed, fields: Double(fields) / elapsed,
                           solves: Double(solves) / elapsed, speed: rate * dt * 1000, passes: Double(passes) / elapsed)
        let work = passes > 0 ? fmt(Double(passes) / elapsed, 0) + " gas passes/s" : fmt(rate, 0) + " steps/s"
        line =
            "UI " + fmt(Double(frames) / elapsed, 1) + " fps   Field " + fmt(Double(fields) / elapsed, 1)
            + " fps   Sim " + fmt(Double(solves) / elapsed, 1)
            + " fps\n" + work + "    " + fmt(rate * dt * 1000, 3) + " ms/s"
        if rate * dt > 0 && rate * dt < 1 { line += "   1/" + fmt(1 / (rate * dt), 0) + "×" }
        detail =
            "Presented Metal UI frames · field images generated · accepted physics batches · accepted gas passes or fixed steps · simulated ms per wall second"
        if busy > 0 {
            detail +=
                "\nWorker " + fmt(Double(steps) / busy, 0) + " steps/s · "
                + fmt(busy * 1000 / Double(solves), 2) + " ms per batch · base step " + fmt(dt * 1e9, 2) + " ns"
        }
        start = now
        frames = 0
        fields = 0
        solves = 0
        passes = 0
        steps = 0
        busy = 0
        return true
    }
}

struct SolverReadout: View {
    private enum HUD {
        static let section = "XY flow", volume = "XYZ flow", local = "XY + XYZ cavity"
        static let rateLines = 2
        static let space = "   ", step = "   Gas Δt ", ns = " ns", nsPerSecond = 1e9
    }
    @ObservedObject var s: Studio
    var body: some View {
        let e = s.e
        let running = s.playing && s.recording == nil
        let tag = e.design.spatial ? (e.design.ring.map { $0.whole ? HUD.volume : HUD.local } ?? HUD.section) : String()
        VStack(alignment: .leading, spacing: 4) {
            if s.showRates {
                if !tag.isEmpty {
                    let mode = running ? HUD.space + s.playbackModeLabel + HUD.space + String(s.playbackBatch) : String()
                    let fine = HUD.step + fmt(e.timeStep * HUD.nsPerSecond * e.cadence.lastFraction, 1) + HUD.ns
                    Text(tag + mode + fine).foregroundColor(.white.opacity(0.8))
                }
                if let a = e.design.ring, !a.whole {
                    let flow = e.annularFlow()
                    Text("Around seat " + fmt(abs(flow),3) + " g/s " + (abs(flow) < 0.0005 ? "" : flow > 0 ? "↑" : "↓")
                         + "   XYZ " + String(a.width) + " × " + String(a.rows) + " × " + String(2*a.layers+1))
                }
                if let display = CylinderReadout(e, compact: false) { display }
                if s.valveCamera || s.orbitCenter != nil || s.zoom >= 5 {
                    ForEach(e.design.guides.indices, id: \.self) { i in
                        let g = e.design.guides[i]
                        let a = e.slides[i]
                        if g.flex != nil {
                            Text(
                                g.id.shortID + "   " + fmt(a.inward * 1e6, 1) + " µm open   "
                                    + fmt(a.lipFlow, 3) + " g/s")
                        }
                    }
                    if let core = e.design.guides.indices.last(where: {
                        e.design.guides[$0].bondCircumference != nil
                    }) {
                        Text("Centre deflection   " + fmt(e.deflection(core) * 1e6, 1) + " µm")
                    }
                }
                Text(running ? s.metrics.line : (s.recording == nil ? "Paused" : "Replay"))
                    .lineLimit(HUD.rateLines).minimumScaleFactor(0.72)
            }
            if s.showStress {
                if e.design.settings.device?.tensile == true {
                    Text("Axial stress  " + fmt(e.materialState.stress) + " MPa")
                } else {
                    ForEach(e.design.guides.indices, id: \.self) { i in
                        let g = e.design.guides[i]
                        if let bond = g.spec.bond, g.flex == nil {
                            let shear = bond.material.shear * 0.1 * e.slides[i].shear * 1000 / bond.thickness
                            Text(g.id.shortID + "  ·  Elastic shear  " + fmt(shear, 3) + " MPa")
                        }
                    }
                }
            }
        }
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .foregroundColor(.white).padding(.horizontal, 9).padding(.vertical, 6)
        .background(Color.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 6))
        .help(s.metrics.detail)
    }
}
