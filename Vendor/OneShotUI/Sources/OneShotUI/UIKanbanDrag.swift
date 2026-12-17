import Foundation

extension UIKanban {
    public var ghost: Ghost? {
        if let s = session, s.started {
            return Ghost(
                control: s.control, rect: s.ghostRect,
                scale: reducedMotion ? 1 : 1.03, rotationRadians: reducedMotion ? 0 : 1.5 * Double.pi / 180,
                opacity: 0.97)
        }
        if let landing {
            let t = min(1, max(0, (lastTime - landing.at) / 0.2))
            let p = UIFeedbackCurve.easeOut.value(t)
            return Ghost(
                control: landing.control, rect: Rect.mix(landing.from, landing.to, p),
                scale: 1 + (reducedMotion ? 0 : 0.03 * (1 - p)),
                rotationRadians: reducedMotion ? 0 : 1.5 * Double.pi / 180 * (1 - p), opacity: 0.97)
        }
        return nil
    }
    public var dragPreview: DragPreview? {
        guard let ghost, !previewCommands.isEmpty else { return nil }
        let w = ghost.rect.width * ghost.scale
        let h = ghost.rect.height * ghost.scale
        return DragPreview(
            commands: previewCommands, sourceBounds: previewSize,
            destinationRect: Rect(
                ghost.rect.x + (ghost.rect.width - w) / 2, ghost.rect.y + (ghost.rect.height - h) / 2, w, h),
            angle: ghost.rotationRadians, opacity: ghost.opacity, generation: previewGeneration,
            contentRevision: previewContentRevision)
    }
    @discardableResult public mutating func pointerDown(
        _ control: Control, x: Double, y: Double, pointer: PointerKind = .mouse, button: Int = 0,
        touchActionNone: Bool = false, at time: Double
    ) -> Bool {
        guard accepts(time), visible, button == 0, x.isFinite, y.isFinite, exists(control), let layout,
            layout.board.clipped(to: viewport).contains(x, y)
        else { return false }
        let normalized: Control
        switch control {
        case .card(let id), .cardSurface(let id): normalized = .card(id)
        case .column: normalized = control
        default: return false
        }
        guard let rect = targetRect(normalized) else { return false }
        let hitRect: Rect
        if case .card = control { hitRect = rect.inset(-12) } else { hitRect = rect }
        guard hitRect.contains(x, y) else { return false }
        cancelPointer(at: time)
        lastTime = time
        let hold = pointer != .mouse && !touchActionNone
        session = Session(
            control: normalized, kind: pointer, start: .init(x, y), last: .init(x, y), pressedAt: time, armed: !hold,
            started: false, over: nil, offset: .init(0, 0), ghostSize: rect)
        if !hold { effects.append(.capturePointer(true)) }
        return true
    }
    @discardableResult public mutating func pointerMove(x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), x.isFinite, y.isFinite, var s = session else { return false }
        lastTime = time
        s.last = .init(x, y)
        session = s
        if !s.started {
            let distance = hypot(x - s.start.x, y - s.start.y)
            if !s.armed {
                if distance > 8 {
                    session = nil
                    effects.append(.capturePointer(false))
                    return false
                }
                return true
            }
            if distance < 5 { return true }
            beginDrag(at: time, fromHold: false)
        }
        track(at: time)
        return true
    }
    mutating func beginDrag(at time: Double, fromHold: Bool) {
        guard var s = session, !s.started, let rect = presentationRect(s.control) ?? targetRect(s.control) else {
            return
        }
        s.started = true
        s.armed = true
        s.offset = .init(s.start.x - rect.x, s.start.y - rect.y)
        s.ghostSize = rect
        session = s
        nextEdgeAt = time + 1 / 60
        capturePreview(control: s.control, size: rect)
        if fromHold {
            effects.append(.capturePointer(true))
            effects.append(.haptic)
            clickGuard = time + 0.7
            effects.append(.preventClick(until: time + 0.7))
        }
        if fromHold { track(at: time) }
    }
    func targetRect(_ control: Control) -> Rect? {
        guard let layout else { return nil }
        switch control {
        case .column(let id): return layout.columns.first { $0.id == id }?.rect
        case .card(let id), .cardSurface(let id): return layout.columns.flatMap(\.cards).first { $0.id == id }?.rect
        default: return nil
        }
    }
    func presentationRect(_ control: Control) -> Rect? {
        switch control {
        case .column(let id): return columnMotion[id]?.rect
        case .card(let id), .cardSurface(let id): return cardMotion[id]?.rect
        default: return nil
        }
    }
    mutating func track(at time: Double) {
        guard var s = session, s.started, let layout else { return }
        switch s.control {
        case .card(let id):
            let hit = layout.columns.last { $0.rect.contains(s.last.x, s.last.y) }
            s.over = hit?.id
            session = s
            guard let hit else { return }
            let kids = hit.cards.filter { $0.id != id }
            let index = kids.firstIndex { s.last.y < $0.rect.y + $0.rect.height / 2 } ?? kids.count
            if hit.cards.firstIndex(where: { $0.id == id }) == index { return }
            _ = moveCard(id, to: hit.id, index: index, at: time)
        case .column(let id):
            s.over = layout.board.contains(s.last.x, s.last.y) ? "board" : nil
            session = s
            guard s.over != nil else { return }
            let kids = layout.columns.filter { $0.id != id }
            let index = kids.firstIndex { s.last.x < $0.rect.x + $0.rect.width / 2 } ?? kids.count
            if layout.columns.firstIndex(where: { $0.id == id }) == index { return }
            _ = moveColumn(id, index: index, at: time)
        default: break
        }
    }
    public mutating func pointerUp(at time: Double, cancelled: Bool = false) {
        guard accepts(time), let s = session else { return }
        lastTime = time
        session = nil
        nextEdgeAt = nil
        effects.append(.capturePointer(false))
        guard s.started else { return }
        if !cancelled, visible, !reducedMotion, let target = targetRect(s.control) {
            landing = Landing(control: s.control, from: s.ghostRect, to: target, at: time, over: s.over)
        } else {
            dropCompleted(s.control, over: s.over)
        }
    }
    mutating func finishLanding() {
        guard let landing else { return }
        self.landing = nil
        dropCompleted(landing.control, over: landing.over)
    }
    mutating func dropCompleted(_ control: Control, over: String?) {
        previewCommands = []
        if case .card = control, let over { checkLimit(over) }
    }
    public mutating func cancelPointer(at time: Double) {
        guard accepts(time) else { return }
        pointerUp(at: time, cancelled: true)
        finishLanding()
        nextEdgeAt = nil
    }
    /// Source long-press capture swallows just the following click for 700 ms.
    public mutating func consumeClickGuard(at time: Double) -> Bool {
        guard time.isFinite, let deadline = clickGuard, time < deadline else { return false }
        clickGuard = nil
        return true
    }
    mutating func edgeScroll(at time: Double) {
        guard let s = session, s.started, let layout else {
            nextEdgeAt = nil
            return
        }
        nextEdgeAt = time + 1 / 60
        func step(_ distance: Double) -> Double { max(1, (min(1, (44 - distance) / 44) * 14).rounded()) }
        var changed = false
        if s.last.y >= layout.board.y, s.last.y <= layout.board.y + layout.board.height {
            let delta =
                s.last.x < layout.board.x + 44
                ? -step(s.last.x - layout.board.x)
                : s.last.x > layout.board.x + layout.board.width - 44
                    ? step(layout.board.x + layout.board.width - s.last.x) : 0
            if delta != 0 {
                let result = scroll(by: 0, horizontal: delta, at: time)
                changed = result.handled
            }
        }
        let vertical =
            s.last.y < viewport.y + 56
            ? -step(s.last.y - viewport.y - 12)
            : s.last.y > viewport.y + viewport.height - 56 ? step(viewport.y + viewport.height - 12 - s.last.y) : 0
        if vertical != 0 { effects.append(.scrollParent(vertical)) }
        if changed { track(at: time) }
    }
}
