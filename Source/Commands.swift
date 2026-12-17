import AppKit
import OneShotUI

extension Workspace {
    func ask(_ title: String, _ initial: String, _ confirm: String) -> String? {
        let a = NSAlert()
        a.messageText = title
        let input = NSTextField(string: initial)
        input.frame = NSRect(x: 0, y: 0, width: 288, height: 25)
        a.accessoryView = input
        a.addButton(withTitle: confirm)
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = input
        return a.runModal() == .alertFirstButtonReturn ? input.stringValue.trimmed : nil
    }
    func showInfo(_ message: String) {
        let a = NSAlert()
        a.messageText = "Valve Lab"
        a.informativeText = message
        a.runModal()
    }
    func toggleFiles() {
        if regions["files"] == nil {
            if chatOpen { chatOpen = false }
            s.sidebar = true
        } else {
            s.sidebar = false
        }
    }
    func installMenus(_ base: NSMenu) {
        func add(_ title: String, _ items: [(String, String, () -> Void)]) {
            let menu = NSMenu(title: title)
            base.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
            for (label, key, action) in items {
                let item = menu.addItem(withTitle: label, action: #selector(command(_:)), keyEquivalent: key)
                item.target = self
                menuLinks[label] = action
            }
        }
        add(
            "File",
            [
                ("New Design…", "n", { self.save(new: true) }), ("Open…", "o", { self.choose(false) }),
                ("Open Folder…", "O", { self.choose(true) }),
                ("New Folder…", "N", { self.newFolder() }), ("Save", "s", { self.save() }),
                ("Save As…", "S", { self.save(as: true) }),
                ("Refresh Files", "r", { self.refreshFiles() }), ("Show in Finder", "", { self.reveal() }),
                ("Export Trace as CSV…", "", { self.exportDesign("csv") }),
                ("Export Simulation as JSON…", "", { self.exportDesign("json") }),
                ("Export Model as OBJ…", "", { self.exportDesign("obj") }),
                ("Starter Project", "", { self.refreshFiles(self.starter) }),
            ])
        add(
            "View",
            [
                (
                    "Swap Files and Chat", "",
                    {
                        if self.filesRight == self.chatRight { self.filesOuter.toggle() }
                        else { self.filesRight.toggle(); self.chatRight.toggle() }
                        self.saveLayout()
                    }
                ),
                (
                    "Move Chat to Other Side", "",
                    { self.chatRight.toggle(); self.saveLayout() }
                ),
                (
                    "Move Files to Other Side", "",
                    { self.filesRight.toggle(); self.saveLayout() }
                ),
                (
                    "Move Code to Other Side", "",
                    {
                        self.codeRight.toggle()
                        self.saveLayout()
                    }
                ),
                (
                    "Move Timeline to Other Edge", "",
                    {
                        self.traceTop.toggle()
                        self.saveLayout()
                    }
                ),
                ("Reset Layout", "", { self.resetLayout() }),
                ("About This Model…", "", { self.modelInfo() }),
                ("Control Map…", "", { self.controlMap() }),
                ("Toggle Files", "b", { self.toggleFiles() }),
                ("Section", "2", { self.showView(false) }),
                ("3D", "3", { self.showView(true) }),
                (
                    "Toggle Code", "e",
                    {
                        if !self.s.chat.pending.isEmpty { self.chatOpen = false }
                        self.code.toggle()
                        if !self.code { self.window?.makeFirstResponder(self) }
                    }
                ),
                ("Toggle Chat", "j", { self.toggleChat() }), ("Fit Model", "0", { self.s.fit() }),
                ("Build", "\r", { if self.prompt.focused { self.sendRequest() } else { self.build() } }),
                ("Undo Design Edit", "", { self.undoDesign() }),
            ])
    }
    @objc func command(_ sender: NSMenuItem) {
        menuLinks[sender.title]?()
        refresh()
    }
    func reveal() { if let u = s.file ?? project?.root { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    func popup(_ labels: [String], current: Int? = nil, choose: @escaping (Int) -> Void) {
        let menu = NSMenu()
        for (i, t) in labels.enumerated() {
            let item = menu.addItem(withTitle: t, action: #selector(chosen(_:)), keyEquivalent: "")
            item.tag = i
            item.target = self
            if i == current { item.state = .on }
        }
        selection = choose
        menu.popUp(
            positioning: nil, at: convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil),
            in: self)
        selection = nil
    }
    @objc func chosen(_ item: NSMenuItem) {
        selection?(item.tag)
        refresh()
    }
    func build() {
        if !s.editInPlace(s.source) { code = true }
        refresh()
    }
    func undoDesign() { if !s.changed, let text = s.undo.popLast() { s.editInPlace(text, remember: false) } }
    func centre() {
        s.z = 0
        s.clip = true
        s.refreshSection()
    }
    func showView(_ three: Bool) {
        if !s.chat.pending.isEmpty { chatOpen = false }
        code = false
        window?.makeFirstResponder(self)
        s.setView(three)
    }
    func exportDesign(_ type: String) {
        guard !s.changed else {
            showInfo("Build pending edits before exporting.")
            return
        }
        if type == "obj" { s.export() } else { s.writeExport(type) }
    }
    func viewPicker(_ x: Double, _ y: Double, _ w: Double, compact: Bool = false) {
        let chatWidth = compact ? 0.0 : 34.0
        let size = (w - chatWidth - 4) / 3
        draw(.rounded(Rect(x, y, w - chatWidth, 29), 7, .canvas))
        button("view2D", Rect(x, y, size, 29), "2D", on: !s.model && !code, tip: "Section   ⌘2") {
            self.showView(false)
        }
        button("view3D", Rect(x + size + 2, y, size, 29), "3D", on: s.model && !code, tip: "Model   ⌘3") {
            self.showView(true)
        }
        button("viewCode", Rect(x + size * 2 + 4, y, size, 29), "Code", on: code, tip: "Toggle code   ⌘E") {
            self.menuLinks["Toggle Code"]?()
        }
        if !compact {
            button("viewChat", Rect(x + w - 31, y, 31, 29), "", .conversation, on: chatOpen, tip: "Chat   ⌘J") {
                self.toggleChat()
            }
        }
    }
    func codeBar(_ x: Double, _ w: Double) {
        let compact = regions["files"] == nil && w < 520
        dockGrip(.code, Rect(x + 6, 5, compact ? 14 : w - (regions["files"] == nil ? 390 : 166), 35))
        if !compact { label("TypeScript", x + 26, 13, w - 185) }
        button("revert", Rect(x + w - 156, 7, 71, 29), "Revert", enabled: s.changed && s.hasBuild) {
            self.s.source = self.s.committed
            self.s.message = ""
        }
        button("build", Rect(x + w - 81, 7, 69, 29), "Build", .play, .secondary, tip: "Build   ⌘Return") {
            self.build()
        }
        rule(x, 43, w)
    }
    @objc func selectTool(_ sender: NSSegmentedControl) {
        guard toolItems.indices.contains(sender.selectedSegment) else { return }
        s.tool = toolItems[sender.selectedSegment]
        window?.makeFirstResponder(self)
        refresh()
    }
    func toolBar(_ x: Double, _ w: Double) {
        let y = 7.0
        let end = x + w - 12
        let full = WorkspaceMap.expanded(w)
        let device = e.design.settings.device
        let uniform = device?.uniform == true
        var left = x + 12
        func tool(
            _ id: String, _ text: String, _ width: Double, _ selected: Bool, _ action: @escaping () -> Void
        ) {
            button(id, Rect(left, y, width, 29), text, nil, on: selected, action)
            left += width + 2
        }
        if let d = device, d.diagram {
            label(d.title, left, y + 6, w - (d.viscous ? 265 : 24), .muted)
            if d.viscous {
                button(
                    "field", Rect(end - 238, y, 119, 29), s.field == .curl ? "Vorticity" : "Speed", .chevronDown
                ) {
                    self.popup(["Vorticity", "Speed"], current: self.s.field == .curl ? 0 : 1) {
                        self.s.field = $0 == 0 ? .curl : .speed
                    }
                }
                button("display", Rect(end - 115, y, 115, 29), s.palette.rawValue, .chevronDown) {
                    self.popup(
                        Palette.allCases.map(\.rawValue),
                        current: Palette.allCases.firstIndex(of: self.s.palette)
                    ) { self.s.palette = Palette.allCases[$0] }
                }
            }
            return
        }
        if let scene = device?.scene {
            if !s.model {
                tool("select", "Select", 72, s.tool == .move) { self.s.tool = .move }
                tool("pan", "Pan", 60, s.tool == .pan) { self.s.tool = .pan }
            }
            label(
                scene.mechanics ? "Planar mechanics" : "Static bodies", left + 10, y + 6, end - left - 112,
                .muted)
            button("display", Rect(end - 92, y, 92, 29), "Display", .chevronDown) { self.displayMenu(w) }
            return
        }
        if device?.tensile == true {
            if let watts = device?.heaterWatts {
                tool("heat", "Heat", 70, e.materialState.gauge.enabled) {
                    self.s.branch()
                    self.e.materialState.gauge.enabled.toggle()
                    self.e.cache()
                    self.s.render()
                }
                label(
                    "Aluminium  ·  " + fmt(watts, 1) + " W  ·  Insulated gauge", left + 8, y + 6, w - 216,
                    .muted)
            } else {
                tool("ramp", "Auto pull", 100, false) {
                    self.s.reset()
                    self.s.playing = true
                }
                label(
                    s.model ? "Switch to Section to pull" : "Drag the right grip to pull", left + 8, y + 6,
                    w - 242, .muted)
            }
            button("display", Rect(end - 92, y, 92, 29), "Display", .chevronDown) { self.displayMenu(w) }
            return
        }
        if s.model {
            tool("clip", "Cutaway", 77, s.clip) {
                self.s.clip.toggle()
                self.s.render()
            }
        } else if !uniform {
            let items: [Tool] =
                e.design.spatial
                ? [.move, .pan, .box, .disk, .cut, .probe]
                : [.move, .pan, .box, .disk, .cut, .paper, .block, .probe]
            if items != toolItems {
                toolItems = items
                toolStrip.segmentCount = items.count
                for (i, item) in items.enumerated() {
                    toolStrip.setImage(
                        NSImage(systemSymbolName: item.rawValue, accessibilityDescription: item.tip),
                        forSegment: i)
                    toolStrip.setToolTip(item.tip, forSegment: i)
                }
            }
            let segment = min(34, floor((w - (full ? 530 : w >= 620 ? 388 : 258)) / Double(items.count)))
            for i in items.indices where toolStrip.width(forSegment: i) != segment {
                toolStrip.setWidth(segment, forSegment: i)
            }
            let i = items.firstIndex(of: s.tool) ?? 0
            if toolStrip.selectedSegment != i { toolStrip.selectedSegment = i }
            let strip = Rect(left, y, segment * Double(items.count) + 12, 29)
            regions["toolStrip"] = strip
            place(toolStrip, strip)
            left += strip.width
        } else {
            label(device?.reactor == true ? "Uniform reactor" : "Two chambers", left, y + 6, 130, .muted)
            left += 130
        }
        if !uniform && w >= 620 {
            draw(.fill(Rect(left + 8, y + 6, 1, 17), .line))
            left += 20
            button(
                "depth", Rect(left, y, 108, 29), "Z  " + fmt(s.z * e.design.scale, 1) + " mm", .chevronDown,
                on: !s.live,
                tip: "Section plane"
            ) { self.depthMenu() }
            if w >= 915 {
                let lo = s.levels.first!
                let hi = s.levels.last! - 0.001
                slider("depthSlide", "Section depth", Rect(left + 114, y, 87, 28), (s.z - lo) / (hi - lo)) {
                    v, _ in
                    self.s.z = lo + v * (hi - lo)
                    self.s.clip = true
                    self.s.refreshSection()
                }
            }
        }
        let choices: [Field] =
            uniform
            ? [.temperature, .pressure, .density] : Field.allCases.filter { $0 != .helium && $0 != .oxygen }
        if s.model && !s.clip {
            label("Solid model", end - 153, y + 6, 144, .muted, 12, right: true)
            return
        }
        let width = full ? 157.0 : 114.0
        let menuX = end - (full && !uniform ? 202 : 96)
        button(
            "field", Rect(menuX - width - 6, y, width, 29), (full ? "Field  ·  " : "") + s.field.rawValue,
            .chevronDown, tip: "Colour by quantity"
        ) {
            self.popup(choices.map(\.rawValue), current: choices.firstIndex(of: self.s.field)) { i in
                if !self.s.live { self.centre() }
                self.s.showPlane = true
                self.s.field = choices[i]
            }
        }
        if full && !uniform {
            button(
                "vectors", Rect(menuX, y, 97, 29), "Vectors", .stream,
                on: s.arrows && (!s.model || s.planeVisible), tip: "Show velocity vectors"
            ) {
                if !self.s.live { self.centre() }
                if self.s.model && !self.s.planeVisible {
                    self.s.showPlane = true
                    self.s.arrows = true
                } else {
                    self.s.arrows.toggle()
                }
            }
        }
        button(
            "display", Rect(end - 92, y, 92, 29), "Display", .chevronDown, tip: "Colour palette and overlays"
        ) {
            self.displayMenu(w)
        }
    }
    func depthMenu() {
        popup(
            ["Centre section", "Set Z in mm…"]
                + s.levels.dropLast().map { "Z = " + fmt($0 * self.e.design.scale) + " mm" }
        ) { i in
            if i == 0 {
                self.centre()
                return
            }
            let n =
                i == 1
                ? self.ask("Section depth in mm", fmt(self.s.z * self.e.design.scale), "Set").flatMap(
                    Double.init
                ).map { $0 / self.e.design.scale }
                : self.s.levels[i - 2]
            if let v = n, v.isFinite {
                self.s.z = clamp(v, self.s.levels.first!, self.s.levels.last! - 0.001)
                self.s.clip = true
                self.s.refreshSection()
            }
        }
    }
    func displayMenu(_ width: Double) {
        let menu = NSMenu()
        var actions = [() -> Void]()
        func option(_ name: String, _ checked: Bool = false, _ action: @escaping () -> Void) {
            let item = menu.addItem(withTitle: name, action: #selector(chosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = actions.count
            if checked { item.state = .on }
            actions.append(action)
        }
        menu.addItem(withTitle: "Colour palette", action: nil, keyEquivalent: "")
        for item in Palette.allCases { option(item.rawValue, item == s.palette) { self.s.palette = item } }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Overlays", action: nil, keyEquivalent: "")
        option("Performance", s.showRates) { self.s.showRates.toggle() }
        if e.design.guides.contains(where: { $0.spec.bond != nil && $0.flex == nil }) {
            option("Elastic bond stress", s.showStress) { self.s.showStress.toggle() }
        }
        if e.design.settings.device?.tensile == true {
            option("Axial stress", s.showStress) { self.s.showStress.toggle() }
        }
        if !s.model {
            option("Labels", s.labels) { self.s.labels.toggle() }
            if s.live && e.design.spatial {
                option("Solver cells", s.showCells) { self.s.showCells.toggle() }
            }
        } else if e.design.settings.device?.scene == nil {
            option("Flow slice", s.showPlane) { self.s.showPlane.toggle() }
        }
        if e.design.settings.device?.uniform != true {
            if s.live && e.design.spatial {
                option(VelocityScale.boostName, s.arrows && s.emphasizeSlowFlow) {
                    self.s.emphasizeSlowFlow = !(self.s.emphasizeSlowFlow && self.s.arrows)
                    self.s.arrows = true
                    if self.s.model && !self.s.showPlane { self.s.showPlane = true }
                }
                option(VelocityScale.traceName, s.arrows && s.streamlines) {
                    self.s.streamlines = !(self.s.streamlines && self.s.arrows)
                    self.s.arrows = true
                    if self.s.model && !self.s.showPlane { self.s.showPlane = true }
                }
            }
            if !WorkspaceMap.expanded(width) { option("Velocity vectors", s.arrows) { self.s.arrows.toggle() } }
            if !s.species.isEmpty {
                menu.addItem(.separator())
                menu.addItem(withTitle: "Gas composition · mass fraction", action: nil, keyEquivalent: "")
                for gas in s.species {
                    option(gas.rawValue, gas == s.field) {
                        if !self.s.live { self.centre() }
                        self.s.showPlane = true
                        self.s.field = gas
                    }
                }
            }
            if width < 620 { option("Section depth…") { DispatchQueue.main.async { self.depthMenu() } } }
        }
        selection = { actions[$0]() }
        menu.popUp(
            positioning: nil, at: convert(window?.mouseLocationOutsideOfEventStream ?? .zero, from: nil),
            in: self)
        selection = nil
    }
}
