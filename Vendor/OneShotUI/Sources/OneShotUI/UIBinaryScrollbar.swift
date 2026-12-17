import Foundation

/// Pure themed scrollbar geometry. `value` and `physicalExtent` are deliberately
/// in the scroll container's physical coordinates: a huge HexEditor's capped
/// scrollbar is coarse, while its wheel and cursor still use fine logical rows.
public struct UIBinaryScrollbar: Sendable, Equatable {
    public enum Axis: String, Sendable { case vertical, horizontal }
    public let axis: Axis, track, thumb: Rect, physicalValue, physicalMaximum, page: Double
    public init?(
        axis: Axis, in track: Rect, physicalExtent: Double, viewportExtent: Double, value: Double,
        minimumThumb: Double = 24
    ) {
        guard UIBinaryGeometry.valid(track), track.width > 0, track.height > 0,
            [physicalExtent, viewportExtent, value, minimumThumb].allSatisfy(\.isFinite), physicalExtent > 0,
            viewportExtent > 0, physicalExtent > viewportExtent, minimumThumb >= 0
        else { return nil }
        let length = axis == .vertical ? track.height : track.width
        let maximum = physicalExtent - viewportExtent
        let current = min(maximum, max(0, value))
        let thumbLength = min(length, max(minimumThumb, length * viewportExtent / physicalExtent))
        let travel = max(0, length - thumbLength)
        let position = travel * (current / maximum)
        self.axis = axis
        self.track = track
        physicalValue = current
        physicalMaximum = maximum
        page = viewportExtent
        thumb =
            axis == .vertical
            ? Rect(track.x, track.y + position, track.width, thumbLength)
            : Rect(track.x + position, track.y, thumbLength, track.height)
    }
    public var travel: Double {
        axis == .vertical ? max(0, track.height - thumb.height) : max(0, track.width - thumb.width)
    }
    public func grabOffset(atX x: Double, y: Double) -> Double? {
        guard x.isFinite, y.isFinite, thumb.contains(x, y) else { return nil }
        return axis == .vertical ? y - thumb.y : x - thumb.x
    }
    /// Exact endpoints, including a pointer dragged beyond the track. Returning
    /// nil for a degenerate track avoids fabricating motion from invalid input.
    public func value(atX x: Double, y: Double, grabOffset: Double) -> Double? {
        guard x.isFinite, y.isFinite, grabOffset.isFinite, travel > 0 else { return nil }
        let pointer = axis == .vertical ? y : x
        let start = axis == .vertical ? track.y : track.x
        let thumbLength = axis == .vertical ? thumb.height : thumb.width
        let offset = min(thumbLength, max(0, grabOffset))
        let distance = pointer - start - offset
        // Reconstructing a pointer from fractional glyph/track widths can lose
        // an ULP. Preserve exact endpoints without adding a pixel-sized snap.
        let tolerance = min(travel / 4, max(max(pointer.ulp, start.ulp), max(offset.ulp, travel.ulp)) * 4)
        if distance <= tolerance { return 0 }
        if distance >= travel - tolerance { return physicalMaximum }
        return min(1, max(0, distance / travel)) * physicalMaximum
    }
    /// Page toward the pointer, never jump the thumb to an arbitrary byte.
    public func pageTarget(atX x: Double, y: Double) -> Double? {
        guard x.isFinite, y.isFinite, track.contains(x, y), !thumb.contains(x, y) else { return nil }
        let before = axis == .vertical ? y < thumb.y : x < thumb.x
        return min(physicalMaximum, max(0, physicalValue + (before ? -page : page)))
    }
    public func draw<L: ControlDrawing>(
        id: String, clip: Rect, active: Bool = false, focused: Bool = false, hovered: Bool = false, into list: inout L
    ) {
        guard UIBinaryGeometry.valid(clip) else { return }
        let hitRect = track.clipped(to: clip)
        guard hitRect.width > 0, hitRect.height > 0 else { return }
        let inset = min(2, min(track.width, track.height) / 4)
        let visibleThumb = Rect(
            thumb.x + inset, thumb.y + inset, max(0, thumb.width - 2 * inset), max(0, thumb.height - 2 * inset))
        list.commands.append(.clip(hitRect))
        list.commands.append(.rounded(track, min(track.width, track.height) / 2, .line.opacity(0.55)))
        list.commands.append(
            .rounded(
                visibleThumb, min(visibleThumb.width, visibleThumb.height) / 2,
                (active || focused ? Ink.text : Ink.muted).opacity(active || focused || hovered ? 0.85 : 0.62)))
        list.commands.append(.unclip)
        var hit = ControlRegion<L.Action>(
            hitRect, .choose, id,
            accessibility: .init(
                label: axis == .vertical ? "Scroll bytes vertically" : "Scroll bytes horizontally", role: .group))
        // Pointer chrome does not add a Tab stop; the grid owns byte navigation.
        hit.accessibility.hidden = true
        hit.accessibility.value = physicalValue
        hit.accessibility.minimum = 0
        hit.accessibility.maximum = physicalMaximum
        list.hits.append(hit)
    }
}

extension UIBinaryHexEditor {
    struct ScrollbarDrag: Sendable { let axis: UIBinaryScrollbar.Axis, grabOffset: Double }
    public var isDraggingScrollbar: Bool { scrollbarDrag != nil }
    /// Overlay bars preserve the authored Hex viewport height and pinned gutter.
    /// Their trailing corner does not overlap either track's pointer target.
    public var scrollbars: [UIBinaryScrollbar] {
        guard let g = layout else { return [] }
        let thickness = min(coarse ? 16.0 : 10.0, min(g.grid.width, g.rows.height))
        let hasVertical = g.maximumTop > 0
        let hasHorizontal = g.contentWidth > g.grid.width
        guard thickness > 0 else { return [] }
        var result: [UIBinaryScrollbar] = []
        if hasVertical {
            let track = Rect(
                g.grid.x + g.grid.width - thickness, g.rows.y, thickness,
                max(0, g.rows.height - (hasHorizontal ? thickness : 0)))
            if let bar = UIBinaryScrollbar(
                axis: .vertical, in: track, physicalExtent: g.physicalExtent, viewportExtent: g.viewHeight,
                value: logicalTop / max(1, g.scrollRatio), minimumThumb: coarse ? 32 : 24)
            {
                result.append(bar)
            }
        }
        if hasHorizontal {
            let track = Rect(
                g.grid.x, g.grid.y + g.grid.height - thickness, max(0, g.grid.width - (hasVertical ? thickness : 0)),
                thickness)
            if let bar = UIBinaryScrollbar(
                axis: .horizontal, in: track, physicalExtent: g.contentWidth, viewportExtent: g.grid.width,
                value: horizontal, minimumThumb: coarse ? 32 : 24)
            {
                result.append(bar)
            }
        }
        return result
    }
    func scrollbar(atX x: Double, y: Double) -> UIBinaryScrollbar? {
        guard x.isFinite, y.isFinite, readableViewport.contains(x, y) else { return nil }
        return scrollbars.first { $0.track.contains(x, y) }
    }
    mutating func setScrollbar(_ axis: UIBinaryScrollbar.Axis, to value: Double, at now: Double) {
        guard accepts(now), value.isFinite, let g = layout else { return }
        menu = nil
        if axis == .vertical {
            scrollPhysical(to: value, at: now)
        } else {
            lastTime = now
            horizontal = min(max(0, g.contentWidth - g.grid.width), max(0, value))
        }
    }
    @discardableResult mutating func beginScrollbar(x: Double, y: Double, button: Int, at now: Double) -> Bool {
        guard accepts(now), visible, button == 0, let bar = scrollbar(atX: x, y: y) else { return false }
        cancelPointer(at: now)
        lastTime = now
        menu = nil
        if let grab = bar.grabOffset(atX: x, y: y), bar.travel > 0 {
            scrollbarDrag = .init(axis: bar.axis, grabOffset: grab)
            effects.append(.capturePointer(true))
        } else if let target = bar.pageTarget(atX: x, y: y) {
            setScrollbar(bar.axis, to: target, at: now)
        }
        return true
    }
    @discardableResult mutating func dragScrollbar(x: Double, y: Double, at now: Double) -> Bool {
        guard accepts(now), visible, x.isFinite, y.isFinite, let drag = scrollbarDrag,
            let bar = scrollbars.first(where: { $0.axis == drag.axis }),
            let value = bar.value(atX: x, y: y, grabOffset: drag.grabOffset)
        else { return false }
        setScrollbar(drag.axis, to: value, at: now)
        return true
    }
    func drawScrollbars<L: ControlDrawing>(id: String, focused: String?, hovered: String?, into list: inout L) {
        guard let g = layout else { return }
        let clip = g.grid.clipped(to: readableViewport)
        list.commands.append(.clipRounded(g.grid, 6))
        for bar in scrollbars {
            let value = id + ".scrollbar." + bar.axis.rawValue
            bar.draw(
                id: value, clip: clip, active: scrollbarDrag?.axis == bar.axis, focused: focused == value,
                hovered: hovered == value, into: &list)
        }
        list.commands.append(.unclip)
    }
    func rejectsScrollbarCell(atX x: Double, y: Double) -> Bool { scrollbars.contains { $0.track.contains(x, y) } }
    @discardableResult mutating func scrollbarKey(
        _ key: String, focused: String?, at now: Double, modifiers: UICompositeModifiers
    ) -> Bool {
        guard accepts(now), visible, !modifiers.reservesNavigation,
            let bar = scrollbars.first(where: { focused == prefix + ".scrollbar." + $0.axis.rawValue })
        else { return false }
        let target: Double
        switch key {
        case .home: target = 0
        case .end: target = bar.physicalMaximum
        case .pageUp: target = bar.physicalValue - bar.page
        case .pageDown: target = bar.physicalValue + bar.page
        case .arrowUp where bar.axis == .vertical: target = bar.physicalValue - (layout?.rowHeight ?? 20)
        case .arrowDown where bar.axis == .vertical: target = bar.physicalValue + (layout?.rowHeight ?? 20)
        case .arrowLeft where bar.axis == .horizontal: target = bar.physicalValue - 20
        case .arrowRight where bar.axis == .horizontal: target = bar.physicalValue + 20
        case .escape:
            guard scrollbarDrag != nil else { return false }
            cancelPointer(at: now)
            return true
        default: return false
        }
        setScrollbar(bar.axis, to: min(bar.physicalMaximum, max(0, target)), at: now)
        return true
    }
}
