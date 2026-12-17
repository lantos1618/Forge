import Foundation
import OneShotUI

private enum PaceControl {
    static let id = "rate"
    static let fastest = "Fastest · prioritise the solver"
    static let smooth = "Auto · smoother playback"
    static let custom = "Target speed…"
    static let customPrompt = "Simulated milliseconds per real second (1000 = real time)"
    static let confirm = "Set speed"
    static let invalid = "Enter a positive number in ms/s."
    static let fastestTip = "Run continuously with fewer redraws. Gas timesteps remain adaptive."
    static let smoothTip = "Adaptive gas timestep with frequent redraws."
    static let fixedTip = "Fixed ticks per update with automatic retries for stability."
    static let targetTip = "Requested and measured simulation speed. Amber means the solver is below target."
    static let target = "Target ", actual = "Now ", limited = "Limited "
    static let paused = "Paused", replay = "Replay", measuring = "Measuring…"
    static let unit = " ms/s", steps = " steps per update", tick = " / tick"
    static let format = "%.4g", shortFormat = "%.1e"
    static let belowTarget = 0.9
    static let warning = Ink(1, 0.72, 0.37)
    static let standardWidth = 99.0, compactWidth = 136.0, fullWidth = 166.0
    static let compactThreshold = 570.0, extraHeight = 4.0, inset = 6.0
    static let textInset = 25.0, line = 19.0, smallText = 10.0, text = 11.0
    static let maxDigits = 8

    static func display(_ value: Double) -> String {
        let number = String(format: format, value)
        return (number.count <= maxDigits ? number : String(format: shortFormat, value)) + unit
    }
    static func item(_ mode: PlaybackPace) -> String {
        switch mode {
        case .fastest: return fastest
        case .smooth: return smooth
        case .target: return custom
        case let .fixed(count): return String(count) + steps
        }
    }
}

struct Recording {
    let points: [Engine.Checkpoint]
    let samples: [Sample]
    let end: Int
}

extension Studio {
    var trace: [Sample] { recording?.samples ?? e.history }
    var timeRange: ClosedRange<Int> {
        let first = Int(((trace.first?.time ?? 0) / e.timeStep).rounded())
        let earliest = recording?.points.first?.step ?? e.checkpoints.first?.step ?? 0
        let end = recording?.end ?? e.steps
        return min(end, max(first, earliest))...end
    }
    // Keep the complete take while inspecting the past. Restore the preceding
    // checkpoint and integrate the remainder, never jumping to a future frame.
    func seek(_ requested: Int, pause: Bool = true) {
        guard !changed && live else { return }
        if pause { playing = false }
        let range = timeRange
        let t = max(range.lowerBound, min(requested, range.upperBound))
        if t == e.steps { return }
        if recording == nil {
            recording = Recording(points: e.checkpoints, samples: e.history, end: e.steps)
        }
        guard let take = recording, let point = take.points.last(where: { $0.step <= t }) else { return }
        e.checkpoints = take.points
        e.history = take.samples
        e.rewind(point.step)
        e.advance(t - point.step)
        if t == take.end { recording = nil }
        render()
    }
    func jog(_ delta: Int) {
        playing = false
        if delta > 0 && recording == nil {
            if live && !changed && e.failure == nil { run(delta) }
        } else {
            seek(e.steps + delta)
        }
    }
    func branch() {
        playbackEpoch &+= 1
        if recording != nil {
            recording = nil
            marks.removeAll { $0 > e.steps }
        }
    }
    func setTarget(_ value: Double) {
        branch()
        e.setManual(value)
        render()
    }
    func mark() {
        if marks.contains(e.steps) {
            marks.removeAll { $0 == e.steps }
        } else {
            marks.append(e.steps)
            marks.sort()
        }
    }
}

extension Workspace {
    private func choosePace() {
        let selected = s.playbackPace
        let target = selected.requested ?? PlaybackPace.realTime
        let modes: [PlaybackPace] = (e.design.spatial ? [.fastest, .smooth, .target(target)] : [])
            + PlaybackPace.fixedChoices
        popup(modes.map(PaceControl.item), current: modes.firstIndex(of: selected)) { index in
            let mode = modes[index]
            if case let .target(value) = mode {
                guard let text = self.ask(PaceControl.customPrompt, String(value), PaceControl.confirm) else { return }
                guard let requested = PlaybackPace.parseTarget(text) else {
                    self.showInfo(PaceControl.invalid)
                    return
                }
                self.s.selectPace(.target(requested))
            } else {
                self.s.selectPace(mode)
            }
        }
    }
    private func paceButton(_ r: Rect) {
        let mode = s.playbackPace
        let title: String, tip: String
        switch mode {
        case .fastest: title = mode.label; tip = PaceControl.fastestTip
        case .smooth: title = mode.label; tip = PaceControl.smoothTip
        case .target: title = String(); tip = PaceControl.targetTip
        case let .fixed(count): title = String(count) + PaceControl.tick; tip = PaceControl.fixedTip
        }
        button(PaceControl.id, r, title, .chevronDown, tip: tip) { self.choosePace() }
        guard let requested = mode.requested else { return }
        let actual = s.recording == nil && s.playing ? s.playbackSpeed : nil
        let limited = actual.map { $0 < requested * PaceControl.belowTarget } ?? false
        let idle = s.recording != nil ? PaceControl.replay : s.playing ? PaceControl.measuring : PaceControl.paused
        let status = actual.map { (limited ? PaceControl.limited : PaceControl.actual) + PaceControl.display($0) } ?? idle
        let font = r.width < PaceControl.fullWidth ? PaceControl.smallText : PaceControl.text
        let x = r.x + PaceControl.inset, w = r.width - PaceControl.textInset
        label(PaceControl.target + PaceControl.display(requested), x, r.y, w, .text, font, mono: true)
        label(status, x, r.y + PaceControl.line, w, limited ? PaceControl.warning : .muted, font, mono: true)
    }
    var visibleSteps: ClosedRange<Int> {
        if let range = scrubRange { return range }
        let full = s.timeRange
        let length = full.upperBound - full.lowerBound
        var span = min(length, max(16, Int((Double(length) / pow(2.0, zoomLevel)).rounded())))
        if e.design.settings.device?.scene != nil, e.design.signals.indices.contains(metric - 4),
            let window = e.design.signals[metric - 4].window
        {
            span = min(span, max(1, Int(min(Double(length), window / e.timeStep))))
        }
        let start = min(max(full.lowerBound, s.e.steps - span / 2), full.upperBound - span)
        return start...(start + span)
    }
    func timeline(_ r: Rect) {
        let can = s.live && !s.changed && e.failure == nil
        let x = r.x
        let y = r.y
        let w = r.width
        let end = x + w
        let range = visibleSteps
        let left = x + 57
        let width = w - 83
        draw(.fill(r, .rail))
        rule(x, y, w)
        let b = y + 8
        let device = e.design.settings.device
        let indexed = device?.indexed == true
        let spatial = e.design.spatial
        let dt = e.timeStep
        let useMS = spatial && Double(range.upperBound) * dt >= 0.001
        let seconds = device?.heaterWatts != nil || device?.scene != nil
        let scale = seconds ? 1.0 : (useMS ? 1e3 : 1e6)
        let suffix = seconds ? " s" : (useMS ? " ms" : " µs")
        let time = indexed ? String(e.steps) : fmt(Double(e.steps) * dt * scale, useMS ? 4 : 2)
        let ink = Ink(0.81, 0.84, 0.89)
        // Five compact controls. The first frame is distinct from Reset.
        func stepButton(
            _ id: String, _ index: Int, _ tip: String, _ enabled: Bool, _ action: @escaping () -> Void
        ) {
            let box = Rect(x + 9 + Double(index) * 32, b, 31, 31)
            if enabled { button(id, box, "", nil, .ghost, tip: tip, action) }
            let center = box.x + 15.5
            let sign = index < 2 ? -1.0 : 1.0
            let color = enabled ? ink : Ink(0.36, 0.4, 0.45)
            let xx = center + (index == 0 || index == 4 ? -sign : sign)
            draw(
                .triangleStrip(
                    [
                        UIChartVertex(xx - 4 * sign, b + 10), UIChartVertex(xx - 4 * sign, b + 21),
                        UIChartVertex(xx + 4 * sign, b + 15.5),
                    ], color))
            draw(.fill(Rect(center + sign * (index == 0 || index == 4 ? 5.5 : -6.0) - 1, b + 10, 2, 11), color))
        }
        stepButton("start", 0, "First recorded frame", can && e.steps > s.timeRange.lowerBound) {
            self.s.seek(self.s.timeRange.lowerBound)
        }
        stepButton("back", 1, "Back one step", can && e.steps > s.timeRange.lowerBound) { self.s.jog(-1) }
        button(
            "run", Rect(x + 73, b, 31, 31), "", s.playing ? .pause : .play, .ghost, on: s.playing, enabled: can,
            tip: "Play or pause   Space"
        ) { self.s.playing.toggle() }
        stepButton(
            "step", 3,
            indexed ? "Forward one step" : "Forward one step   " + fmt(dt * 1e9, 0) + " ns",
            can
        ) { self.s.jog(1) }
        stepButton("latest", 4, "Last recorded frame", can && s.recording != nil) {
            self.s.seek(self.s.timeRange.upperBound)
        }
        button("reset", Rect(x + 171, b, 30, 31), "", .refresh, tip: "Reset simulation and clear history") {
            self.s.reset()
        }
        let targeted = s.playbackPace.requested != nil
        let rateWidth = targeted ? (w < PaceControl.compactThreshold ? PaceControl.compactWidth : PaceControl.fullWidth)
            : PaceControl.standardWidth
        let availableWidth = w - (rateWidth - PaceControl.standardWidth)
        let zoomWidth = availableWidth >= 645 ? 137.0 : 0.0
        let showMarks = availableWidth > 705
        let clockWidth = availableWidth - zoomWidth - (showMarks ? 229 : 145) - 216
        let stacked = clockWidth < 266
        draw(.fill(Rect(x + 208, b + 6, 1, 19), .line))
        button(
            "seek", Rect(x + 216, stacked ? y + 3 : b, 130, stacked ? 20 : 30), "", nil, .ghost, enabled: can,
            tip: indexed ? "Go to step" : "Go to time in" + suffix
        ) {
            self.s.playing = false
            guard let input = self.ask(indexed ? "Go to step" : "Go to time in" + suffix, time, "Go"),
                let n = Double(input), n.isFinite
            else { return }
            let limits = self.s.timeRange
            let t = clamp(indexed ? n : n / scale / dt, Double(limits.lowerBound), Double(limits.upperBound))
            self.s.seek(Int(t.rounded()))
        }
        let simulation = indexed ? "Step " + time : "Sim " + time + suffix
        let elapsed = "Real " + RunClock.display(s.wallClock.seconds())
        label(simulation, x + 222, stacked ? y + 4 : b + 6, 129, .blue, stacked ? 11 : 12, mono: true)
        label(elapsed, x + (stacked ? 222 : 353), stacked ? y + 24 : b + 6, 124, .text,
              stacked ? 11 : 12, mono: true)
        let speed = spatial && s.playing && s.recording == nil ? s.playbackSpeed : nil
        if clockWidth >= 374 && !indexed && !targeted {
            let status =
                speed.map { fmt($0, 3) + " ms/s" }
                ?? (s.recording == nil ? "Step " + String(e.steps) : "Replay")
            label(status, x + 483, b + 6, 105, .muted, 11, mono: true)
        }
        if zoomWidth > 0 {
            button("lessTime", Rect(end - 138, b, 28, 30), "−", tip: "Zoom out") {
                self.zoomLevel = max(0, self.zoomLevel - 1)
            }
            slider("timeZoom", "Timeline zoom", Rect(end - 110, b + 1, 70, 28), zoomLevel / 6) { v, _ in
                self.zoomLevel = 6 * v
                self.refresh()
            }
            button("moreTime", Rect(end - 40, b, 28, 30), "+", tip: "Zoom in") {
                self.zoomLevel = min(6, self.zoomLevel + 1)
            }
        }
        let edge = x + availableWidth - zoomWidth
        let padding = targeted ? PaceControl.extraHeight : 0
        paceButton(Rect(edge - 110, b - padding, rateWidth, 31 + 2 * padding))
        button(
            "marker", Rect(edge - 145, b, 32, 31), "", s.marks.contains(e.steps) ? .pinFilled : .pin,
            on: s.marks.contains(e.steps), enabled: can, tip: "Toggle marker   M"
        ) { self.s.mark() }
        if showMarks {
            let available = s.marks.filter { s.timeRange.contains($0) }
            button(
                "markers", Rect(edge - 229, b, 80, 31), "Marks", .chevronDown, enabled: !available.isEmpty,
                tip: "Jump to marker"
            ) {
                self.popup(
                    available.map { indexed ? String($0) : fmt(Double($0) * dt * scale) + suffix },
                    current: available.firstIndex(of: self.e.steps)
                ) { self.s.seek(available[$0]) }
            }
        }
        rule(x, y + 49, w)
        let line = y + 55
        dockGrip(.timeline, Rect(x + 5, line, 20, 30))
        let special =
            device?.plotNames
        if special == nil && metric >= 4 + e.design.signals.count { metric = 0 }
        let tension = device?.tensile == true
        if device?.scene != nil {
            let signals = e.design.signals
            let plotted = signals.indices.filter { signals[$0].plot == true }
            let ids = plotted.isEmpty ? Array(signals.indices) : plotted
            if !ids.contains(metric - 4) { metric = ids[0] + 4 }
            let names = ids.map { signals[$0].title ?? signals[$0].name }
            if ids.count <= 4 {
                tabs(
                    names, "physical", ids.firstIndex(of: metric - 4) ?? 0,
                    Rect(x + 25, line, min(w - 35, 425), 30)
                ) { self.metric = 4 + ids[$0] }
            } else {
                button(
                    "signals", Rect(x + 25, line, 185, 30), signals[metric - 4].title ?? "Measurements",
                    .chevronDown
                ) {
                    self.popup(names, current: ids.firstIndex(of: self.metric - 4)) {
                        self.metric = 4 + ids[$0]
                    }
                }
            }
        } else if let special {
            metric = max(4, min(3 + special.count, metric))
            tabs(
                special, "solid", metric - 4,
                Rect(x + 25, line, 305, 30)
            ) { self.metric = 4 + $0 }
        } else {
            tabs(
                ["Pressure", spatial ? "Force" : "Flow", "Travel", "Density"], "plot", metric < 4 ? metric : -1,
                Rect(x + 25, line, 305, 30)
            ) { self.metric = $0 }
        }
        if device?.scene == nil && special == nil && !e.design.signals.isEmpty
            && (metric != 1 || w >= 618 || e.design.ports.isEmpty)
        {
            let names = e.design.signals.map(\.name)
            button(
                "signals", Rect(x + 337, line, 105, 30), metric >= 4 ? names[metric - 4] : "Measures",
                .chevronDown, on: metric >= 4
            ) {
                self.popup(names, current: self.metric >= 4 ? self.metric - 4 : nil) { self.metric = 4 + $0 }
            }
        }
        if metric == 1 && !e.design.ports.isEmpty {
            button(
                "port", Rect(end - 158, line, 142, 29), "Port  ·  " + e.design.ports[s.port].name.shortID,
                .chevronDown, tip: "Choose flow port"
            ) {
                self.popup(self.e.design.ports.map(\.name), current: self.s.port) { self.s.port = $0 }
            }
        }
        let a = Rect(left, y + 167, width, r.height - 180)
        let ruler = y + 111
        regions["plot"] = Rect(left, ruler, width, r.y + r.height - ruler)
        let total = Double(max(1, range.upperBound - range.lowerBound))
        let start = Double(range.lowerBound)
        func pos(_ step: Double) -> Double { left + width * clamp((step - start) / total) }
        let head = pos(Double(e.steps))
        draw(.fill(Rect(x, ruler, w, r.height - 111), .canvas))
        rule(x, ruler, w)
        let divisions = w >= 750 ? 8 : 4
        for i in 0...divisions * 5 {
            let f = Double(i) / Double(divisions * 5)
            let xx = left + f * width
            let big = i % 5 == 0
            draw(.fill(Rect(xx, a.y - 27 - (big ? 9 : 4), 1, big ? 9 : 4), .stroke))
            if big {
                let step = start + total * f
                if i == 0 || total >= Double(divisions) {
                    let text =
                        indexed
                        ? fmt(step, 0)
                        : fmt(step * dt * scale, useMS ? (total < 150 ? 4 : 3) : (total < 150 ? 2 : 1))
                    draw(.centerText(Rect(min(xx - 32, end - 65), ruler + 2, 64, 17), text, 10, .muted, true))
                }
                draw(.fill(Rect(xx, a.y, 1, a.height), .line))
            }
        }
        draw(.fill(Rect(left, a.y - 28, width, 1), .stroke))
        draw(.fill(Rect(left, a.y - 28, head - left, 1), .blue))
        for mark in s.marks where range.contains(mark) {
            let xx = pos(Double(mark))
            draw(.rounded(Rect(xx - 3, a.y - 37, 7, 9), 2, Ink(1, 0.7, 0.24)))
        }
        // Classify each recorded sample, so the lane reflects the solved state.
        func phase(_ row: Sample) -> (String, Ink) {
            let teal = Ink(0.13, 0.36, 0.35)
            let blue = Ink(0.16, 0.30, 0.46)
            let grey = Ink(0.21, 0.24, 0.30)
            let copper = Ink(0.50, 0.29, 0.13)
            if spatial
                && !e.design.guides.contains(where: {
                    $0.spec.motorForce != nil || $0.spec.servo != nil || $0.spec.manualForce != nil
                })
            {
                return ("Pressure driven", teal)
            }
            if spatial {
                let label =
                    e.design.actions.first(where: { $0.action == "manual" && $0.target == row.opening })?.label
                    ?? (fmt(row.opening * 100, 0) + "%")
                return (label, row.opening < 0.5 ? blue : teal)
            }
            if let device, device.viscous { return ("Viscous flow", teal) }
            if device?.venturi == true { return row.opening < 0.5 ? ("Converging", blue) : ("Diverging", teal) }
            if device?.wave == true {
                return row.channels[0] == 1
                    ? ("Fresh", grey) : (row.channels[3] < 95 ? ("Reaction", copper) : ("Products", teal))
            }
            if device?.scene != nil { return ("Scene", teal) }
            if device?.heaterWatts != nil {
                if row.channels[2] >= 100 { return ("Liquid", copper) }
                return row.channels[2] > 0 ? ("Melting", teal) : ("Solid", blue)
            }
            if tension {
                if row.channels[3] >= 100 { return ("Separated", copper) }
                if row.channels[2] > 0 && row.channels[0] < 0.00001 { return ("Unloaded", grey) }
                if row.channels[3] > 0 { return ("Softening", copper) }
                return row.channels[2] > 0 ? ("Yielding", teal) : ("Elastic", blue)
            }
            if e.design.settings.device?.reactor == true {
                return row.opening < 0.5 ? ("Reactant > 50%", blue) : ("Product ≥ 50%", teal)
            }
            if e.design.spool != nil {
                if row.portFractions[0] > 0 { return ("Supply", blue) }
                if row.portFractions[1] > 0 { return ("Exhaust", teal) }
                return ("Shut", grey)
            }
            let opening = e.design.ports.isEmpty ? row.opening : row.portFractions[0]
            if opening < 0.001 { return ("Closed", grey) }
            return opening < 0.995 ? ("In motion", blue) : ("Open", teal)
        }
        let lane = a.y - 25
        let rows = s.trace
        let stateRows = rows.filter { $0.time / dt >= start - 0.01 && $0.time / dt <= start + total + 0.01 }
        label(
            spatial
                && e.design.guides.contains(where: {
                    $0.spec.motorForce != nil || $0.spec.manualForce != nil || $0.spec.servo != nil
                })
                ? "Input" : "State", x + 9, lane + 1, 44, .muted, 10)
        var at = left
        var state = phase(stateRows.first ?? e.sample)
        func segment(_ until: Double) {
            let size = until - at
            if size > 1 { draw(.rounded(Rect(at, lane, size - 1, 20), 3, state.1)) }
            if size > Double(state.0.count * 6 + 14) { label(state.0, at + 7, lane + 1, size - 12, .text, 10) }
            at = until
        }
        for frame in stateRows {
            let next = phase(frame)
            if next.0 != state.0 {
                segment(pos(frame.time / dt))
                state = next
            }
        }
        segment(left + width)

        let t = (start + (cursor ?? 0) * total) * dt
        let row = cursor == nil ? e.sample : (stateRows.min { abs($0.time - t) < abs($1.time - t) } ?? e.sample)
        let gas = metric == 0 || metric == 3
        let motion = spatial && (metric == 1 || metric == 2)
        let n = motion ? e.slides.count : (gas ? e.design.gases.count : 1)
        let unit =
            motion
            ? (metric == 1 ? "N" : "mm")
            : metric >= 4
                ? (special == nil ? e.design.signals[metric - 4].unit : device!.chartUnits[metric - 4])
                : ["bar abs", "g/s", "%", "kg/m³"][metric]
        let colours = [
            Ink(0.4, 0.71, 1), Ink(0.97, 0.71, 0.41), Ink(0.39, 0.79, 0.69), Ink(0.7, 0.63, 0.94),
            Ink(0.98, 0.54, 0.59), Ink(0.85, 0.81, 0.47), Ink(0.55, 0.82, 0.9), Ink(0.81, 0.84, 0.89),
        ]
        func value(_ a: Sample, _ i: Int) -> Double {
            if motion {
                guard a.slides.indices.contains(i) else { return 0 }
                if metric == 1 { return a.slides[i].gasDrive }
                return (e.design.guides[i].flex == nil ? a.slides[i].x : a.slides[i].inward) * 1000
            }
            switch metric {
            case 0: return a.pressure[i]
            case 1: return a.flow[s.port]
            case 2: return a.opening * 100
            case 3: return a.density[i]
            default: return a.channels[metric - 4]
            }
        }
        let solo = gas && n > 1 ? e.design.gases.firstIndex { $0.name == isolatedGas } : nil
        let lw = min(156, (w - 100) / Double(max(n, 1)))
        for i in 0..<n {
            let px = x + 18 + Double(i) * lw
            let name =
                motion
                ? e.design.guides[i].id.shortID
                : gas
                    ? e.design.gases[i].displayName
                    : (metric >= 4
                        ? (special?[metric - 4] ?? e.design.signals[metric - 4].title
                            ?? e.design.signals[metric - 4].name)
                        : (metric == 2
                            ? "Travel"
                            : (e.design.ports.isEmpty ? "No port" : e.design.ports[s.port].name.shortID)))
            let active = solo == nil || solo == i
            if gas && n > 1 {
                let id = e.design.gases[i].name
                button("plotGas" + String(i), Rect(px - 5, y + 87, lw - 2, 22),
                       on: solo == i, tip: solo == i ? "Show all regions" : "Focus on " + name) {
                    self.isolatedGas = self.isolatedGas == id ? nil : id
                }
            }
            draw(.ellipse(Rect(px, y + 95, 6, 6), active ? colours[i] : .muted))
            label(
                name + "  "
                    + (device?.scene != nil
                        ? String(format: "%.5g", value(row, i))
                        : fmt(value(row, i), device?.viscous == true ? 5 : 2)),
                px + 12, y + 89, lw - 14,
                active ? .text : .muted, 11)
        }
        label(unit, end - 80, y + 89, 65, .muted, 11, right: true)
        var hi = metric == 2 && !spatial ? 100.0 : (device?.scene == nil ? 0.001 : 1e-9)
        var lo = 0.0
        if let solo {
            // A high-pressure supply can flatten every other trace. Fit the
            // selected gas to the visible time span, keeping the physical units.
            lo = value(e.sample, solo)
            hi = lo
            for sample in stateRows {
                let v = value(sample, solo)
                lo = min(lo, v)
                hi = max(hi, v)
            }
            let pad = max(0.02, 0.05 * (hi - lo), 0.0005 * hi)
            lo = max(0, lo - pad)
            hi += pad
        } else {
            for sample in stateRows + [e.sample] {
                for i in 0..<n {
                    let v = value(sample, i)
                    hi = max(hi, v * 1.05)
                    lo = min(lo, v * 1.05)
                }
            }
        }
        let domain = UIPlotDomain([], range: lo...hi)
        func py(_ v: Double) -> Double { a.y + a.height * (1 - clamp(domain.fraction(v))) }
        let ticks = domain.ticks
        for (i, v) in ticks.enumerated() {
            if a.height < Double(ticks.count) * 16 && i % 2 == 1 { continue }
            rule(left, py(v), width)
            label(String(format: solo == nil ? "%.3g" : "%.5g", v), x + 1, py(v) - 9, 42, .muted, 10, mono: true, right: true)
        }
        for i in 0..<n where solo == nil || solo == i {
            var vertices = [UIChartVertex]()
            for sample in stateRows {
                let xx = pos(sample.time / dt)
                let yy = py(value(sample, i))
                vertices.append(.init(xx, yy - 1))
                vertices.append(.init(xx, yy + 1))
            }
            if vertices.count >= 4 { draw(.triangleStrip(vertices, colours[i])) }
            draw(.ellipse(Rect(pos(row.time / dt) - 3, py(value(row, i)) - 3, 6, 6), colours[i]))
        }
        if let cursor {
            let xx = left + cursor * width
            draw(.fill(Rect(xx, a.y, 1, a.height), .muted))
            label(
                indexed ? fmt(t / dt, 0) : fmt(t * scale) + suffix, clamp(xx + 6, left, end - 90), a.y + 4, 84,
                .text, 10, mono: true)
        }
        draw(.fill(Rect(head - 0.8, a.y - 36, 1.6, a.height + 37), .blue))
        draw(.rounded(Rect(head - 5, a.y - 38, 10, 8), 2, .blue))
    }
}
