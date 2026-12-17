import AppKit
import OneShotUI
import SwiftUI

/// OneShotUI owns the drag, magnet and reset state. The host reserves enough
/// space for the native editor and maps window points onto the local track.
struct PaneTrack {
    var split: UISplitPane
    let across: Bool
    let extent: Double
    let limits: ClosedRange<Double>
    let initial: Double
    var time: Double { ProcessInfo.processInfo.systemUptime }
    var position: Double {
        guard let layout = split.layout else { return initial }
        return clamp(across ? layout.first.width : layout.first.height, limits.lowerBound, limits.upperBound)
    }

    init(
        across: Bool, extent: Double, limits: ClosedRange<Double>, initial: Double, reset: Double, name: String
    ) {
        self.across = across
        self.extent = extent
        self.limits = limits
        self.initial = initial
        let bounds = Rect(0, 0, across ? extent : 12, across ? 12 : extent)
        let natural = 100 * reset / extent
        var marks: [UIMagnet.Mark] = [.point(natural, label: "Default")]
        for fraction in [1.0 / 3, 0.5, 2.0 / 3, 0.75]
        where limits.contains(fraction * extent) && abs(fraction * extent - reset) > 22 {
            marks.append(.point(100 * fraction))
        }
        split = UISplitPane(
            defaultSize: natural, min: 0, max: 100 * limits.upperBound / extent,
            direction: across ? .horizontal : .vertical, stackBelow: 0, label: name, magnets: .custom(marks))
        let now = ProcessInfo.processInfo.systemUptime
        split.prepare(in: bounds, viewport: bounds, at: now, reducedMotion: true)
        split.setValue(100 * initial / extent, at: now)
    }
    mutating func begin() {
        split.pointerDown(x: across ? initial : 6, y: across ? 6 : initial, at: time)
    }
    mutating func move(_ delta: Double, free: Bool) {
        let p = clamp(initial + delta, limits.lowerBound, limits.upperBound)
        split.pointerMove(x: across ? p : 6, y: across ? 6 : p, modifiers: free ? [.option] : [], at: time)
        _ = split.takeEffects()
    }
    mutating func end() {
        let p = position
        split.pointerUp(x: across ? p : 6, y: across ? 6 : p, at: time)
    }
    mutating func reset() { split.doubleClick(at: time) }
    mutating func nudge(_ direction: Double) {
        let p = clamp(position + direction * 12, limits.lowerBound, limits.upperBound)
        split.setValue(p * 100 / extent, at: time)
    }
}

struct PaneDivider: NSViewRepresentable {
    let name: String
    let across: Bool
    let extent: CGFloat
    let limits: ClosedRange<CGFloat>
    let initial: CGFloat
    let natural: CGFloat
    let set: (CGFloat?) -> Void
    func track() -> PaneTrack {
        .init(
            across: across, extent: extent, limits: Double(limits.lowerBound)...Double(limits.upperBound),
            initial: initial, reset: natural, name: name)
    }
    func makeNSView(context: Context) -> Handle { Handle(self) }
    func updateNSView(_ view: Handle, context: Context) {
        view.host = self
        view.setAccessibilityValue("\(Int(initial.rounded())) points")
    }

    final class Handle: NSView {
        var host: PaneDivider
        var reversed = false
        var drag: PaneTrack?
        var start = CGPoint.zero
        var hovering = false
        override var acceptsFirstResponder: Bool { true }
        override var isFlipped: Bool { true }
        init(_ host: PaneDivider) {
            self.host = host
            super.init(frame: .zero)
            toolTip = "Drag to resize. Double-click to reset. Hold Option to ignore snapping."
            setAccessibilityElement(true)
            setAccessibilityRole(.splitter)
            setAccessibilityLabel(host.name)
            setAccessibilityHelp(toolTip)
        }
        required init?(coder: NSCoder) { fatalError("Use init(host:)") }
        override func resetCursorRects() {
            addCursorRect(bounds, cursor: host.across ? .resizeLeftRight : .resizeUpDown)
        }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas { removeTrackingArea(area) }
            addTrackingArea(
                .init(
                    rect: bounds, options: [.activeInKeyWindow, .mouseEnteredAndExited, .inVisibleRect],
                    owner: self, userInfo: nil))
        }
        override func mouseEntered(with event: NSEvent) {
            hovering = true
            needsDisplay = true
        }
        override func mouseExited(with event: NSEvent) {
            hovering = false
            needsDisplay = true
        }
        override func draw(_ dirtyRect: NSRect) {
            let active = hovering || drag != nil || window?.firstResponder === self
            let thick: CGFloat = active ? 2 : 1
            let line =
                host.across
                ? CGRect(x: bounds.midX - thick / 2, y: 0, width: thick, height: bounds.height)
                : CGRect(x: 0, y: bounds.midY - thick / 2, width: bounds.width, height: thick)
            NSColor(active ? accentBlue : rim).setFill()
            line.fill()
            let grip =
                host.across
                ? CGRect(x: bounds.midX - 1.5, y: bounds.midY - 14, width: 3, height: 28)
                : CGRect(x: bounds.midX - 14, y: bounds.midY - 1.5, width: 28, height: 3)
            NSColor(active ? accentBlue : muted.opacity(0.58)).setFill()
            NSBezierPath(roundedRect: grip, xRadius: 1.5, yRadius: 1.5).fill()
        }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(self)
            if event.clickCount == 2 {
                reset()
                return
            }
            start = event.locationInWindow
            drag = host.track()
            drag?.begin()
            needsDisplay = true
        }
        override func mouseDragged(with event: NSEvent) {
            let p = event.locationInWindow
            drag?.move(
                (reversed ? -1 : 1) * (host.across ? p.x - start.x : start.y - p.y),
                free: event.modifierFlags.contains(.option))
            if let drag { host.set(drag.position.rounded()) }
        }
        override func mouseUp(with event: NSEvent) {
            drag?.end()
            drag = nil
            needsDisplay = true
        }
        private func reset() {
            var session = host.track()
            session.reset()
            drag = nil
            host.set(nil)
            needsDisplay = true
        }
        private func nudge(_ direction: Double) {
            var session = host.track()
            session.nudge(direction)
            host.set(session.position.rounded())
        }
        override func accessibilityPerformIncrement() -> Bool {
            nudge(1)
            return true
        }
        override func accessibilityPerformDecrement() -> Bool {
            nudge(-1)
            return true
        }
        override func resignFirstResponder() -> Bool {
            needsDisplay = true
            return true
        }
        override func becomeFirstResponder() -> Bool {
            needsDisplay = true
            return true
        }
        override func keyDown(with event: NSEvent) {
            if event.keyCode == 36 {
                reset()
            } else if event.keyCode == (host.across ? 123 : 126) {
                nudge(reversed ? 1 : -1)
            } else if event.keyCode == (host.across ? 124 : 125) {
                nudge(reversed ? -1 : 1)
            } else {
                super.keyDown(with: event)
            }
        }
    }
}
