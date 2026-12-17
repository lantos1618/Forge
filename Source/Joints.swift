import AppKit
import OneShotUI

extension Workspace {
    func muteSelection(after first: Int) {
        for i in first..<list.commands.count {
            switch list.commands[i] {
            case .rounded(let r, let a, let ink) where ink == .selected:
                list.commands[i] = .rounded(r, a, .rail)
            case .text(let r, let str, let size, let ink, let mono) where ink == .accent:
                list.commands[i] = .text(r, str, size, .text, mono)
            default: break
            }
        }
    }
    func explorer(_ w: Double, _ h: Double, at origin: Double) {
        draw(.fill(Rect(origin, 0, w, h), .rail))
        dockGrip(.files, Rect(origin + 7, 6, w - 113, 35))
        label(project?.root.lastPathComponent ?? "Files", origin + 28, 15, w - 135, .text, 13)
        button("folder", Rect(origin + w - 102, 8, 30, 30), "", .folder, tip: "Open folder…") {
            self.choose(true)
        }
        button("refresh", Rect(origin + w - 71, 8, 29, 30), "", .refresh, tip: "Refresh files   ⌘R") {
            self.refreshFiles()
        }
        button("new", Rect(origin + w - 40, 8, 30, 30), "", .add, tip: "New file or folder…") {
            self.popup(["New design…", "New folder…"]) {
                if $0 == 0 { self.save(new: true) } else { self.newFolder() }
            }
        }
        viewPicker(origin + 10, 46, w - 20)
        let split = clamp(widths["files"] ?? 165, 147, h - 356)
        let r = Rect(origin + 8, 82, w - 16, split - 89)
        regions["files"] = r
        files.prepare(in: r, viewport: r, at: now, reducedMotion: true)
        if let id = selectFile {
            selectFile = nil
            let key = files.rowID(id, prefix: "files")
            files.focus(key, prefix: "files", at: now)
            files.activate(key, prefix: "files", at: now)
            _ = files.takeEffects()
        }
        let initial = list.commands.count
        files.draw(id: "files", hovered: hover, into: &list)
        if project?.id(s.file) == nil && focusTree != "files" { muteSelection(after: initial) }
        if files.totalHeight == 0 { label("No design files", origin + 16, 89, w - 32, .muted) }
        divider("files", "Files height", Rect(origin + 0, split - 3, w, 7), split, 165, 147...(h - 356))
        let study = e.design.settings.device
        if study?.plotNames != nil || study?.scene != nil {
            label(
                study?.tensile == true ? "Specimen" : "Measurements", origin + 16, split + 15, w - 32, .text, 13
            )
        } else {
            tabs(["Assembly", "Joints"], "inspect", joints ? 1 : 0, Rect(origin + 9, split + 7, w - 18, 33)) {
                self.joints = $0 == 1
            }
            if joints {
                jointPanel(Rect(origin + 0, split + 48, w, h - split - 48))
                return
            }
        }
        let manual: Bool
        if case .manual = e.design.drive {
            manual = e.design.settings.device == nil && !e.design.ports.isEmpty
        } else {
            manual = false
        }
        let motor = e.design.guides.first { $0.spec.motorForce != nil }
        let generator = e.design.settings.generator
        let liveRows = (motor == nil ? 0 : 1) + (generator == nil ? 0 : 2)
        let controls = e.design.knobs.count + e.design.actions.count + (manual ? 1 : 0) + liveRows
        let paired = e.design.spatial && e.design.actions.count == 2
        let desiredHeight = min(
            paired ? 364 : (controls > 4 ? 204 : 164), Double(controls - (paired ? 1 : 0)) * 32 + 42)
        let bh = min(desiredHeight, h - split - (s.part == nil ? 100 : 169))
        let bottom = h - (controls == 0 ? 0 : bh)
        let end = bottom - (s.part == nil ? 0 : 69)
        let area = Rect(origin + 8, split + 49, w - 16, max(42, end - split - 54))
        if partsSource != s.committed {
            partsSource = s.committed
            let all = e.design.parts.sorted { $0.moving && !$1.moving }
            func branch(_ members: [Part], prefix: String) -> [UIVirtualTree.Node] {
                var children = [String: [Part]]()
                var result = [UIVirtualTree.Node]()
                for p in members {
                    let local = p.id.dropFirst(prefix.count)
                    if let dot = local.firstIndex(of: ".") {
                        children[String(local[..<dot]), default: []].append(p)
                    } else {
                        result.append(
                            .init(
                                p.id, String(local),
                                icon: p.kind == "diaphragm" ? .stream : (p.moving ? .pin : .workspace)))
                    }
                }
                for name in children.keys.sorted() {
                    let full = prefix + name
                    result.append(
                        .init("@" + full, name, children: branch(children[name]!, prefix: full + ".")))
                }
                return result
            }
            let nodes = branch(all, prefix: "")
            let opened = Set(nodes.filter { $0.children != nil }.prefix(1).map(\.id))
            parts = UIVirtualTree(
                nodes: nodes, defaultExpanded: opened,
                compact: true, lines: true, ariaLabel: "Assembly")
            lastFocus = ""
            knobScroll = 0
            jointScroll = 0
        }
        regions["parts"] = area
        parts.prepare(in: area, viewport: area, at: now, reducedMotion: true)
        if lastFocus != s.focus {
            lastFocus = s.focus
            if let p = s.part {
                for dot in p.id.indices where p.id[dot] == "." {
                    let group = "@" + p.id[..<dot]
                    if !parts.expanded.contains(group) {
                        let row = parts.rowID(group, prefix: "parts")
                        parts.focus(row, prefix: "parts", at: now)
                        parts.activate(row, prefix: "parts", at: now)
                    }
                }
                let row = parts.rowID(p.id, prefix: "parts")
                parts.focus(row, prefix: "parts", at: now)
                parts.activate(row, prefix: "parts", at: now)
                _ = parts.takeEffects()
            }
        }
        let first = list.commands.count
        if let scene = study?.scene {
            var y = area.y + 4
            for (i, g) in e.design.signals.enumerated() where y + 22 < area.y + area.height {
                let value = String(format: "%.5g", e.sample.channels[i]) + " " + g.unit
                label(g.title ?? g.name, origin + 14, y, w * 0.46, .text, 12)
                label(value, origin + w * 0.43, y, w * 0.57 - 14, .blue, 11, mono: true, right: true)
                y += 24
            }
            rule(origin, y + 3, w)
            y += 14
            for b in scene.bodies where y + 20 < area.y + area.height {
                label(b.id, origin + 14, y, w * 0.48, .text, 12)
                label(b.material, origin + w * 0.5, y, w * 0.5 - 14, .muted, 11, right: true)
                y += 21
            }
        } else if let device = study, device.diagram, let names = device.plotNames {
            label(device.sensorTitle, origin + 16, area.y + 5, w - 32, .blue)
            for (i, name) in names.enumerated() where area.height > 50 + Double(i) * 24 {
                let y = area.y + 33 + Double(i) * 24
                label(name, origin + 16, y, 76, .muted)
                label(
                    fmt(e.sample.channels[i], device.viscous ? 5 : 3) + " " + device.chartUnits[i], origin + 90,
                    y,
                    w - 106, .text, 11, mono: true, right: true)
            }
        } else if let device = e.design.settings.device, device.tensile {
            label(device.alloy ?? "Specimen", origin + 16, area.y + 4, w - 32, .blue)
            label(
                device.heaterWatts == nil ? "Uniaxial tension" : "Insulated gauge", origin + 16, area.y + 28,
                w - 32, .muted)
            for (i, signal) in e.design.signals.enumerated() where area.height > 82 + Double(i) * 23 {
                label(signal.name, origin + 16, area.y + 58 + Double(i) * 23, 96, .muted)
                label(
                    fmt(e.sample.channels[i]) + " " + signal.unit, origin + 97, area.y + 58 + Double(i) * 23,
                    w - 115,
                    .text, 11, mono: true, right: true)
            }
        } else if parts.totalHeight > 0 {
            parts.draw(id: "parts", hovered: hover, into: &list)
        }
        if s.focus.isEmpty {
            muteSelection(after: first)
        }
        if parts.totalHeight == 0 && study?.plotNames == nil && study?.scene == nil {
            label("Draw a component to begin.", origin + 16, area.y + 11, w - 30, .muted)
        }
        if let p = s.part {
            rule(origin, end, w)
            label(p.id, origin + 15, end + 9, w - 85)
            label(
                "x " + fmt(p.x, 1) + "    y " + fmt(p.y, 1) + " mm", origin + 15, end + 34, w - 30, .muted, 11,
                mono: true)
            button(
                "rename", Rect(origin + w - 73, end + 5, 30, 29), "", .edit, enabled: !s.changed,
                tip: "Rename component or group"
            ) {
                if let name = self.ask("Rename component or group", self.s.draftName, "Rename") {
                    self.s.draftName = name
                    self.s.rename()
                }
            }
            if !p.id.contains(".") {
                button(
                    "remove", Rect(origin + w - 41, end + 5, 30, 29), "", .close, enabled: !s.changed,
                    tip: "Remove component"
                ) { self.s.deletePart() }
            }
        }
        guard controls > 0 else { return }
        rule(origin, bottom, w)
        label(
            e.design.actions.isEmpty && !manual ? "Parameters" : "Controls", origin + 16, bottom + 10, w - 30,
            .muted)
        if e.design.knobs.contains(where: { $0.unit == "bar" }) {
            button(
                "pressureUnit", Rect(origin + w - 93, bottom + 4, 82, 25), psiInputs ? "psi abs" : "bar abs",
                nil, .secondary, tip: "Switch pressure inputs between bar and psi absolute"
            ) {
                self.psiInputs.toggle()
                self.saveLayout()
            }
        }
        var start = paired ? 68.0 : 34.0
        if paired {
            for (i, a) in e.design.actions.enumerated() {
                button(
                    "user" + String(i),
                    Rect(origin + 14 + Double(i) * (w / 2 - 12), bottom + 33, w / 2 - 16, 28),
                    a.label + (a.key.map { "  " + $0.uppercased() } ?? ""), nil, .secondary,
                    on: a.target == e.manual, enabled: !s.changed && s.live
                ) { self.s.perform(a) }
            }
        }
        if let motor {
            let y = bottom + start
            label(motor.id.shortID, origin + 16, y + 5, 64)
            slider("motorTarget", "Slide target", Rect(origin + 78, y, w - 147, 28), e.manual) { f, _ in
                guard self.s.live && !self.s.changed else { return }
                self.s.setTarget(f)
            }
            label(fmt(100 * e.manual, 0) + "%", origin + w - 66, y + 5, 50, .blue, 12, mono: true, right: true)
            start += 32
        }
        if generator != nil {
            let y = bottom + start
            let on = e.generator.active
            label("Air generator", origin + 16, y + 5, w - 122)
            button(
                "generatorActive", Rect(origin + w - 104, y, 90, 28), on ? "Active   G" : "Off   G", nil,
                .secondary, on: on, enabled: s.live && !s.changed, tip: "Toggle air refill   G"
            ) { self.s.toggleGenerator() }
            if let source = generator, let k = e.design.gases.firstIndex(where: { $0.name == source.region }) {
                let now = e.sample.pressure[k]
                let status =
                    !on
                    ? "Off"
                    : !s.playing
                        ? "Paused"
                        : now >= e.generator.target * 0.9999 ? "At target" : fmt(e.generator.flow, 2) + " g/s"
                label("Tank  " + fmt(now, 2) + " bar", origin + 16, y + 35, w - 108, .text, 11, mono: true)
                label(status, origin + w - 100, y + 35, 84, on ? .blue : .muted, 11, mono: true, right: true)
                draw(.rounded(Rect(origin + 16, y + 53, w - 32, 3), 1.5, .line))
                draw(
                    .rounded(
                        Rect(origin + 16, y + 53, (w - 32) * clamp(now / e.generator.target), 3), 1.5, .accent))
            }
            start += 64
        }
        if liveRows > 0 {
            rule(origin + 13, bottom + start, w - 26)
            start += 5
        }
        let knobs = Rect(origin + 8, bottom + start, w - 16, bh - start)
        knobMax = max(0, Double(controls - liveRows - (paired ? 2 : 0)) * 32 - knobs.height)
        knobScroll = min(knobMax, knobScroll)
        regions["knobs"] = knobs
        draw(.clip(knobs))
        for (i, k) in e.design.knobs.enumerated() {
            let y = knobs.y + Double(i) * 32 - knobScroll
            if y + 31 < knobs.y || y > h { continue }
            let v = pendingKnob?.0 == k.name ? pendingKnob!.1 : k.value
            let title =
                generator == nil
                ? (e.design.settings.titles?[k.name] ?? k.name)
                : (k.name == "charge" ? "Initial" : (k.name == "target" ? "Refill to" : k.name))
            label(title, origin + 16, y + 5, 67)
            let usePsi = psiInputs && k.unit == "bar"
            let reading = usePsi ? v / Self.barPerPsi : v
            let unit = usePsi ? "psi" : k.unit
            let text =
                k.unit == "N/m" && v >= 1000
                ? String(format: "%.3g kN/m", v / 1000)
                : String(format: "%.4g", reading) + (unit == "1" ? "" : " " + unit)
            button(
                "input" + String(i), Rect(origin + w - 88, y, 80, 28), text,
                tip: k.unit == "bar"
                    ? (generator != nil && k.name == "target"
                        ? "Refill cutoff · G toggles the air generator"
                        : "Initial pressure · applies on your next Reset")
                    : k.unit == "1" ? "Enter a ratio" : "Enter a value in " + k.unit
            ) {
                guard !self.s.changed else { return }
                guard let raw = self.ask(k.name + "  " + unit, String(format: "%.12g", reading), "Apply") else {
                    return
                }
                guard let number = k.unit == "bar" ? Self.pressure(raw, psi: usePsi) : Double(raw),
                    number.isFinite,
                    let source = k.replacing(in: self.s.source, with: number)
                else {
                    self.s.message = "Enter a number or edit computed defaults in Code."
                    return
                }
                self.s.applyControl(source)
            }
            if let j = list.hits.indices.last { list.hits[j].rect = list.hits[j].rect.clipped(to: knobs) }
            let r = Rect(origin + 81, y, w - 171, 28)
            let useLog = k.lo > 0 && k.hi / k.lo > 50 && (k.unit == "bar" || k.unit == "g/s")
            let fraction = useLog ? log(v / k.lo) / log(k.hi / k.lo) : (v - k.lo) / (k.hi - k.lo)
            slider("knob" + String(i), k.name, r, fraction) { f, done in
                guard !self.s.changed else { return }
                var value = useLog ? k.lo * pow(k.hi / k.lo, f) : k.lo + (k.hi - k.lo) * f
                if f >= 1 { value = k.hi }
                if let step = self.e.design.settings.increments?[k.name], step > 0 {
                    value = clamp(k.lo + ((value - k.lo) / step).rounded() * step, k.lo, k.hi)
                }
                self.pendingKnob = done ? nil : (k.name, value)
                if done {
                    let before = self.s.committed
                    self.s.adjust(k, value)
                    if self.s.committed != before { self.s.undo.append(before) }
                }
                self.refresh()
            }
            if let j = list.hits.indices.last { list.hits[j].rect = list.hits[j].rect.clipped(to: knobs) }
        }
        if manual {
            let y = knobs.y + Double(e.design.knobs.count) * 32 - knobScroll
            label("Travel", origin + 16, y + 5, 65)
            slider("manual", "Target travel", Rect(origin + 81, y, w - 167, 28), e.manual) { v, _ in
                if self.s.live && !self.s.changed { self.s.setTarget(v) }
            }
            if let j = list.hits.indices.last { list.hits[j].rect = list.hits[j].rect.clipped(to: knobs) }
            label(fmt(e.manual * 100, 0) + "%", origin + w - 80, y + 5, 65, .text, 11, mono: true, right: true)
        }
        for (i, action) in e.design.actions.enumerated() where !paired {
            let y = knobs.y + Double(e.design.knobs.count + i + (manual ? 1 : 0)) * 32 - knobScroll
            if y + 30 < knobs.y || y > h { continue }
            button(
                "user" + String(i), Rect(origin + 15, y, w - 30, 28),
                action.label + (action.key.map { "    " + $0.uppercased() } ?? ""), nil, .secondary,
                on: action.action == "manual" && action.target == e.manual,
                enabled: !s.changed && s.live
            ) { self.s.perform(action) }
            if let j = list.hits.indices.last { list.hits[j].rect = list.hits[j].rect.clipped(to: knobs) }
        }
        draw(.unclip)
        if knobMax > 0 {
            let length = max(12, knobs.height * knobs.height / (knobs.height + knobMax))
            draw(
                .rounded(
                    Rect(origin + w - 7, knobs.y + (knobs.height - length) * knobScroll / knobMax, 3, length),
                    1.5, .muted))
        }
    }
    func jointPanel(_ rect: Rect) {
        let origin = rect.x
        regions["joints"] = rect
        draw(.clip(rect))
        var y = rect.y - jointScroll
        let w = rect.width
        func heading(_ str: String) {
            label(str, origin + 16, y + 6, w - 30, .blue, 13)
            y += 33
        }
        func row(_ name: String, _ number: String) {
            label(name, origin + 16, y, w * 0.49, .muted)
            label(number, origin + w * 0.48, y, w * 0.52 - 15, .text, 11, mono: true, right: true)
            y += 24
        }
        func bar(_ f: Double) {
            draw(.rounded(Rect(origin + 16, y, w - 32, 3), 1.5, .line))
            draw(.rounded(Rect(origin + 16, y, (w - 32) * clamp(f), 3), 1.5, .accent))
            y += 17
        }
        func sensor(_ a: Int, _ b: Int) {
            heading("Pressure inputs")
            for i in [a, b] { row(e.design.gases[i].displayName, fmt(e.sample.pressure[i], 3) + " bar") }
            row("Difference", fmt(e.sample.pressure[a] - e.sample.pressure[b], 3) + " bar")
        }
        if e.design.spatial {
            if e.design.settings.generator != nil {
                heading("Air generator · " + (e.generator.active ? "Active" : "Off"))
                row("Target", fmt(e.generator.target, 2) + " bar abs")
                row("Flow", fmt(e.generator.flow, 3) + " g/s")
                row("Air added", fmt(e.generator.injected * 1e6, 3) + " mg")
            }
            for (i, b) in e.design.guides.enumerated() {
                let a = e.slides[i]
                heading(b.id.shortID)
                if let material = b.spec.material {
                    row(material.name ?? "Material", fmt(b.spec.mass, 2) + " mg")
                    if b.parent == nil {
                        let total = e.design.guides.filter { $0.parent == i }.reduce(b.spec.mass) {
                            $0 + $1.spec.mass
                        }
                        row("Assembly mass", fmt(total, 2) + " mg")
                    }
                }
                row("Travel", fmt(a.x * 1000, 3) + " mm")
                row("Speed", fmt(a.speed) + " m/s")
                if let coil = b.spec.coil {
                    row("Length", fmt(coil.length(a.x), 3) + " mm")
                    row("Compression", fmt(coil.compression(a.x), 3) + " mm")
                }
                if b.spec.coil != nil || b.spec.spring != nil || b.spec.preload != nil {
                    row("Spring load", fmt(b.spec.springForce(a.x), 3) + " N")
                }
                if b.spec.motorForce != nil { row("Motor", fmt(a.motorLoad, 3) + " N") }
                if let push = b.spec.manualForce { row("Actuator", fmt(push * e.manual, 3) + " N") }
                if e.design.guides.contains(where: { $0.flex != nil && $0.parent == i }) {
                    row("Push right →", fmt(a.gasSides.x, 3) + " N")
                    row("Push left ←", fmt(a.gasSides.y, 3) + " N")
                    row("Lip contribution", fmt(a.skirtForce, 3) + " N")
                    row("Core reaction", fmt(a.elastic, 3) + " N")
                }
                if b.cylinder != nil {
                    row("Head side", fmt(a.cylinderBar.x, 3) + " bar")
                    row("Spring side", fmt(a.cylinderBar.y, 3) + " bar")
                    row("Rod tip", fmt(a.cylinderBar.z, 3) + " bar")
                    row("Damping", fmt(-(b.spec.damping ?? 0) * a.speed, 3) + " N")
                }
                row("Gas force", fmt(a.gasDrive, 3) + " N")
                if b.flex != nil {
                    row("Lip bend", fmt(a.bend * 180 / Double.pi, 1) + "°")
                    row("Inward travel", fmt(a.inward * 1000, 3) + " mm")
                    row("Lip flow", fmt(a.lipFlow, 3) + " g/s")
                    row("Gas moment", fmt(a.torque * 1000, 1) + " N·mm")
                } else if b.parent != nil {
                    row("Shear offset", fmt(1e6 * a.shear, 1) + " µm")
                    row("Elastic load", fmt(a.elastic, 3) + " N")
                }
                row("Stop reaction", fmt(a.contact, 3) + " N")
                bar(b.limit == 0 ? 0 : a.x / b.limit)
            }
            jointMax = max(0, y + jointScroll - rect.y - rect.height)
            draw(.unclip)
            return
        }
        if !e.design.signals.isEmpty {
            heading("Measurements")
            for (i, g) in e.design.signals.enumerated() {
                row(g.name, fmt(e.sample.channels[i]) + " " + g.unit)
            }
        }
        switch e.design.drive {
        case .slider(let j):
            sensor(j.a, j.b)
            heading("Slider · " + j.id)
            row("Gas force", fmt((e.sample.pressure[j.a] - e.sample.pressure[j.b]) * 1e5 * j.area, 3) + " N")
            row("Spring + preload", fmt(j.spring * e.lift + j.preload, 3) + " N")
            row("Damping", fmt(j.damping * e.velocity, 3) + " N")
            row("Speed", fmt(e.velocity) + " m/s")
            row("Position", fmt(e.lift * 1000) + " / " + fmt(j.stroke * 1000) + " mm")
        case .shuttle(let a, let b, let trip):
            sensor(a, b)
            heading("Shuttle")
            row("Trip", "±" + fmt(trip) + " bar")
        case .spring(let a, let b, _):
            sensor(a, b)
            heading("Spring")
            row("Lift", fmt(e.lift * 1000) + " mm")
        default: if e.design.settings.device == nil { heading(e.design.drive.name) }
        }
        row(e.design.settings.device?.reactor == true ? "Reacted" : "Travel", fmt(e.fraction * 100, 1) + "%")
        bar(e.fraction)
        if let device = e.design.settings.device {
            heading(device.kind.capitalized)
            if device.tensile {
                row("Specimen", device.alloy ?? "Metal")
                row("Stress", fmt(e.materialState.stress) + " MPa")
                row("Plastic strain", fmt(e.materialState.plastic * 100) + "%")
            } else if device.reactor {
                row("Temperature", fmt(e.design.temperature + 100 * e.fraction) + " K")
            } else {
                row("Position", fmt(e.lift * 1000) + " mm")
                row("Speed", fmt(e.velocity) + " m/s")
            }
        }
        if let a = e.design.spool {
            heading("Spool · " + a.body.id.shortID)
            row("Position", fmt(a.stroke * e.fraction) + " mm")
            row("Target", fmt(a.stroke * e.manual) + " mm")
            row("Transit", fmt(a.transit, 1) + " µs")
        }
        if let m = e.design.membrane {
            heading("Piston · " + m.id.shortID)
            row("Seal travel", fmt(e.seal.travel * 1000, 3) + " mm")
            row("Flex", fmt(e.seal.bow * 1000, 3) + " mm")
            row("Seat reaction", fmt(e.seal.contact, 3) + " N")
            row("Lip friction", fmt(e.seal.friction, 3) + " N")
            row("Pressure load", fmt(e.seal.load, 3) + " N")
            bar(e.actualTravel)
        }
        if !e.design.ports.isEmpty { heading("Port bindings") }
        for p in e.design.ports {
            let f = e.opening(p)
            row(p.name.shortID, fmt(f * 100, 1) + "%")
            if let b = e.design.links[p.name] {
                row(b.source, fmt(b.low, 1) + " → " + fmt(b.high, 1))
            } else {
                row("Route", p.route)
            }
            bar(f)
        }
        for body in e.bodies {
            heading("Hinge · " + (body.hinge.isEmpty ? "Bottom" : body.hinge))
            row(body.part.id, fmt(body.mg, 1) + " mg")
            row("Torque", fmt(body.torque * 1000, 3) + " mN·m")
            row(
                "Angle",
                fmt(body.angle * 180 / Double.pi, 1) + "° / " + fmt(body.limit * 180 / Double.pi, 0) + "°")
            bar(body.angle / body.limit)
        }
        if let groups = e.design.settings.pi, !groups.isEmpty {
            heading("Dimensionless groups")
            for (i, g) in groups.enumerated() {
                row("π " + String(i + 1), String(format: "%.5g", g.value))
                let str = g.powers.keys.sorted().map { $0 + "^" + String(format: "%.3g", g.powers[$0]!) }
                    .joined(separator: "  ")
                label(str, origin + 16, y, w - 32, .muted, 10, mono: true)
                y += 24
            }
        }
        jointMax = max(0, y + jointScroll - rect.y - rect.height)
        draw(.unclip)
    }
}
