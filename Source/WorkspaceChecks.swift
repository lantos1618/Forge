import AppKit
import OneShotUI

private enum SectionCheck {
    static let initialPace = "Open at initial state with adaptive Fastest playback"
    static let switchPace = "Switch pace during playback without seeking, pausing or resetting elapsed time"
    static let boost = "Emphasized air vectors leave still air blank"
    static let slowTarget = 0.05
    static let insideLip = CGPoint(x: 0.14, y: 0.15)
    static let outsideLip = CGPoint(x: 0.89, y: 0.50)
    static let supplyPorts = "Valve.SupplyPorts"
    static let missingPorts = "Missing sleeve supply ports"
    static let cellsPerUnit = 4.0
}

extension Workspace {
    /// Synthetic conversation for offline regression checks and preview capture only.
    func previewChanges() {
        guard preview else { return }
        chatOpen = true
        chat.reviewFirst = true
        chat.before = s.source
        chat.state.submit("Rename the tube to Coupler.")
        if case .send(let req) = chat.state.takeEffects().first {
            chat.state.receive(.start(), generation: req.generation)
            chat.state.receive(.textDelta("Proposed changes are ready for review."), generation: req.generation)
            chat.state.finish(generation: req.generation)
            _ = chat.state.takeEffects()
        }
        chat.pending = s.source.replacingOccurrences(of: "\"Tube\"", with: "\"Coupler\"")
        compose()
        diffY = diffMax
    }
    func exerciseWorkspace() throws {
        guard preview, let scratch, let project, let window else {
            throw EngineFailure("Missing test workspace")
        }
        defer { try? FileManager.default.removeItem(at: scratch) }
        func require(_ ok: Bool, _ reason: String) throws {
            if !ok { throw EngineFailure("Workspace check failed · " + reason) }
        }
        func click(_ value: String) throws {
            compose()
            if value.hasPrefix("files.row.") {
                files.focus(value, prefix: "files", at: now)
                compose()
            }
            guard
                let rect = list.hits.first(where: {
                    $0.value == value && $0.acceptsInput && $0.rect.height > 0 && $0.rect.width > 0
                })?.rect
            else { throw EngineFailure("No target " + value) }
            let p = NSPoint(x: rect.x + rect.width / 2, y: rect.y + rect.height / 2)
            try require(action(at: p) == value, "overlap " + value)
            guard
                let event = NSEvent.mouseEvent(
                    with: .leftMouseDown, location: convert(p, to: nil), modifierFlags: [], timestamp: now,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)
            else { throw EngineFailure("No click") }
            mouseDown(with: event)
            compose()
        }
        window.setContentSize(.init(width: 1220, height: 870))
        compose()
        try require(files.selectedID == "QEV.ts", "initial tree selection")
        try require(e.steps == 0 && s.adaptive && s.playbackPace == .fastest, SectionCheck.initialPace)
        try require(
            e.design.gases[1].bar == Double(QEVFixture.initialBar)
                && e.generator.target == Double(QEVFixture.initialBar) && !e.generator.active
                && e.design.settings.freeAirLOD == QEVFixture.lod, QEVFixture.unexpectedDefaults)
        try click("plotGas3")
        try require(isolatedGas == e.design.gases[3].name, "focus cylinder plot")
        try click("plotGas3")
        try require(isolatedGas == nil, "restore all gas traces")
        try click("run")
        s.tick()
        let deadline = Date().addingTimeInterval(5)
        while e.steps < 64 && Date() < deadline && s.playing {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        try require(e.steps >= 64 && e.failure == nil && s.playing && e.cadence.automatic && e.cadence.iterations < e.steps, "continuous playback")
        let atSwitch = e.steps, beforeSwitch = s.wallClock.seconds()
        for pace in [PlaybackPace.target(SectionCheck.slowTarget), .smooth, .fixed(32), .fastest] {
            s.selectPace(pace)
            compose()
            try require(s.playbackPace == pace && e.steps == atSwitch && s.playing &&
                        s.wallClock.seconds() >= beforeSwitch, SectionCheck.switchPace)
        }
        let normal = VelocityScale(peak: 100), boost = VelocityScale(peak: 100, emphasize: true)
        try require(boost.magnitude(0) == nil && (boost.magnitude(1) ?? 0) > (normal.magnitude(1) ?? 0),
                    SectionCheck.boost)
        try click("run")
        let paused = e.steps
        let elapsed = s.wallClock.seconds()
        try require(elapsed > 0, "wall clock during continuous playback")
        while s.framePending && Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        try require(!s.playing && !s.framePending && e.steps == paused, "discard in-flight frame on pause")
        try require(s.wallClock.seconds(at: now + 120) == elapsed, "wall clock excludes pause")
        s.seek(s.timeRange.lowerBound)
        s.playing = true
        try require(s.wallClock.seconds(at: now + 120) == elapsed, "wall clock excludes replay")
        s.seek(s.timeRange.upperBound, pause: false)
        try require(s.wallClock.seconds(at: now + 1) > elapsed, "clock resumes at live edge")
        s.reset()
        try require(s.wallClock.seconds() == 0, "wall clock cleared on reset")
        compose()
        if let cover = e.design.parts.first(where: { $0.id.contains(".Piston.") }) {
            s.pick(cover.id)
            compose()
            try require(parts.selectedID == cover.id, "nested assembly reveal")
            s.pick("")
        }
        func invokeMenu(_ title: String) throws {
            guard let action = menuLinks[title] else { throw EngineFailure("Missing menu action " + title) }
            action()
            compose()
        }
        try click("viewCode")
        try require(!editor.isHidden, "clickable code picker")
        try click("view3D")
        try require(s.model && !code, "clickable model picker")
        try click("view2D")
        try require(!s.model, "clickable section picker")
        try invokeMenu("3D")
        try require(s.model && s.surface != nil, "3D menu")
        try invokeMenu("Section")
        try require(!s.model && links["document"] == nil && links["mode2"] == nil, "section without header")
        func verifyPlacement() throws {
            let y = regions["plot"]!.y - 111
            for hit in list.hits where hit.acceptsInput {
                switch WorkspaceMap.home(hit.value) {
                case "Playback":
                    try require(hit.rect.y >= y && hit.rect.y < y + 49, "playback position " + hit.value)
                case "Measurements": try require(hit.rect.y >= y + 49, "plot position " + hit.value)
                case "Viewport", "Edit":
                    try require(hit.rect.y >= 0 && hit.rect.y < 43, "viewport position " + hit.value)
                default: break
                }
            }
        }
        try verifyPlacement()
        let first = s.file!
        func dragControl(_ id: String, to dest: NSPoint? = nil) throws {
            compose()
            guard let r = regions[id] ?? list.hits.first(where: { $0.value == id })?.rect else {
                throw EngineFailure("No drag target " + id)
            }
            let end = dest ?? NSPoint(x: r.x + r.width - 2, y: r.y + 13)
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
                let point = kind == .leftMouseDown ? NSPoint(x: r.x + 7, y: r.y + 13) : end
                guard
                    let event = NSEvent.mouseEvent(
                        with: kind, location: convert(point, to: nil), modifierFlags: [], timestamp: now,
                        windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1,
                        pressure: 1)
                else { throw EngineFailure("Drag event") }
                if kind == .leftMouseDown {
                    mouseDown(with: event)
                } else if kind == .leftMouseDragged {
                    mouseDragged(with: event)
                } else {
                    mouseUp(with: event)
                }
                compose()
            }
        }
        try require(
            !toolStrip.isHidden && toolItems.count == 6 && s.species.isEmpty, "section tools and air fields")
        toolStrip.selectedSegment = 2
        selectTool(toolStrip)
        try require(s.tool == .box, "rectangle tool")
        s.tool = .move
        s.setTarget(1)
        try dragControl("knob0")
        try require(
            abs(e.design.gases[1].bar - 300) < 0.001 && s.committed != s.baseline && e.manual == 1,
            "pressure drag to 300 bar")
        undoDesign()
        try require(
            s.committed == s.baseline && Self.pressure("12 bar", psi: true) == 12
                && Self.pressure("300 PSI", psi: false) == 300 * Self.barPerPsi, "pressure undo and units")
        try dragControl("dockFiles", to: NSPoint(x: 1100, y: 300))
        try require(filesRight && regions["files"]!.x > field.frame.maxX, "move explorer")
        code = true
        try dragControl("dockCode", to: NSPoint(x: 900, y: 250))
        try require(editor.frame.minX > field.frame.maxX, "move editor")
        try dragControl("dockTimeline", to: NSPoint(x: 500, y: 120))
        try require(regions["plot"]!.y < field.frame.minY, "move timeline")
        code = false
        chatOpen = true
        try dragControl("dockChat", to: NSPoint(x: 1150, y: 350))
        try require(filesRight && chatRight && prompt.view.frame.minX > field.frame.maxX
            && regions["files"]!.x < prompt.view.frame.minX, "chat outside files")
        try dragControl("dockChat", to: NSPoint(x: 920, y: 350))
        try require(filesRight && chatRight && regions["files"]!.x > prompt.view.frame.maxX, "chat inside files")
        try dragControl("dockChat", to: NSPoint(x: 80, y: 350))
        try require(filesRight && !chatRight && prompt.view.frame.maxX < field.frame.minX, "independent chat")
        chatOpen = false
        resetLayout()
        compose()
        try require(e.slides.count == 8, "guided bodies, pad and lips")
        guard let tube = e.design.parts.first(where: { $0.id == "Tube.Upper" }) else {
            throw EngineFailure("Missing tube")
        }
        let nx = e.nx
        let joint = Int(tube.y * 4) * nx + Int(tube.x * 4)
        s.relocate(tube, 0.25, 0)
        try require(
            e.design.parts.first(where: { $0.id == tube.id })?.x == tube.x + 0.25
                && e.design.wall[joint] == 0 && e.design.wall[joint + 1] == 1,
            "geometry drag " + s.message)
        undoDesign()
        try require(e.design.wall[joint] == 1, "undo connector shift")
        try click("plot1")
        try require(metric == 1, "gas forces")
        let lower = e.design.guides[3].parts[0]
        func lipHit(_ offset: CGPoint) -> String? {
            s.select(at: CGPoint(x: lower.bounds.minX + offset.x, y: lower.bounds.minY + offset.y))?.id
        }
        try require(
            lipHit(SectionCheck.insideLip) == lower.id && lipHit(SectionCheck.outsideLip) != lower.id,
            "polygon picking")
        guard let port = e.design.parts.first(where: { $0.id == SectionCheck.supplyPorts })?.bounds else {
            throw EngineFailure(SectionCheck.missingPorts)
        }
        let scale = SectionCheck.cellsPerUnit
        let drilling = (Int(port.minY * scale) + 1) * nx + Int(port.midX * scale)
        let bore = Int(port.midY * scale) * nx + Int(port.maxX * scale)
        let stationary = e.design.turned.bodies[0].solid
        let centre = stationary.slice(0)
        let side = stationary.slice(0.65)
        try require(centre[drilling] == 0 && side[drilling] == 1, "round cross drilling")
        try require(centre[bore] == 0 && stationary.slice(1)[bore] == 1, "round sleeve bore")
        let hull = Hull(e, limit: nil)
        try require(
            hull.mmScale == 2 && hull.vertices.count > 9000
                && hull.vertices.allSatisfy {
                    $0.point.x.isFinite && $0.point.y.isFinite && $0.point.z.isFinite
                }, "turned assembly mesh")
        let faces = hull.obj().split(separator: "\n").filter { $0.hasPrefix("f ") }
        try require(faces.count * 3 == hull.vertices.count, "mesh export triangle count")
        try require(e.manual == 1 && !e.generator.active, "live edits preserve the operator target")
        s.setTarget(0)
        try require(e.manual == 0 && e.slides[0].x < 1e-6, "manual start")
        try dragControl("motorTarget")
        try require(e.manual == 1 && e.slides[0].x < 1e-6, "live motor input")
        try click("generatorActive")
        try require(e.generator.active && s.fireKey("g") && !e.generator.active, "active flag")
        let atStep = e.steps
        let priorMass = e.sample.mass
        e.setGenerator(true)
        try dragControl("knob1")
        try require(
            e.generator.active && e.generator.target == 300 && e.steps == atStep && e.sample.mass == priorMass,
            "live refill target")
        try dragControl("knob2")
        try require(e.generator.active && e.generator.rate == 500 && e.steps == atStep, "live refill rate")
        s.run(128)
        try require(e.generator.injected > 0 && e.sample.mass > priorMass, "tank source in workspace")
        undoDesign()
        undoDesign()
        try click("user1")
        try require(e.manual == 0 && s.fireKey("s") && e.manual == 1, "sleeve control")
        try click("reset")
        s.run(2048)
        compose()
        let original = e.sample.pressure
        let length = e.steps
        try click("back")
        try require(e.steps == length - 1 && s.recording?.end == length, "step backwards")
        try click("start")
        try require(e.steps == 0 && s.timeRange.upperBound == length, "start preserves take")
        s.seek(511)
        try require(e.steps == 511, "exact seek")
        try click("marker")
        try require(s.marks.contains(511), "marker")
        try click("latest")
        try require(e.steps == length && e.sample.pressure == original && s.recording == nil, "restore take")
        try click("moreTime")
        try require(visibleSteps.count < s.timeRange.count, "zoom")
        try click("lessTime")
        try click("files.row.Car.ts")
        try require(s.title == "Car.ts" && !s.changed, "open file")
        try click("step")
        try require(e.steps == 1, "single step")
        try require(e.materialState.solids.count == 4, "Car scene")
        try invokeMenu("Toggle Code")
        try require(!editor.isHidden, "show code")
        s.source += "\n// Test save\n"
        try click("build")
        try invokeMenu("Save")
        let file = s.file!
        try require(try ProjectFiles.read(file) == s.source, "save in place")
        try ProjectFiles.write(s.source + "// edited elsewhere", to: file)
        try invokeMenu("Save")
        try require(s.message.contains("changed on disk"), "protect external edit")
        let nested = project.root.appendingPathComponent("Tests")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let broken = nested.appendingPathComponent("Invalid.ts")
        try ProjectFiles.write("const x = ;", to: broken)
        try click("refresh")
        try click("files.row.Tests")
        try click("files.row.Tests/Invalid.ts")
        try require(
            s.file?.standardizedFileURL.path == broken.standardizedFileURL.path && s.source == "const x = ;"
                && s.changed && !s.hasBuild && links["revert"] == nil,
            "invalid source recovery \(s.title) \(s.changed) \(s.hasBuild) \(s.message)")
        openDocument(first)
        code = false
        compose()
        try invokeMenu("Toggle Chat")
        try click("chatResults")
        try require(chat.attachResults && SolverReport.summary(s)?.contains("AroundFlow") == true,
                    "attach live measurements")
        try click("chatResults")
        try click("suggest1")
        try require(prompt.text == chat.draft && !chat.draft.isEmpty, "native composer")
        try click("send")
        try require(
            s.source.contains("\"Coupler\"") && !s.changed && !chat.busy && code,
            "chat editing the active source")
        try invokeMenu("Undo Design Edit")
        chat.draft = "Set charge to 10"
        try click("send")
        try require(e.design.gases[1].bar == 10 && s.source.contains("bar(10.0)"), "chat typed parameter")
        try invokeMenu("Undo Design Edit")
        chat.clearSession()
        previewChanges()
        compose()
        try require(chat.state.messages.count == 2 && diff != nil && !chat.busy, "conversation and diff")
        s.source += " "
        compose()
        try require(links["apply"] == nil, "stale proposal")
        s.source = chat.before
        try click("apply")
        try require(s.source.contains("\"Coupler\"") && chat.pending.isEmpty && !s.changed, "apply proposal")
        try require(try ProjectFiles.read(first) == s.baseline, "apply leaves disk untouched")
        try invokeMenu("Undo Design Edit")
        try require(s.source == s.baseline, "undo")
        try click("inspect1")
        try require(regions["joints"] != nil, "joint tab")
        code = false
        window.setContentSize(.init(width: 940, height: 680))
        compose()
        try verifyPlacement()
        try require(!field.isHidden && !prompt.view.isHidden, "compact layout")
        _ = try renderer.image(size: bounds.size, scale: 1)
        print(
            "OneShot workspace · pane docking, segmented tools, pressure slider, units, nested files, controls, save conflicts, invalid source, chat, review, undo and compact Metal rendering passed"
        )
    }
}
