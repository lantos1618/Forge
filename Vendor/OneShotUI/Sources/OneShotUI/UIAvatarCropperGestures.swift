import Foundation

extension UIAvatarCropper {
    @discardableResult public mutating func pointerDown(
        id: Int, control: Control = .crop, x: Double, y: Double, at time: Double
    ) -> Bool {
        guard accepts(time), visible, x.isFinite, y.isFinite, viewport.contains(x, y), let layout else { return false }
        if control == .zoom {
            guard layout.slider.hitRect.contains(x, y), sliderPointer == nil, points[id] == nil else { return false }
            lastTime = time
            sliderPointer = id
            sliderDrag.begin(id: "zoom", layout: layout.slider, x: x, value: sliderValue)
            effects.append(.capturePointer(id: id, captured: true))
            effects.append(.focus(.zoom))
            _ = setSliderValue(sliderDrag.value(at: x, layout: layout.slider, configuration: sliderValue), at: time)
            return true
        }
        guard control == .crop, presentedCropBox?.contains(x, y) == true, sliderPointer != id else { return false }
        var next = points
        var order = pointOrder
        next[id] = .init(x, y)
        if points[id] == nil { order.append(id) }
        var distance = 1.0
        if next.count == 2 {
            guard let a = next[order[0]], let b = next[order[1]], (a.x - b.x).isFinite, (a.y - b.y).isFinite else {
                return false
            }
            distance = hypot(a.x - b.x, a.y - b.y)
            guard distance.isFinite else { return false }
            if distance == 0 { distance = 1 }
        }
        lastTime = time
        points = next
        pointOrder = order
        effects.append(.capturePointer(id: id, captured: true))
        if points.count == 2 {
            pinch = Pinch(distance: distance, zoom: zoom)
            pan = nil
        } else if points.count == 1 {
            pan = Pan(start: .init(x, y), offset: visibleOffset)
            effects.append(.focus(.crop))
        }
        return true
    }
    @discardableResult public mutating func pointerMove(id: Int, x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), visible, x.isFinite, y.isFinite else { return false }
        if sliderPointer == id, let layout {
            let value = sliderDrag.value(at: x, layout: layout.slider, configuration: sliderValue)
            lastTime = time
            _ = setSliderValue(value, at: time)
            return true
        }
        guard points[id] != nil else { return false }
        var next = points
        next[id] = .init(x, y)
        var nextZoom: Double?
        var nextOffset: UIChartVertex?
        if let pinch, next.count >= 2 {
            guard let a = next[pointOrder[0]], let b = next[pointOrder[1]], (a.x - b.x).isFinite, (a.y - b.y).isFinite
            else { return false }
            let distance = hypot(a.x - b.x, a.y - b.y)
            guard distance.isFinite else { return false }
            let ratio = distance / pinch.distance
            nextZoom = ratio.isFinite ? min(3, max(1, pinch.zoom * min(3 / pinch.zoom, ratio))) : 3
        } else if let pan {
            let dx = x - pan.start.x
            let dy = y - pan.start.y
            let candidate = UIChartVertex(pan.offset.x + dx, pan.offset.y + dy)
            guard dx.isFinite, dy.isFinite, candidate.x.isFinite, candidate.y.isFinite else { return false }
            nextOffset = candidate
        }
        lastTime = time
        points = next
        if let nextZoom { _ = setZoom(nextZoom, at: time) }
        if let nextOffset { _ = setOffset(nextOffset, at: time) }
        return true
    }
    /// Source pan has no onPanEnd callback: a final up coordinate does not invent
    /// another pan movement. After a pinch ends, the remaining finger stays idle
    /// until another down, exactly as usePinchPan's pointer map does.
    @discardableResult public mutating func pointerUp(
        id: Int, x: Double, y: Double, at time: Double, cancelled: Bool = false
    ) -> Bool {
        guard accepts(time), x.isFinite, y.isFinite else { return false }
        if sliderPointer == id {
            lastTime = time
            sliderPointer = nil
            sliderDrag.end()
            effects.append(.capturePointer(id: id, captured: false))
            return true
        }
        guard points[id] != nil else { return false }
        lastTime = time
        points[id] = nil
        pointOrder.removeAll { $0 == id }
        effects.append(.capturePointer(id: id, captured: false))
        if cancelled {
            pan = nil
            pinch = nil
        } else if pinch != nil {
            if points.count < 2 { pinch = nil }
        } else {
            pan = nil
        }
        return true
    }
    public mutating func cancelPointers(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        for id in pointOrder { effects.append(.capturePointer(id: id, captured: false)) }
        if let sliderPointer { effects.append(.capturePointer(id: sliderPointer, captured: false)) }
        points = [:]
        pointOrder = []
        pan = nil
        pinch = nil
        sliderPointer = nil
        sliderDrag.end()
    }
}
