import AppKit

extension Studio {
    func zoomAt(_ target: Double, _ pointer: CGPoint = .zero) {
        let z = clamp(target, 0.4, 64)
        let ratio = z / zoom
        if model {
            orbitOffset = CGSize(
                width: orbitOffset.width * ratio + (1 - ratio) * pointer.x / max(1, canvasSize.width),
                height: orbitOffset.height * ratio + (1 - ratio) * pointer.y / max(1, canvasSize.height))
        } else {
            pan = CGSize(
                width: pan.width * ratio + (1 - ratio) * pointer.x,
                height: pan.height * ratio + (1 - ratio) * pointer.y)
        }
        zoom = z
        if model { renderCamera() }
    }
    func panBy(_ x: Double, _ y: Double) {
        if model {
            orbitOffset.width += x / max(1, canvasSize.width)
            orbitOffset.height += y / max(1, canvasSize.height)
            renderCamera()
        } else {
            pan.width += x
            pan.height += y
        }
    }
    func framePart(_ id: String? = nil) {
        let key = id ?? focus
        let d = e.design
        let matches = d.parts.filter { $0.id == key || $0.id.hasPrefix(key + ".") }
        guard !key.isEmpty, !matches.isEmpty else {
            fit()
            return
        }
        var rect = CGRect.null
        for p in matches {
            var r = p.bounds
            if let k = d.guides.firstIndex(where: { p.id.hasPrefix($0.id + ".") }) {
                r.origin.x += e.slides[k].x * 1000 / d.scale
            }
            rect = rect.union(r)
        }
        let size = canvasSize
        let point = CGPoint(x: rect.midX, y: rect.midY)
        if model {
            orbitCenter = point
            orbitOffset = .zero
            valveCamera = false
            let span = max(rect.width, rect.height, 1)
            zoom = clamp(25 * max(d.width / 64, d.height / 28) / span, 0.5, 64)
            renderCamera()
        } else {
            zoom = clamp(0.65 * min(d.width / max(rect.width, 1), d.height / max(rect.height, 1)), 0.5, 64)
            let unit = max(1, size.width) * zoom / d.width
            pan = CGSize(width: (d.width / 2 - point.x) * unit, height: (d.height / 2 - point.y) * unit)
        }
    }
    func frameRam() {
        guard let b = e.design.guides.first(where: { $0.cylinder != nil }),
            let head = b.parts.min(by: { $0.x < $1.x })
        else { return }
        framePart(head.id)
    }
}

@MainActor final class ViewportInput {
    weak var owner: Workspace?
    private var token: Any?
    private var orbit = false, dragging = false
    init(_ owner: Workspace) {
        self.owner = owner
        token = NSEvent.addLocalMonitorForEvents(matching: [
            .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel, .leftMouseDown, .leftMouseDragged,
            .leftMouseUp, .keyDown,
        ]) { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) == true } ? nil : e
        }
    }
    deinit { if let token { NSEvent.removeMonitor(token) } }
    func handle(_ event: NSEvent) -> Bool {
        guard let owner, let window = owner.window, event.window === window, !owner.field.isHidden,
            owner.e.design.settings.device?.diagram != true
        else { return false }
        let s = owner.s
        if event.type == .keyDown {
            guard !(window.firstResponder is NSTextView),
                event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            else { return false }
            let k = event.charactersIgnoringModifiers?.lowercased() ?? ""
            if s.e.design.actions.contains(where: { $0.key == k }) { return false }
            switch k {
            case "f": s.framePart()
            case "0": s.fit()
            case "2", "3":
                owner.showView(k == "3")
            case "r" where s.e.design.guides.contains(where: { $0.cylinder != nil }): s.frameRam()
            case "v" where s.e.design.ring != nil: s.frameValve(s.canvasSize)
            case "h": s.tool = .pan
            case "q": s.tool = .move
            case "+", "=": s.changeZoom(s.zoom * 1.25)
            case "-": s.changeZoom(s.zoom * 0.8)
            default: return false
            }
            owner.refresh()
            return true
        }
        if dragging {
            if event.type == .otherMouseUp || event.type == .leftMouseUp {
                dragging = false
                return true
            }
            if event.type == .otherMouseDragged || event.type == .leftMouseDragged {
                if orbit {
                    s.yaw += event.deltaX / 130
                    s.pitch = clamp(s.pitch - event.deltaY / 130, -.pi / 2, .pi / 2)
                    s.renderCamera()
                } else {
                    s.panBy(event.deltaX, event.deltaY)
                }
                return true
            }
        }
        let view = owner.field
        let p = view.convert(event.locationInWindow, from: nil)
        let size = s.canvasSize
        guard view.bounds.contains(p), size.width > 0, size.height > 0 else { return false }
        let anchor = CGPoint(
            x: p.x - view.bounds.midX,
            y: (view.isFlipped ? p.y : view.bounds.height - p.y) - view.bounds.midY + 11)
        guard abs(anchor.x) <= size.width / 2, abs(anchor.y) <= size.height / 2 else { return false }
        if event.type == .scrollWheel {
            if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.option) {
                s.panBy(event.scrollingDeltaX, event.scrollingDeltaY)
            } else {
                let n = event.hasPreciseScrollingDeltas ? 0.009 : 0.14
                s.zoomAt(s.zoom * exp(event.scrollingDeltaY * n), anchor)
            }
            return true
        }
        if (event.type == .otherMouseDown && event.buttonNumber == 2)
            || (event.type == .leftMouseDown && event.modifierFlags.contains(.option))
        {
            window.makeFirstResponder(owner)
            if event.clickCount == 2 {
                s.fit()
                return true
            }
            dragging = true
            orbit = s.model && (event.modifierFlags.contains(.shift) || event.type == .leftMouseDown)
            return true
        }
        return false
    }
}
