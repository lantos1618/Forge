import Foundation

extension UIAgentComposer {
    public mutating func hover(_ value: String?, at time: Double) {
        guard accepts(time) else { return }
        tick(time)
        hoveredID = value
    }
    public mutating func setDropActive(_ value: Bool, at time: Double) {
        guard accepts(time) else { return }
        tick(time)
        dropActive = value && visible
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), visible, value.hasPrefix(prefix + ".") else { return false }
        tick(time)
        if value.hasPrefix(prefix + ".live.") { return activateLive(value, at: time) }
        let part = String(value.dropFirst(prefix.count + 1))
        if let tool = Panel(rawValue: part) {
            togglePanel(tool, at: time)
            return true
        }
        switch part {
        case "input", "connectorSearch": requestFocus(value)
        case "send": if stopAvailable { cancel(at: time) } else { return submit(at: time) }
        case "workspace": workspaceOpen.toggle()
        case "addSelection":
            guard !selectionText.isEmpty else { return false }
            addContext("“" + selectionText + "”", at: time)
            selectionText = ""
        case "clearContext": context = []
        case "latest":
            followLatest = true
            logVertical = logMaximum
        case "outside": closePanel(at: time, restoreFocus: false)
        case "upload", "photos":
            guard panel == .add else { return false }
            closePanel(at: time, restoreFocus: false)
            effects.append(.pickFiles(generation: fileGeneration, accept: part == "photos" ? "image/*" : ""))
        case "paste": requestPaste(at: time)
        case "models":
            guard panel == .settings else { return false }
            settingsModelsOpen.toggle()
        case "advanced":
            guard panel == .settings else { return false }
            advancedFromHeight = panelContentHeight
            advancedStarted = reducedMotion ? nil : time
            advanced.toggle()
        case "manageConnectors":
            guard panel == .settings else { return false }
            togglePanel(.connectors, at: time)
        case "addConnector":
            guard panel == .connectors, canAddConnector else { return false }
            closePanel(at: time, restoreFocus: false)
            effects.append(.addConnector)
        case "memory", "cites", "web":
            guard panel == .settings, advanced else { return false }
            if part == "memory" {
                settings.memory.toggle()
            } else if part == "cites" {
                settings.cites.toggle()
            } else {
                settings.web.toggle()
            }
        default:
            let components = part.split(separator: ".")
            guard components.count >= 2, let index = Int(components[1]), index >= 0 else { return false }
            switch components[0] {
            case "context":
                guard items.indices.contains(index) else { return false }
                let label = items[index].label
                if let i = context.firstIndex(of: label) { context.remove(at: i) } else { addContext(label, at: time) }
            case "removeContext":
                guard context.indices.contains(index) else { return false }
                context.remove(at: index)
                requestFocus(inputID)
            case "file":
                guard files.indices.contains(index) else { return false }
                files.remove(at: index)
                requestFocus(inputID)
            case "queue":
                guard queue.indices.contains(index) else { return false }
                queue.remove(at: index)
            case "sample":
                guard panel == .add, samples.indices.contains(index) else { return false }
                let sample = samples[index]
                closePanel(at: time, restoreFocus: false)
                addFiles(sample.files, at: time)
            case "modeChoice":
                guard panel == .mode, modes.indices.contains(index) else { return false }
                modeID = modes[index].id
                modeStarted = reducedMotion ? nil : time
                closePanel(at: time, restoreFocus: false)
                requestFocus(inputID)
            case "connector":
                guard panel == .connectors, connectors.indices.contains(index),
                    shownConnectors.contains(where: { $0.name == connectors[index].name })
                else { return false }
                connectors[index].on.toggle()
            case "modelChoice":
                guard panel == .settings, settingsModelsOpen, models.indices.contains(index) else { return false }
                _ = setModel(models[index].name, at: time)
                settingsModelsOpen = false
            case "approve", "deny":
                return decide(messageID: UInt64(index), approved: components[0] == "approve", at: time)
            case "retry": return retry(messageID: UInt64(index), at: time)
            default: return false
            }
        }
        return true
    }
    public mutating func togglePanel(_ value: Panel, at time: Double) {
        guard accepts(time), visible, value != .connectors || !connectors.isEmpty else { return }
        tick(time)
        if panel == value {
            closePanel(at: time, restoreFocus: false)
            return
        }
        panel = value
        panelVertical = 0
        panelSelection = 0
        panelSide = nil
        panelStarted = reducedMotion ? nil : time
        preparePanelRows(width: 300)
        if value == .mode { panelSelection = modes.firstIndex(where: { $0.id == modeID }) ?? 0 }
        if value == .add || value == .mode {
            if panelRows.indices.contains(panelSelection) { requestFocus(panelRows[panelSelection].id) }
        } else if value == .connectors, !coarse {
            requestFocus(prefix + ".connectorSearch")
        }
    }
    public mutating func closePanel(at time: Double, restoreFocus: Bool = true) {
        guard accepts(time) else { return }
        tick(time)
        let previous = panel
        panel = nil
        panelSide = nil
        panelStarted = nil
        panelRows = []
        if restoreFocus, let previous { requestFocus(prefix + "." + previous.rawValue) }
    }
    @discardableResult public mutating func setSlider(_ id: String, value: Double, at time: Double) -> Bool {
        guard accepts(time), visible, panel == .settings, value.isFinite else { return false }
        tick(time)
        let valueID = id.hasPrefix("slider:") ? String(id.dropFirst(7)) : id
        switch valueID {
        case prefix + ".temperature" where advanced:
            settings.temp = UISliderValue(value, range: 0...1, step: 0.1).value
        case prefix + ".speed":
            let index = Int(UISliderValue(value, range: 0...Double(model.speeds.count - 1)).value)
            settings.speed = model.speeds[index]
        case prefix + ".effort":
            let index = Int(UISliderValue(value, range: 0...Double(model.efforts.count - 1)).value)
            settings.effort = model.efforts[index]
        default: return false
        }
        return true
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), visible, !isComposing, !self.isComposing else { return false }
        tick(time)
        let key = key.lowercased()
        let enter = ["enter", "return", "\r", "\n"].contains(key)
        let space = key == .space || key == "space"
        if key == "escape" || key == "esc" {
            if panel != nil {
                closePanel(at: time)
                return true
            }
            if !selectionText.isEmpty {
                selectionText = ""
                return true
            }
            return false
        }
        if focused == inputID {
            if enter, !modifiers.contains(.shift), !modifiers.contains(.option) {
                return commitField(inputID, at: time)
            }
            return false
        }
        if let focused, focused.hasPrefix("slider:" + prefix + "."), !modifiers.reservesNavigation {
            let valueID = String(focused.dropFirst(7))
            let current: UISliderValue
            switch valueID {
            case prefix + ".temperature":
                current = .init(settings.temp, range: 0...1, step: 0.1)
            case prefix + ".speed":
                current = .init(
                    Double(model.speeds.firstIndex(of: settings.speed) ?? 0), range: 0...Double(model.speeds.count - 1))
            case prefix + ".effort":
                current = .init(
                    Double(model.efforts.firstIndex(of: settings.effort) ?? 0),
                    range: 0...Double(model.efforts.count - 1))
            default: return false
            }
            let next: Double
            switch key {
            case "arrowleft", "left", "arrowdown", "down": next = current.adjusting(by: -1).value
            case "arrowright", "right", "arrowup", "up": next = current.adjusting(by: 1).value
            case "home": next = current.minimum
            case "end": next = current.maximum
            default: return false
            }
            return setSlider(valueID, value: next, at: time)
        }
        if panel == .add || panel == .mode, !modifiers.reservesNavigation, !isEditing {
            let allowed = panelRows.indices.filter {
                if case .heading = panelRows[$0].kind { return false }
                return true
            }
            guard !allowed.isEmpty else { return false }
            let current = allowed.firstIndex(of: panelSelection) ?? 0
            let next: Int
            switch key {
            case "arrowdown", "down": next = (current + 1) % allowed.count
            case "arrowup", "up": next = (current + allowed.count - 1) % allowed.count
            case "home": next = 0
            case "end": next = allowed.count - 1
            default:
                if enter || space { return activate(panelRows[allowed[current]].id, at: time) }
                return false
            }
            panelSelection = allowed[next]
            let row = panelRows[panelSelection]
            if let body = layout?.panelBody {
                panelVertical = max(
                    0,
                    min(
                        panelMaximum,
                        row.top < panelVertical
                            ? row.top
                            : row.top + row.height > panelVertical + body.height
                                ? row.top + row.height - body.height : panelVertical))
            }
            requestFocus(row.id)
            return true
        }
        if !isEditing, !modifiers.reservesNavigation, let focused, focused.hasPrefix(prefix + "."), enter || space {
            return activate(focused, at: time)
        }
        return false
    }
    public func navigationCandidates<Action>(hits: [ControlRegion<Action>]) -> [ControlRegion<Action>] {
        hits.filter { hit in
            guard hit.acceptsInput else { return false }
            if hit.keyboardID?.hasPrefix("slider:" + prefix + ".") == true { return true }
            guard hit.value.hasPrefix(prefix + ".") else { return false }
            if panel == .add || panel == .mode, hit.accessibility.parentID == prefix + ".panel" {
                return panelRows.indices.contains(panelSelection) && hit.value == panelRows[panelSelection].id
            }
            return true
        }
    }
}
