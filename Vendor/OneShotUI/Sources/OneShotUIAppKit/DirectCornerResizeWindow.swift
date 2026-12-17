import AppKit

/// A window can track the bottom-right drag directly while AppKit still owns its frame.
@MainActor
open class DirectCornerResizeWindow: NSWindow {
    private struct Drag {
        let origin: NSPoint
        let initialFrame: NSRect

        func frame(at point: NSPoint, minimum: NSSize, maximum: NSSize) -> NSRect {
            let width = min(maximum.width, max(minimum.width, initialFrame.width + point.x - origin.x))
            let height = min(
                maximum.height, max(minimum.height, initialFrame.height + origin.y - point.y))
            return NSRect(
                x: initialFrame.minX, y: initialFrame.maxY - height, width: width, height: height)
        }
    }

    public var usesDirectCornerResize = false
    public var isDraggingCorner: Bool { drag != nil }
    open var canBeginDirectCornerResize: Bool { !isZoomed }
    private var drag: Drag?

    open override func sendEvent(_ event: NSEvent) {
        if let drag {
            switch event.type {
            case .leftMouseDragged, .leftMouseUp:
                let next = drag.frame(
                    at: convertPoint(toScreen: event.locationInWindow), minimum: minSize,
                    maximum: maxSize)
                if next != frame { setFrame(next, display: false) }
                if event.type == .leftMouseUp { endCornerDrag() }
                return
            case .cursorUpdate:
                return
            default:
                break
            }
        } else if beginCornerDrag(with: event) {
            return
        }
        sendUnhandledWindowEvent(event)
    }

    /// Routes events that the corner gesture did not consume.
    open func sendUnhandledWindowEvent(_ event: NSEvent) {
        super.sendEvent(event)
    }

    private func beginCornerDrag(with event: NSEvent) -> Bool {
        guard #available(macOS 15, *), usesDirectCornerResize, event.type == .leftMouseDown,
            isKeyWindow, areCursorRectsEnabled, canBeginDirectCornerResize,
            styleMask.contains(.resizable), !styleMask.contains(.fullScreen),
            event.modifierFlags.intersection([.shift, .option, .control, .command]).isEmpty
        else { return false }
        let point = convertPoint(toScreen: event.locationInWindow)
        let corner = NSRect(x: frame.maxX - 12, y: frame.minY, width: 12, height: 12)
        guard corner.contains(point) else { return false }
        willBeginDirectCornerResize()
        drag = Drag(origin: point, initialFrame: frame)
        disableCursorRects()
        NSCursor.frameResize(position: .bottomRight, directions: .all).set()
        return true
    }

    private func endCornerDrag() {
        guard drag != nil else { return }
        drag = nil
        // AppKit resolves the cursor under the pointer when tracking resumes.
        enableCursorRects()
        didEndDirectCornerResize()
    }

    open func willBeginDirectCornerResize() {}

    open func didEndDirectCornerResize() {
        contentView?.needsLayout = true
        contentView?.needsDisplay = true
    }

    open override func resignKey() {
        endCornerDrag()
        super.resignKey()
    }

    open override func close() {
        endCornerDrag()
        super.close()
    }
}
