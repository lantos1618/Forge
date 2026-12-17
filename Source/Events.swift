import AppKit
import OneShotUI

extension Workspace {
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self)
        addTrackingArea(area)
        tracking = area
    }
    func action(at p: NSPoint) -> String {
        list.hits.last { $0.acceptsInput && $0.rect.contains(p.x, p.y) }?.value ?? ""
    }
    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let next = dockAt(p) ?? action(at: p)
        var fraction: Double?
        if let r = regions["plot"], r.contains(p.x, p.y) { fraction = clamp((p.x - r.x) / r.width) }
        if next != hover || fraction != cursor {
            hover = next
            cursor = fraction
            if fraction != nil {
                NSCursor.crosshair.set()
            } else if next.hasPrefix("dock") {
                NSCursor.openHand.set()
            } else if !next.isEmpty {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
            toolTip =
                fraction == nil ? tips[hover] : "Drag to scrub. Double-click to add or remove a marker."
            refresh()
        }
    }
    override func mouseExited(with event: NSEvent) {
        hover = ""
        cursor = nil
        refresh()
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        let time = now
        let id = action(at: p)
        defer { refresh() }
        if let key = dockAt(p) {
            docking = key
            dockPoint = p
            NSCursor.closedHand.set()
            return
        }
        if let act = links[id] {
            act()
            return
        }
        if let move = drags[id] {
            drag = move
            move(p.x, false)
            return
        }
        if id.hasPrefix("files.") {
            focusTree = "files"
            guard files.activate(id, prefix: "files", at: time) else { return }
            _ = files.takeEffects()
            if let key = files.row(for: id, prefix: "files"), let url = project?.urls[key],
                !url.hasDirectoryPath
            {
                if s.file?.standardizedFileURL.path != url.standardizedFileURL.path || event.clickCount == 2 {
                    openDocument(url)
                }
            }
        } else if id.hasPrefix("parts.") {
            focusTree = "parts"
            parts.activate(id, prefix: "parts", at: time)
            _ = parts.takeEffects()
            if let key = parts.row(for: id, prefix: "parts"), !key.hasPrefix("@") { s.pick(key) }
        } else if id.hasPrefix("chat.") || id.hasPrefix("diff.") {
            chatAction(id)
        } else if let r = regions["plot"], r.contains(p.x, p.y), !s.changed, !e.history.isEmpty {
            focusTree = "timeline"
            let bounds = visibleSteps
            scrubRange = bounds
            let move: (Double, Bool) -> Void = { [weak self] x, _ in
                guard let self else { return }
                let f = clamp((x - r.x) / r.width)
                self.s.seek(
                    bounds.lowerBound + Int((f * Double(bounds.upperBound - bounds.lowerBound)).rounded()))
                self.refresh()
            }
            move(p.x, false)
            if event.clickCount == 2 {
                s.mark()
                scrubRange = nil
            } else {
                drag = move
            }
        }
    }
    override func mouseDragged(with event: NSEvent) {
        if docking != nil {
            dockMove(convert(event.locationInWindow, from: nil), finish: false)
            return
        }
        drag?(convert(event.locationInWindow, from: nil).x, false)
    }
    override func mouseUp(with event: NSEvent) {
        if docking != nil {
            dockMove(convert(event.locationInWindow, from: nil), finish: true)
            return
        }
        drag?(convert(event.locationInWindow, from: nil).x, true)
        drag = nil
        scrubRange = nil
        refresh()
    }
    override func scrollWheel(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        func over(_ key: String) -> Bool { regions[key]?.contains(p.x, p.y) == true }
        let delta = -event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 16)
        if over("plot") {
            zoomLevel = clamp(zoomLevel - delta * 0.015, 0, 6)
        } else if over("files") {
            _ = files.scrollResult(by: delta, at: now)
        } else if over("parts") {
            _ = parts.scrollResult(by: delta, at: now)
        } else if over("conversation") {
            conversation.scroll(delta: delta)
        } else if over("joints") {
            jointScroll = clamp(jointScroll + delta, 0, jointMax)
        } else if over("knobs") {
            knobScroll = clamp(knobScroll + delta, 0, knobMax)
        } else if over("diff"), let r = regions["diffContent"] {
            diffY = clamp(diffY + delta, 0, diffMax)
            let pane: UIDiff.Pane =
                diff?.mode(forWidth: r.width) == .unified
                ? .unified : (p.x < r.x + r.width / 2 ? .before : .after)
            diff?.scrollCode(by: -event.scrollingDeltaX, in: r, pane: pane)
        }
        refresh()
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            s.tool = .move
            return
        }
        if event.keyCode == 49 && s.live && !s.changed && e.failure == nil {
            s.playing.toggle()
            return
        }
        if !s.changed && s.live && event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if s.fireKey(key) {
                refresh()
                return
            }
            if key == "m" {
                s.mark()
                refresh()
                return
            }
            if focusTree == "timeline" || event.modifierFlags.contains(.shift) {
                if event.keyCode == 123 || event.keyCode == 124 {
                    s.jog((event.keyCode == 123 ? -1 : 1) * (event.modifierFlags.contains(.shift) ? 16 : 1))
                    refresh()
                    return
                }
            }
        }
        let keys: [UInt16: UIVirtualTree.Key] = [
            126: .up, 125: .down, 123: .left, 124: .right, 36: .enter, 115: .home, 119: .end,
        ]
        guard let key = keys[event.keyCode], regions[focusTree] != nil else {
            super.keyDown(with: event)
            return
        }
        if focusTree == "files", let id = files.selectedID {
            files.key(key, focused: files.rowID(id, prefix: "files"), prefix: "files", at: now)
            for effect in files.takeEffects() {
                if case .opened(let name, _) = effect, let url = project?.urls[name] { openDocument(url) }
            }
        } else if let id = parts.selectedID {
            parts.key(key, focused: parts.rowID(id, prefix: "parts"), prefix: "parts", at: now)
            _ = parts.takeEffects()
            if let id = parts.selectedID, !id.hasPrefix("@") { s.pick(id) }
        }
        refresh()
    }
}
