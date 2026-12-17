import Foundation

extension UIImageLightbox {
    @discardableResult public mutating func pointerDown(
        id: Int, x: Double, y: Double, target: PointerTarget, kind: PointerKind = .mouse, button: Int = 0,
        at time: Double
    ) -> Bool {
        guard accepts(time), available, phase == .open, button == 0, x.isFinite, y.isFinite,
            layout?.stage.contains(x, y) == true, points[id] == nil, points.count < 8
        else { return false }
        lastTime = time
        points[id] = Point(x: x, y: y, kind: kind, target: target)
        order.append(id)
        effects.append(.capturePointer(id: id, captured: true))
        if points.count == 2 {
            let d = pointerDistance()
            pinch = Pinch(distance: d > 0 ? d : 1, zoom: zoom)
            pan = nil
            moved = true
            fx.set(0, at: time, duration: 0.35, curve: .spring(0.3), snap: reducedMotion)
            fy.set(0, at: time, duration: 0.35, curve: .spring(0.3), snap: reducedMotion)
        } else if points.count == 1, target == .image {
            pan = Pan(id: id, x: x, y: y, fromX: zx.value, fromY: zy.value, kind: kind)
            moved = false
        }
        rebuildLayout()
        return true
    }
    func pointerDistance() -> Double {
        guard order.count >= 2, let a = points[order[0]], let b = points[order[1]] else { return 0 }
        return hypot(a.x - b.x, a.y - b.y)
    }
    @discardableResult public mutating func pointerMove(id: Int, x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), available, phase == .open, x.isFinite, y.isFinite, var point = points[id] else {
            return false
        }
        if let pan {
            let dx = x - pan.x
            let dy = y - pan.y
            guard dx.isFinite, dy.isFinite, (pan.fromX + dx).isFinite, (pan.fromY + dy).isFinite else { return false }
        }
        point.x = x
        point.y = y
        points[id] = point
        lastTime = time
        if let pinch, points.count >= 2 {
            let candidate = pinch.zoom * pointerDistance() / pinch.distance
            guard candidate.isFinite else { return true }
            setZoom(candidate, at: time, immediate: true)
            return true
        }
        guard var current = pan, current.id == id else { return true }
        let dx = x - current.x
        let dy = y - current.y
        if abs(dx) + abs(dy) > 4 {
            current.moved = true
            moved = true
        }
        pan = current
        if zoom > 1 {
            panX = current.fromX + dx
            panY = current.fromY + dy
            zx.reset(panX)
            zy.reset(panY)
        } else if abs(dy) > abs(dx), dy > 0 {
            fy.reset(dy * 0.8)
            fx.reset(0)
            fo.reset(max(0.4, 1 - dy / 500))
        } else {
            fx.reset(dx)
            fy.reset(0)
            fo.reset(1)
        }
        rebuildLayout()
        return true
    }
    public mutating func pointerUp(
        id: Int, x: Double, y: Double, clickCount: Int = 1, at time: Double, cancelled: Bool = false
    ) {
        guard accepts(time), x.isFinite, y.isFinite, let point = points[id] else { return }
        if cancelled {
            cancelPointers(at: time)
            return
        }
        _ = pointerMove(id: id, x: x, y: y, at: time)
        lastTime = time
        points.removeValue(forKey: id)
        order.removeAll { $0 == id }
        effects.append(.capturePointer(id: id, captured: false))
        if pinch != nil {
            if points.count < 2 {
                pinch = nil
                endPinch(at: time)
            }
            pan = nil
            return
        }
        guard let current = pan, current.id == id else {
            if points.isEmpty, point.target == .stageBackground, !moved { close(at: time) }
            return
        }
        pan = nil
        let dx = x - current.x
        let dy = y - current.y
        let didMove = current.moved || abs(dx) + abs(dy) > 4
        if point.kind != .mouse, !didMove {
            if let lastTap, time - lastTap < 0.3 {
                self.lastTap = nil
                setZoom(zoom > 1 ? 1 : 2.2, at: time)
            } else {
                lastTap = time
            }
        }
        if zoom == 1 {
            if dy > 110, dy > abs(dx) {
                close(at: time)
            } else if abs(dx) > 60, abs(dx) > abs(dy) {
                navigate(to: index + (dx < 0 ? 1 : -1), at: time)
            } else {
                settle(at: time)
            }
        }
        if point.kind == .mouse, !didMove {
            if clickCount >= 2 { setZoom(zoom > 1 ? 1 : 2.2, at: time) } else if zoom == 1 { setZoom(2.2, at: time) }
        }
        clearMovedAt = time + 1.0 / 60
        rebuildLayout()
    }
    /// Absolute host magnification, also used by two-pointer pinch updates.
    public mutating func pinchZoom(to value: Double, at time: Double) {
        guard accepts(time), value.isFinite, available, phase == .open else { return }
        moved = true
        fx.set(0, at: time, duration: 0.35, curve: .spring(0.3), snap: reducedMotion)
        fy.set(0, at: time, duration: 0.35, curve: .spring(0.3), snap: reducedMotion)
        setZoom(value, at: time, immediate: true)
    }
    public mutating func endPinch(at time: Double) {
        guard accepts(time), isPresented else { return }
        lastTime = time
        if zoom < 1.08 { setZoom(1, at: time) }
        clearMovedAt = time + 1.0 / 60
        rebuildLayout()
    }
    public mutating func cancelPointers(at time: Double) {
        guard accepts(time), !points.isEmpty || pan != nil || pinch != nil else { return }
        lastTime = time
        for id in order { effects.append(.capturePointer(id: id, captured: false)) }
        points.removeAll(keepingCapacity: true)
        order.removeAll(keepingCapacity: true)
        pinch = nil
        pan = nil
        moved = true
        clearMovedAt = time + 1.0 / 60
        if isPresented { settle(at: time) }
    }
}
