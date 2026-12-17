import Foundation

/// State and composition primitives for the v0.13 overlay parts. The host owns
/// native responders, input masks and async providers; effects are requests.
public enum UIOverlayParts {
    public enum Kind: Sendable {
        case dialog, sheet, alertDialog, popover, tooltip, hoverCard
        public var modal: Bool { self == .dialog || self == .sheet || self == .alertDialog }
    }
    public struct ClickEvent: Sendable {
        public private(set) var defaultPrevented = false
        public init() {}
        public mutating func preventDefault() { defaultPrevented = true }
    }
    public struct Trigger: Sendable {
        public var id, label: String
        public var disabled: Bool
        /// `id` may be shared by nested roots, the equivalent of nested asChild.
        public init(id: String, label: String, disabled: Bool = false) {
            self.id = id
            self.label = label
            self.disabled = disabled
        }
    }
    public enum Part: Sendable, Equatable {
        case title(id: String, text: String)
        case description(id: String, text: String)
        case header(id: String)
        case footer(id: String)
        case close(id: String)
        case cancel(id: String)
        case action(id: String)
        case custom(id: String)
        public var id: String {
            switch self {
            case .title(let id, _), .description(let id, _), .header(let id), .footer(let id), .close(let id),
                .cancel(let id), .action(let id), .custom(let id):
                id
            }
        }
    }
    public struct Content: Sendable {
        public var parts: [Part], width: Double, side: UIFloatingSide, align: Align, sideOffset: Double?, arrow: Bool,
            sheetSide: UISheetSide, responsive: Bool, ariaLabel: String?
        public init(
            parts: [Part], width: Double = 420, side: UIFloatingSide = .bottom, align: Align = .start,
            sideOffset: Double? = nil, arrow: Bool = false, sheetSide: UISheetSide = .end, responsive: Bool = true,
            ariaLabel: String? = nil
        ) {
            self.parts = parts
            self.width = width
            self.side = side
            self.align = align
            self.sideOffset = sideOffset
            self.arrow = arrow
            self.sheetSide = sheetSide
            self.responsive = responsive
            self.ariaLabel = ariaLabel
        }
        public var title: String? {
            parts.compactMap {
                if case .title(_, let text) = $0 { return text }
                return nil
            }.first
        }
        public var description: String? {
            parts.compactMap {
                if case .description(_, let text) = $0 { return text }
                return nil
            }.first
        }
        public var titleID: String? {
            parts.compactMap {
                if case .title(let id, _) = $0 { return id }
                return nil
            }.first
        }
        public var descriptionID: String? {
            parts.compactMap {
                if case .description(let id, _) = $0 { return id }
                return nil
            }.first
        }
    }
    public enum Align: Sendable { case start, center, end }
    public struct Context: Sendable {
        public let id: String, bounds: Rect, coarse: Bool, interactive: Bool, time: Double, reducedMotion: Bool
    }
    public struct FocusRequest: Sendable, Equatable { public let token: UInt64, id: String }
    public enum Effect: Sendable, Equatable {
        case openChanged(owner: String, open: Bool)
        case focus(FocusRequest)
        case restoreFocus(FocusRequest)
        case requestConfirm(owner: String, request: UIAsyncAlertDialog.Request)
        case announce(String)
        case exitComplete(owner: String)
    }
    /// Explicit ancestry lets the top modal admit its own nested nonmodal parts.
    public struct Stack: Sendable {
        public private(set) var modalIDs: [String] = []
        public init() {}
        public mutating func synchronize(_ id: String, open: Bool) {
            if open { if !modalIDs.contains(id) { modalIDs.append(id) } } else { modalIDs.removeAll { $0 == id } }
        }
        public var activeModal: String? { modalIDs.last }
        public func admits(_ id: String, ancestors: [String] = []) -> Bool {
            activeModal.map { $0 == id || ancestors.contains($0) } ?? true
        }
    }
}

/// Caller content is a value, independent of any fixture. It can draw arbitrary
/// controls and images, own native fields, and receive its own action IDs.
public protocol UIOverlayPartsContent: Sendable {
    var composition: UIOverlayParts.Content { get }
    var nativeFocusIDs: [String] { get }
    var nativeFocusRegions: [String: Rect] { get }
    mutating func mount()
    mutating func alertState(pending: Bool, error: String?)
    mutating func unmount()
    mutating func measure(width: Double, coarse: Bool) -> Double
    mutating func prepare(_ context: UIOverlayParts.Context) -> DrawingList<ControlAction>
    mutating func activate(_ id: String, at time: Double) -> Bool
}
extension UIOverlayPartsContent {
    public var nativeFocusIDs: [String] { [] }
    public var nativeFocusRegions: [String: Rect] { [:] }
    public mutating func mount() {}
    public mutating func alertState(pending: Bool, error: String?) {}
    public mutating func unmount() {}
    public mutating func activate(_ id: String, at time: Double) -> Bool { false }
}

extension UIOverlayParts {
    public struct Root<Panel: UIOverlayPartsContent>: Sendable {
        public let id: String, kind: Kind, controlled: Bool
        public var trigger: Trigger
        public private(set) var content: Panel, open: Bool, mounted: Bool, alive = true
        private(set) var lastTime = 0.0
        public private(set) var panel = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), anchor = Rect(0, 0, 0, 0)
        public private(set) var actualFocus: String?, pendingFocus: FocusRequest?
        private(set) var available = false, reducedMotion = false
        public private(set) var resolvedSide: UIFloatingSide = .bottom
        private(set) var scrollOffset = 0.0, maximumScroll = 0.0
        private var entryAt: Double?, exitAt: Double?, focusOnPrepare = false, initialOpen = false, serial: UInt64 = 0
        private var effects: [Effect] = [], drawing = DrawingList<ControlAction>(width: 0, height: 0)
        private var focusIDs: [String] = [], lockedSide: UIFloatingSide?, hoverIntent: UIHoverIntent
        private var alert: UIAsyncAlertDialog?
        /// Captured computed pose is the start of a reversed animation. A fresh
        /// entrance derives its directional offsets after placement resolves.
        private struct Pose: Sendable {
            var opacity = 1.0, scale = 1.0, x = 0.0, y = 0.0, travel = 0.0, scrim = 1.0
            static func mix(_ a: Self, _ b: Self, _ t: Double) -> Self {
                .init(
                    opacity: a.opacity + (b.opacity - a.opacity) * t, scale: a.scale + (b.scale - a.scale) * t,
                    x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t, travel: a.travel + (b.travel - a.travel) * t,
                    scrim: a.scrim + (b.scrim - a.scrim) * t)
            }
        }
        private var motionFrom = Pose(), freshEntrance = true
        private var entryDuration: Double {
            reducedMotion ? 0.15 : (kind == .tooltip ? 0.12 : (kind == .popover || kind == .hoverCard ? 0.3 : 0.4))
        }
        private var exitDuration: Double {
            reducedMotion ? 0.1 : (kind == .sheet ? 0.25 : (kind == .dialog || kind == .alertDialog ? 0.15 : 0.12))
        }
        private var scrimDuration: Double { reducedMotion ? (open ? 0.15 : 0.1) : 0.2 }
        private var presenceExitDuration: Double { kind.modal ? max(exitDuration, scrimDuration) : exitDuration }
        private func hiddenPose(entering: Bool) -> Pose {
            if reducedMotion { return Pose(opacity: entering && kind == .sheet ? 1 : 0, scrim: 0) }
            switch kind {
            case .dialog, .alertDialog:
                return Pose(opacity: 0, scale: entering ? 0.94 : 0.96, y: entering ? 8 : 0, scrim: 0)
            case .sheet: return Pose(travel: 1, scrim: 0)
            case .popover, .hoverCard: return Pose(opacity: 0, scale: 0.97, y: resolvedSide == .top ? 4 : -4, scrim: 0)
            case .tooltip:
                switch resolvedSide {
                case .right: return Pose(opacity: 0, x: -4, scrim: 0)
                case .left: return Pose(opacity: 0, x: 4, scrim: 0)
                case .top: return Pose(opacity: 0, y: 3, scrim: 0)
                case .bottom: return Pose(opacity: 0, y: -3, scrim: 0)
                }
            }
        }
        private func pose(at time: Double) -> Pose {
            let from: Pose
            let to: Pose
            let elapsed: Double
            let progress: Double
            if let exitAt {
                from = motionFrom
                to = hiddenPose(entering: false)
                elapsed = max(0, time - exitAt)
                progress = UIFeedbackCurve.bezier(elapsed / exitDuration, 0.4, 0, 1, 1)
            } else if let entryAt {
                from = freshEntrance ? hiddenPose(entering: true) : motionFrom
                to = Pose()
                elapsed = max(0, time - entryAt)
                let fraction = elapsed / entryDuration
                if reducedMotion {
                    progress = min(1, fraction)
                } else if kind == .tooltip {
                    progress = UIFeedbackCurve.bezier(fraction, 0, 0, 0.58, 1)
                } else {
                    progress = (kind == .sheet ? UIFeedbackCurve.soft : UIFeedbackCurve.spring).value(fraction)
                }
            } else {
                return Pose()
            }
            var result = Pose.mix(from, to, progress)
            let scrimProgress =
                exitAt != nil
                ? UIFeedbackCurve.bezier(elapsed / scrimDuration, 0.4, 0, 1, 1) : min(1, elapsed / scrimDuration)
            result.scrim = from.scrim + (to.scrim - from.scrim) * scrimProgress
            result.opacity = min(1, max(0, result.opacity))
            result.scrim = min(1, max(0, result.scrim))
            if reducedMotion {
                result.scale = 1
                result.x = 0
                result.y = 0
                result.travel = 0
            }
            return result
        }
        public init(
            id: String, kind: Kind, trigger: Trigger, content: Panel, open: Bool? = nil, defaultOpen: Bool = false,
            openDelay: Double? = nil, closeDelay: Double? = nil
        ) {
            self.id = id
            self.kind = kind
            self.trigger = trigger
            self.content = content
            controlled = open != nil
            self.open = open ?? defaultOpen
            mounted = self.open
            hoverIntent = UIHoverIntent(
                openDelay: openDelay ?? (kind == .tooltip ? 0.4 : 0.3),
                closeDelay: closeDelay ?? (kind == .tooltip ? 0 : 0.15))
            initialOpen = self.open
            if mounted {
                self.content.mount()
                focusOnPrepare = kind.modal || kind == .popover
            }
            if kind == .alertDialog {
                alert = UIAsyncAlertDialog(
                    title: content.composition.title ?? "", description: content.composition.description ?? "",
                    confirmLabel: "Archive", tone: .normal, open: self.open)
            }
        }
        public var busy: Bool { alert?.busy ?? false }
        public var error: String? { alert?.error }
        public var focusCandidates: [String] { open ? (busy ? [id + ".panel"] : focusIDs) : [] }
        public var isAnimating: Bool {
            available && mounted && (entryAt != nil || exitAt != nil || alert?.isAnimating == true)
        }
        public var nextDeadline: Double? {
            ([
                entryAt.map { $0 + entryDuration }, exitAt.map { $0 + presenceExitDuration },
                available ? hoverIntent.deadline : nil, alert?.nextDeadline,
            ].compactMap { $0 }).filter { $0 > lastTime }.min()
        }
        public var opacity: Double { pose(at: lastTime).opacity }
        public var backdropOpacity: Double { pose(at: lastTime).scrim }
        public var presentedPanel: Rect {
            let c = content.composition
            let p = pose(at: lastTime)
            var destination = Rect(
                panel.x + (panel.width - panel.width * p.scale) / 2 + p.x + (alert?.shakeX ?? 0),
                panel.y + (panel.height - panel.height * p.scale) / 2 + p.y, panel.width * p.scale,
                panel.height * p.scale)
            if kind == .sheet, !reducedMotion {
                let edge = UISheetLayout(in: viewport, side: c.sheetSide, responsive: c.responsive).edge
                if edge == .bottom {
                    destination.y += panel.height * p.travel
                } else {
                    destination.x += panel.width * p.travel * (edge == .left ? -1 : 1)
                }
            }
            return destination
        }
        public func presentedRect(_ local: Rect) -> Rect {
            let p = presentedPanel
            let sx = panel.width > 0 ? p.width / panel.width : 1
            let sy = panel.height > 0 ? p.height / panel.height : 1
            return Rect(p.x + local.x * sx, p.y + (local.y - scrollOffset) * sy, local.width * sx, local.height * sy)
                .clipped(to: p).clipped(to: viewport)
        }
        public var panelAccessibility:
            (role: String, modal: Bool, label: String?, labelledBy: String?, describedBy: String?)
        {
            let c = content.composition
            return (
                kind == .alertDialog ? "alertdialog" : (kind == .tooltip || kind == .hoverCard ? "tooltip" : "dialog"),
                kind.modal, c.ariaLabel, c.ariaLabel == nil ? c.titleID : nil, c.descriptionID
            )
        }
        private func accepts(_ time: Double) -> Bool { alive && time.isFinite && time >= lastTime }
        public mutating func updateContent(_ update: (inout Panel) -> Void) { update(&content) }
        private mutating func focus(_ target: String, restore: Bool = false) {
            if !restore { _ = revealFocus(id: target) }
            serial &+= 1
            let r = FocusRequest(token: serial, id: target)
            pendingFocus = r
            effects.append(restore ? .restoreFocus(r) : .focus(r))
        }
        @discardableResult public mutating func acknowledgeFocus(_ request: FocusRequest, focused: String?) -> Bool {
            guard pendingFocus == request else { return false }
            pendingFocus = nil
            actualFocus = focused
            return focused == request.id
        }
        public mutating func observeFocus(_ id: String?) { actualFocus = id }
        private mutating func commit(_ value: Bool, at time: Double) {
            guard open != value else { return }
            let previous = pose(at: time)
            let wasMounted = mounted
            motionFrom = previous
            freshEntrance = value && !wasMounted
            open = value
            lockedSide = nil
            scrollOffset = 0
            pendingFocus = nil
            effects.removeAll {
                if case .focus = $0 { return true }
                if case .restoreFocus = $0 { return true }
                return false
            }
            if value {
                if !mounted { content.mount() }
                mounted = true
                exitAt = nil
                entryAt = available ? time : nil
                focusOnPrepare = kind.modal || kind == .popover
                if kind == .alertDialog { alert?.synchronizeOpen(true, at: time) }
            } else {
                entryAt = nil
                focusOnPrepare = false
                // Popovers restore only when focus was inside or nowhere.
                if kind.modal
                    || (kind == .popover
                        && (actualFocus == nil || focusIDs.contains(actualFocus!) || actualFocus == id + ".panel"))
                {
                    focus(trigger.id, restore: true)
                }
                alert?.synchronizeOpen(false, at: time)
                if available { exitAt = time } else { finishExit() }
            }
        }
        private mutating func finishExit() {
            guard mounted, !open else { return }
            mounted = false
            exitAt = nil
            content.unmount()
            drawing.commands = []
            drawing.hits = []
            effects.append(.exitComplete(owner: id))
        }
        private mutating func requestOpen(_ value: Bool, at time: Double) {
            guard value != open else { return }
            effects.append(.openChanged(owner: id, open: value))
            if !controlled { commit(value, at: time) }
        }
        public mutating func synchronizeOpen(_ value: Bool, at time: Double) {
            guard accepts(time) else { return }
            lastTime = time
            commit(value, at: time)
        }
        @discardableResult public mutating func activate(
            _ value: String, at time: Double, defaultPrevented: Bool = false,
            onClick: ((inout ClickEvent) -> Void)? = nil
        ) -> Bool {
            guard accepts(time), !defaultPrevented else { return false }
            var event = ClickEvent()
            onClick?(&event)
            guard !event.defaultPrevented else { return false }
            lastTime = time
            if value == trigger.id {
                guard !trigger.disabled else { return false }
                requestOpen(kind == .popover ? !open : true, at: time)
                return true
            }
            guard open, available else { return false }
            for part in content.composition.parts where part.id == value {
                switch part {
                case .close, .cancel:
                    guard !busy else { return false }
                    requestOpen(false, at: time)
                    return true
                case .action:
                    guard kind == .alertDialog else { return content.activate(value, at: time) }
                    let result = alert?.activate(.confirm, at: time) ?? false
                    drainAlert(at: time)
                    return result
                default: break
                }
            }
            return content.activate(value, at: time)
        }
        @discardableResult public mutating func outside(at time: Double, defaultPrevented: Bool = false) -> Bool {
            guard accepts(time), open, !defaultPrevented else { return false }
            lastTime = time
            if kind == .alertDialog { _ = alert?.activate(.outside, at: time) } else { requestOpen(false, at: time) }
            return true
        }
        @discardableResult public mutating func resolve(
            _ request: UIAsyncAlertDialog.Request, outcome: UIAsyncAlertDialog.Outcome, at time: Double
        ) -> Bool {
            guard accepts(time) else { return false }
            lastTime = time
            let result = alert?.resolve(request, outcome: outcome, at: time) ?? false
            drainAlert(at: time)
            return result
        }
        private mutating func drainAlert(at time: Double) {
            guard var model = alert else { return }
            let pending = model.takeEffects()
            alert = model
            for effect in pending {
                switch effect {
                case .requestConfirm(let request): effects.append(.requestConfirm(owner: id, request: request))
                case .openChanged(let value): requestOpen(value, at: time)
                case .announce(let text): effects.append(.announce(text))
                case .focus(.panel): focus(id + ".panel")
                default: break
                }
            }
        }
        @discardableResult public mutating func key(
            _ key: String, focused: String? = nil, shift: Bool = false, defaultPrevented: Bool = false, at time: Double,
            topmost: Bool = true
        ) -> Bool {
            guard accepts(time), open, topmost, !defaultPrevented else { return false }
            lastTime = time
            if key == .escape {
                hoverIntent.dismiss(at: time)
                if !busy { requestOpen(false, at: time) }
                return true
            }
            if key == .tab, kind.modal {
                let candidates = focusCandidates.isEmpty ? [id + ".panel"] : focusCandidates
                let index = focused.flatMap { candidates.firstIndex(of: $0) }
                let next =
                    index.map { ($0 + (shift ? candidates.count - 1 : 1)) % candidates.count }
                    ?? (shift ? candidates.count - 1 : 0)
                focus(candidates[next])
                return true
            }
            if key == .enter || key == .space { return focused.map { activate($0, at: time) } ?? false }
            return false
        }
        public mutating func hover(inside: Bool, at time: Double, touch: Bool = false) {
            guard accepts(time), kind == .tooltip || kind == .hoverCard, !touch else { return }
            lastTime = time
            let wasOpen = hoverIntent.isOpen
            _ = hoverIntent.update(active: inside, at: time)
            if wasOpen != hoverIntent.isOpen, hoverIntent.isOpen != open { requestOpen(hoverIntent.isOpen, at: time) }
        }
        public mutating func tap(at time: Double) {
            guard accepts(time), kind == .tooltip || kind == .hoverCard else { return }
            lastTime = time
            hoverIntent.tap(at: time, autoHide: kind == .tooltip ? 2.5 : 0)
            requestOpen(hoverIntent.isOpen, at: time)
        }
        public mutating func prepare(
            anchor: Rect, viewport: Rect, at time: Double, available: Bool, reducedMotion: Bool, coarse: Bool = false,
            ancestorsVisible: Bool = true
        ) {
            guard accepts(time) else { return }
            lastTime = time
            self.viewport = viewport
            self.anchor = anchor
            self.reducedMotion = reducedMotion
            self.available =
                available && viewport.width > 0 && viewport.height > 0
                && (kind.modal
                    || (ancestorsVisible && anchor.clipped(to: viewport).width > 0
                        && anchor.clipped(to: viewport).height > 0))
            if self.available {
                let changed = hoverIntent.advance(at: time)
                if changed, kind == .tooltip || kind == .hoverCard, hoverIntent.isOpen != open {
                    requestOpen(hoverIntent.isOpen, at: time)
                }
            } else if !kind.modal {
                hoverIntent.dismiss(at: time)
                if open { requestOpen(false, at: time) }
            }
            if initialOpen {
                initialOpen = false
                if open, self.available {
                    freshEntrance = true
                    entryAt = time
                }
            }
            if !self.available {
                entryAt = nil
                if !open { finishExit() }
            }
            if let entryAt, time >= entryAt + entryDuration { self.entryAt = nil }
            if let exitAt, time >= exitAt + presenceExitDuration { finishExit() }
            alert?.advance(at: time, visible: self.available, reducedMotion: reducedMotion)
            drainAlert(at: time)
            guard mounted else { return }
            content.alertState(pending: busy, error: alert?.error)
            let c = content.composition
            let width =
                kind == .sheet
                ? UISheetLayout(in: viewport, side: c.sheetSide, responsive: c.responsive).panel.width
                : min(max(0, c.width), max(0, viewport.width - (kind.modal ? 32 : 16)))
            let height = max(0, content.measure(width: width, coarse: coarse))
            if kind == .sheet {
                panel =
                    UISheetLayout(in: viewport, side: c.sheetSide, responsive: c.responsive, contentHeight: height)
                    .panel
            } else if kind.modal {
                let h = min(height, max(0, viewport.height - 32))
                panel = Rect(
                    viewport.x + (viewport.width - width) / 2, viewport.y + (viewport.height - h) / 2, width, h)
            } else {
                // TooltipContent remeasures fitPanel on scroll/resize. The other
                // floating parts retain FloatingPanel's side for this opening.
                let lock = kind != .tooltip && lockedSide != nil
                let layout = Placement(
                    anchor: anchor, width: width, height: height, viewport: viewport,
                    side: kind == .tooltip ? c.side : (lockedSide ?? c.side), align: c.align, gap: c.sideOffset,
                    lock: lock)
                panel = layout.rect
                resolvedSide = layout.side
                lockedSide = kind == .tooltip ? nil : layout.side
            }
            maximumScroll = max(0, height - panel.height)
            scrollOffset = min(maximumScroll, max(0, scrollOffset))
            drawing = content.prepare(
                Context(
                    id: id, bounds: Rect(0, 0, panel.width, max(height, panel.height)), coarse: coarse,
                    interactive: open && !busy, time: time, reducedMotion: reducedMotion))
            focusIDs =
                content.nativeFocusIDs
                + drawing.hits.filter {
                    $0.accessibility.hidden != true && $0.accessibility.only != true && $0.acceptsInput
                }.map { $0.keyboardID ?? $0.value }.filter { !content.nativeFocusIDs.contains($0) }
            if focusOnPrepare, self.available {
                focusOnPrepare = false
                let cancel = c.parts.first {
                    if case .cancel = $0 { return true }
                    return false
                }?.id
                focus(
                    kind == .alertDialog
                        ? (cancel ?? focusIDs.first ?? id + ".panel") : (focusIDs.first ?? id + ".panel"))
            }
        }
        /// Rectangles use the caller's natural content coordinates.
        @discardableResult public mutating func reveal(rect: Rect) -> Bool {
            guard open, available, rect.isFinite else {
                return false
            }
            let target =
                rect.y < scrollOffset
                ? rect.y
                : (rect.y + rect.height > scrollOffset + panel.height
                    ? rect.y + rect.height - panel.height : scrollOffset)
            return scroll(by: target - scrollOffset)
        }
        @discardableResult public mutating func revealFocus(id: String) -> Bool {
            guard
                let rect = content.nativeFocusRegions[id]
                    ?? drawing.hits.first(where: { ($0.keyboardID ?? $0.value) == id })?.rect
            else { return false }
            return reveal(rect: rect)
        }
        @discardableResult public mutating func scroll(by delta: Double) -> Bool {
            guard open, available, delta.isFinite else { return false }
            let next = min(maximumScroll, max(0, scrollOffset + delta))
            guard next != scrollOffset else { return false }
            scrollOffset = next
            return true
        }
        public mutating func unmount(at time: Double) {
            guard accepts(time) else { return }
            lastTime = time
            open = false
            available = false
            entryAt = nil
            exitAt = nil
            hoverIntent.dismiss(at: time)
            pendingFocus = nil
            alive = false
            if mounted { content.unmount() }
            mounted = false
            drawing.commands = []
            drawing.hits = []
            alert?.unmount(at: time)
            effects = []
        }
        public mutating func takeEffects() -> [Effect] {
            return effects.drain(keepingCapacity: false)
        }
        public func draw<L: ControlDrawing>(nativeTextRects: [Rect] = [], into list: inout L) {
            guard available, mounted, panel.width > 0, panel.height > 0 else { return }
            if kind.modal {
                list.commands.append(.fill(viewport, Ink(0, 0, 0, 0.4 * backdropOpacity)))
                if open {
                    list.hits.append(
                        ControlRegion(viewport, .choose, id + ".outside", accessibility: .init(hidden: true)))
                }
            }
            var commands: [DrawCommand] = []
            let local = Rect(0, 0, panel.width, panel.height)
            let tip = kind == .tooltip
            // A backdrop samples the already-composed parent scene. Keeping it
            // inside the cached panel would sample that transparent texture.
            let destination = presentedPanel
            let materialRadius =
                kind == .sheet ? 0 : 12 * min(destination.width / panel.width, destination.height / panel.height)
            list.commands.append(.backdrop(destination, materialRadius, opacity))
            commands.append(.rounded(local, kind == .sheet ? 0 : 12, tip ? .text : .panel))
            if !tip { commands.append(.roundedStroke(local.inset(0.5), 12, 1, .line)) }
            let contentCommands = drawing.commands.filter { command in
                if case .text(let rect, _, _, _, _) = command {
                    return !nativeTextRects.contains(where: { $0.contains(rect) })
                }
                return true
            }
            commands.append(.clip(local))
            commands.append(
                .layer(
                    UIDrawingLayer(
                        id: id + ".content", revision: UInt64(lastTime.bitPattern), width: max(1, drawing.width),
                        height: max(1, drawing.height), in: Rect(0, -scrollOffset, drawing.width, drawing.height),
                        commands: contentCommands)))
            commands.append(.unclip)
            let c = content.composition
            if c.arrow, !kind.modal {
                commands += Self.arrowCommands(in: local, side: resolvedSide, align: c.align, tip: tip)
            }
            list.commands.append(
                .layer(
                    UIDrawingLayer(
                        id: id, revision: UInt64(lastTime.bitPattern), width: panel.width, height: panel.height,
                        in: destination, opacity: opacity, commands: commands)))
            guard open else { return }
            let shield = ControlRegion<L.Action>(
                presentedPanel, .choose, id + ".panel",
                accessibility: .init(
                    label: c.ariaLabel ?? c.title, help: c.description,
                    role: kind == .tooltip || kind == .hoverCard
                        ? .staticText : (kind == .alertDialog ? .alertDialog : .dialog), busy: busy, modal: kind.modal),
                keyboardID: nil)
            list.hits.append(shield)
            for part in c.parts {
                let text: String
                switch part {
                case .title(_, let value), .description(_, let value): text = value
                default: continue
                }
                let semantic = ControlRegion<L.Action>(
                    presentedPanel, .choose, part.id,
                    accessibility: .init(label: text, parentID: id + ".panel", role: .staticText, only: true))
                list.hits.append(semantic)
            }
            if !busy {
                for source in drawing.hits {
                    var hit = source.replacingAction(source.action.translated(to: L.Action.self))
                    hit.rect = presentedRect(source.rect)
                    if hit.rect.width > 0 && hit.rect.height > 0 { list.hits.append(hit) }
                }
            }
        }
        private static func arrowCommands(in r: Rect, side: UIFloatingSide, align: Align, tip: Bool) -> [DrawCommand] {
            let size = tip ? 8.0 : 10.0
            let horizontal = side == .top || side == .bottom
            let length = horizontal ? r.width : r.height
            let along = align == .start ? 16 : (align == .end ? length - 16 - size : (length - size) / 2)
            let rect =
                horizontal
                ? Rect(along, side == .bottom ? -size / 2 : r.height - size / 2, size, size)
                : Rect(side == .right ? -size / 2 : r.width - size / 2, along, size, size)
            return [
                .layer(
                    UIDrawingLayer(
                        id: "arrow", revision: 0, width: size, height: size, in: rect, rotation: Double.pi / 4,
                        commands: [.rounded(Rect(0, 0, size, size), 0, tip ? .text : .panel)]))
            ]
        }
    }
}
