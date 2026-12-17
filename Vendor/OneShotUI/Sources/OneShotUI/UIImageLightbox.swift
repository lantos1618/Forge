import CoreText
import Foundation

/// Source media.tsx Lightbox at83a885a. The host owns pixels, modal input,
/// pointer capture, focus and scroll locking; this value performs no I/O.
public struct UIImageLightbox: Sendable {
    public enum ID: Sendable, Hashable, Codable {
        case string(String)
        case number(Double)
        public var isValid: Bool {
            switch self {
            case .string(let s): return s.utf8.count <= 4096
            case .number(let n): return n.isFinite
            }
        }
        public var token: String {
            switch self {
            case .string(let s): return "s." + Data(s.utf8).base64EncodedString()
            case .number(let n): return "n." + String(n == 0 ? 0 : n.bitPattern, radix: 16)
            }
        }
    }
    public struct Item: Sendable, Equatable {
        public let id: ID, thumbnailKey: String, fullKey: String?, title: String, meta: String?, ratio: Double
        public init(
            id: ID, thumbnailKey: String, fullKey: String? = nil, title: String, meta: String? = nil, ratio: Double
        ) {
            self.id = id
            self.thumbnailKey = thumbnailKey
            self.fullKey = fullKey
            self.title = title
            self.meta = meta
            self.ratio = ratio
        }
    }
    public enum Control: Sendable, Hashable {
        case backdrop, stage, zoom, close, previous, next
        case thumbnail(ID)
    }
    public enum Key: Sendable { case escape, left, right, plus, minus }
    public enum PointerKind: Sendable { case mouse, touch, pen }
    public enum PointerTarget: Sendable { case image, stageBackground }
    public enum Phase: String, Sendable { case closed, open, closing }
    public struct ImageRequest: Sendable, Equatable { public let generation: UInt64, itemID: ID, key: String }
    public enum Effect: Sendable, Equatable {
        case indexChanged(Int)
        case closeRequested
        case focus(Control)
        case focusTrap(Bool)
        case scrollLock(Bool)
        case restoreFocus(String?)
        case capturePointer(id: Int, captured: Bool)
        case requestImage(ImageRequest)
        case cancelImage(UInt64)
    }
    public struct Insets: Sendable, Equatable {
        public var top, bottom: Double
        public init(top: Double = 0, bottom: Double = 0) {
            self.top = top
            self.bottom = bottom
        }
    }
    public struct Layout: Sendable {
        public let viewport, stage, frame, displayedFrame, displayedImage, caption, thumbnails: Rect
        public let controls: [Control: Rect], thumbnailMaximum: Double
    }
    public internal(set) var items: [Item] = [], index = 0, phase = Phase.closed
    var lastTime = 0.0, available = false, reducedMotion = false, zoom = 1.0, panX = 0.0, panY = 0.0,
        thumbnailScroll = 0.0, revision: UInt64 = 0, imageGeneration: UInt64 = 0
    public internal(set) var fullReady = false
    var layout: Layout?
    public internal(set) var imageRequest: ImageRequest?
    var fx = UIMediaScalar(0), fy = UIMediaScalar(0), fs = UIMediaScalar(1), fo = UIMediaScalar(1),
        zs = UIMediaScalar(1), zx = UIMediaScalar(0), zy = UIMediaScalar(0), backdrop = UIMediaScalar(0),
        chrome = UIMediaScalar(0)
    var origins: [ID: Rect] = [:], restoreID: String?, imageAt: Double?, closeAt: Double?, clearMovedAt: Double?,
        effects: [Effect] = [], viewport = Rect(0, 0, 0, 0), insets = Insets(), prefix = "lightbox", countText = "",
        captionTitle = "", captionMeta = "", captionWidth = -1.0, captionLines: [(String, Double)] = []
    struct ImageContentSignature: Sendable, Equatable {
        let width, height: Double, thumbnailKey: String, fullKey: String?
        let fullReady: Bool
    }
    var imageContentSignature: ImageContentSignature?, imageCommands: [DrawCommand] = [],
        imageContentRevision: UInt64 = 0
    struct Point: Sendable {
        var x, y: Double
        let kind: PointerKind, target: PointerTarget
    }
    struct Pan: Sendable {
        let id: Int, x, y, fromX, fromY: Double, kind: PointerKind
        var moved = false
    }
    struct Pinch: Sendable { let distance, zoom: Double }
    var points: [Int: Point] = [:], order: [Int] = [], pan: Pan?, pinch: Pinch?, moved = false, lastTap: Double?
    public init() {}
    public var isPresented: Bool { phase != .closed }
    public var isPinching: Bool { pinch != nil }
    public var isDragging: Bool { pan != nil }
    public var currentItem: Item? { items.indices.contains(index) ? items[index] : nil }
    public var isAnimating: Bool {
        available && isPresented && [fx, fy, fs, fo, zs, zx, zy, backdrop, chrome].contains(where: \.isAnimating)
    }
    public var nextDeadline: Double? {
        guard isPresented else { return nil }
        return [imageAt, closeAt, clearMovedAt].compactMap { $0 }.min()
    }
    public var presentationOffset: UIChartVertex { .init(fx.value, fy.value) }
    public var presentationScale: Double { fs.value }
    public var presentationOpacity: Double { fo.value }
    public static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy(\.isFinite) && r.width >= 0
            && r.height >= 0
    }
    static func cleaned(_ input: [Item]) -> [Item] {
        var ids = Set<ID>()
        return input.prefix(5000).filter {
            $0.id.isValid && $0.ratio.isFinite && $0.ratio > 0 && $0.ratio <= 1000 && $0.title.utf8.count <= 16_384
                && $0.thumbnailKey.utf8.count <= 4096 && ids.insert($0.id).inserted
        }
    }
    func accepts(_ time: Double) -> Bool { time.isFinite && time >= lastTime }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    public func id(for control: Control, id: String = "lightbox") -> String {
        switch control {
        case .backdrop: return id + ".backdrop"
        case .stage: return id + ".stage"
        case .zoom: return id + ".zoom"
        case .close: return id + ".close"
        case .previous: return id + ".previous"
        case .next: return id + ".next"
        case .thumbnail(let n): return id + ".thumb." + n.token
        }
    }
    public func control(for value: String, id: String = "lightbox") -> Control? {
        for control in [Control.backdrop, .stage, .zoom, .close, .previous, .next]
        where self.id(for: control, id: id) == value { return control }
        return items.first { self.id(for: .thumbnail($0.id), id: id) == value }.map { .thumbnail($0.id) }
    }
    @discardableResult public mutating func present(
        items: [Item], index: Int, origins: [ID: Rect] = [:], restoreFocus: String? = nil, at time: Double
    ) -> Bool {
        guard accepts(time), phase == .closed else { return false }
        let next = Self.cleaned(items)
        guard next.indices.contains(index), origins.values.allSatisfy(Self.valid) else { return false }
        self.items = next
        self.index = index
        self.origins = origins
        restoreID = restoreFocus
        lastTime = time
        phase = .open
        revision &+= 1
        resetZoom()
        fx.reset(0)
        fy.reset(0)
        fs.reset(1)
        fo.reset(1)
        backdrop.reset(0)
        chrome.reset(0)
        backdrop.set(1, at: time, duration: 0.25, curve: .easeOut, snap: reducedMotion)
        chrome.set(1, at: time + 0.1, duration: 0.3, curve: .easeOut, snap: reducedMotion)
        effects += [.scrollLock(true), .focusTrap(true), .focus(.close)]
        requestCurrentImage(at: time)
        return true
    }
    public mutating func synchronize(items: [Item], index: Int, origins: [ID: Rect]? = nil, at time: Double) {
        guard accepts(time), isPresented, origins?.values.allSatisfy(Self.valid) ?? true else { return }
        let next = Self.cleaned(items)
        guard next.indices.contains(index) else {
            finishClose(at: time)
            return
        }
        let old = currentItem
        self.items = next
        self.index = index
        if let origins { self.origins = origins }
        lastTime = time
        if old != currentItem {
            requestCurrentImage(at: time)
            revision &+= 1
        }
        updateText()
        centerThumbnail()
        rebuildLayout()
    }
    mutating func requestCurrentImage(at time: Double) {
        if let imageRequest { effects.append(.cancelImage(imageRequest.generation)) }
        imageGeneration &+= 1
        imageRequest = nil
        fullReady = false
        imageAt = time + 1.0 / 60
        updateText()
    }
    @discardableResult public mutating func completeImage(generation: UInt64, ready: Bool, at time: Double) -> Bool {
        guard accepts(time), isPresented, let request = imageRequest, request.generation == generation,
            request.itemID == currentItem?.id
        else { return false }
        lastTime = time
        fullReady = ready
        revision &+= 1
        rebuildLayout()
        return true
    }
    public mutating func prepare(
        id: String = "lightbox", viewport: Rect, insets: Insets = Insets(), at time: Double, available: Bool = true,
        reducedMotion: Bool = false
    ) {
        guard accepts(time), Self.valid(viewport), [insets.top, insets.bottom].allSatisfy({ $0.isFinite && $0 >= 0 })
        else { return }
        let first = layout == nil
        self.prefix = id
        self.viewport = viewport
        self.insets = insets
        self.reducedMotion = reducedMotion
        advance(at: time, available: available, reducedMotion: reducedMotion)
        rebuildLayout()
        if first, isPresented, let origin = currentItem.flatMap({ origins[$0.id] }), let frame = layout?.frame,
            !reducedMotion
        {
            fx.reset(origin.x + origin.width / 2 - frame.x - frame.width / 2)
            fy.reset(origin.y + origin.height / 2 - frame.y - frame.height / 2)
            fs.reset(origin.width / max(1, frame.width))
            fx.set(0, at: time, duration: 0.5, curve: .spring(0.18))
            fy.set(0, at: time, duration: 0.5, curve: .spring(0.18))
            fs.set(1, at: time, duration: 0.5, curve: .spring(0.18))
            rebuildLayout()
        }
        if first {
            centerThumbnail()
            rebuildLayout()
        }
    }
    public mutating func advance(at time: Double, available: Bool = true, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        lastTime = time
        self.available = available
        self.reducedMotion = reducedMotion
        if !available {
            cancelPointers(at: time)
            clearMovedAt = nil
            moved = false
        }
        let snap = !available || reducedMotion
        fx.sample(time, snap: snap)
        fy.sample(time, snap: snap)
        fs.sample(time, snap: snap)
        fo.sample(time, snap: snap)
        zs.sample(time, snap: snap)
        zx.sample(time, snap: snap)
        zy.sample(time, snap: snap)
        backdrop.sample(time, snap: snap)
        chrome.sample(time, snap: snap)
        if let deadline = clearMovedAt, time >= deadline {
            moved = false
            clearMovedAt = nil
        }
        if let deadline = imageAt, time >= deadline, isPresented, let item = currentItem {
            imageAt = nil
            if let key = item.fullKey, !key.isEmpty {
                let request = ImageRequest(generation: imageGeneration, itemID: item.id, key: key)
                imageRequest = request
                effects.append(.requestImage(request))
            }
        }
        if let deadline = closeAt, time >= deadline { finishClose(at: time) }
        rebuildLayout()
    }
    @discardableResult public mutating func activate(_ control: Control, at time: Double) -> Bool {
        guard accepts(time), available, phase == .open else { return false }
        lastTime = time
        switch control {
        case .close, .backdrop: close(at: time)
        case .zoom: setZoom(zoom > 1 ? 1 : 2.2, at: time)
        case .previous: navigate(to: index - 1, at: time)
        case .next: navigate(to: index + 1, at: time)
        case .thumbnail(let id):
            guard let i = items.firstIndex(where: { $0.id == id }) else { return false }
            navigate(to: i, at: time)
        case .stage: return false
        }
        return true
    }
    @discardableResult public mutating func key(
        _ key: Key, at time: Double, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), available, phase == .open, !isComposing, !isEditing, !modifiers.reservesNavigation else {
            return false
        }
        switch key {
        case .escape: close(at: time)
        case .left: navigate(to: index - 1, at: time)
        case .right: navigate(to: index + 1, at: time)
        case .plus: setZoom(min(4, zoom + 0.6), at: time)
        case .minus: setZoom(max(1, zoom - 0.6), at: time)
        }
        return true
    }
    public mutating func navigate(to requested: Int, at time: Double) {
        guard accepts(time), available, phase == .open, !items.isEmpty else { return }
        lastTime = time
        let next = ((requested % items.count) + items.count) % items.count
        let direction = requested > index ? 1.0 : -1.0
        resetZoom()
        effects.append(.indexChanged(next))
        fx.reset(reducedMotion ? 0 : direction * 40)
        fy.reset(0)
        fo.reset(reducedMotion ? 1 : 0)
        fx.set(0, at: time, duration: 0.4, curve: .spring(0.2), snap: reducedMotion)
        fo.set(1, at: time, duration: 0.25, curve: .easeOut, snap: reducedMotion)
        rebuildLayout()
    }
    public mutating func setZoom(_ value: Double, at time: Double, immediate: Bool = false) {
        guard accepts(time), available, phase == .open, value.isFinite else { return }
        lastTime = time
        zoom = min(4, max(1, value))
        if immediate {
            zs.reset(zoom)
        } else {
            zs.set(zoom, at: time, duration: 0.4, curve: .spring(0.15), snap: reducedMotion)
        }
        if zoom == 1 {
            panX = 0
            panY = 0
            if immediate {
                zx.reset(0)
                zy.reset(0)
            } else {
                zx.set(0, at: time, duration: 0.4, curve: .spring(0.15), snap: reducedMotion)
                zy.set(0, at: time, duration: 0.4, curve: .spring(0.15), snap: reducedMotion)
            }
        }
        rebuildLayout()
    }
    mutating func resetZoom() {
        zoom = 1
        panX = 0
        panY = 0
        zs.reset(1)
        zx.reset(0)
        zy.reset(0)
    }
    @discardableResult public mutating func wheel(delta: Double, x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), delta.isFinite, x.isFinite, y.isFinite, available, phase == .open,
            layout?.stage.contains(x, y) == true
        else { return false }
        if delta != 0 { setZoom(zoom * (delta < 0 ? 1.15 : 1 / 1.15), at: time, immediate: true) }
        return true
    }
    @discardableResult public mutating func scrollThumbnails(by delta: Double, at time: Double) -> Double {
        guard accepts(time), delta.isFinite, available, phase == .open, let layout else { return 0 }
        lastTime = time
        let old = thumbnailScroll
        thumbnailScroll = min(layout.thumbnailMaximum, max(0, old + delta))
        rebuildLayout()
        return thumbnailScroll - old
    }
    public mutating func close(at time: Double) {
        guard accepts(time), phase == .open else { return }
        lastTime = time
        cancelPointers(at: time)
        phase = .closing
        let origin = currentItem.flatMap { origins[$0.id] }
        let duration = origin != nil && !reducedMotion ? 0.3 : 0.15
        if let origin, let frame = layout?.frame, !reducedMotion {
            resetZoom()
            fx.set(origin.x + origin.width / 2 - frame.x - frame.width / 2, at: time, duration: 0.3, curve: .standard)
            fy.set(origin.y + origin.height / 2 - frame.y - frame.height / 2, at: time, duration: 0.3, curve: .standard)
            fs.set(origin.width / max(1, frame.width), at: time, duration: 0.3, curve: .standard)
        } else {
            fo.set(0, at: time, duration: duration, curve: .easeOut, snap: !available || reducedMotion)
        }
        chrome.set(0, at: time, duration: 0.15, curve: .easeOut, snap: !available || reducedMotion)
        backdrop.set(0, at: time, duration: 0.25, curve: .easeOut, snap: !available || reducedMotion)
        closeAt = time + duration
        rebuildLayout()
    }
    public mutating func dismissImmediately(at time: Double) {
        guard accepts(time), isPresented else { return }
        finishClose(at: time)
    }
    mutating func finishClose(at time: Double) {
        guard isPresented else { return }
        lastTime = time
        cancelPointers(at: time)
        phase = .closed
        closeAt = nil
        imageAt = nil
        clearMovedAt = nil
        if let imageRequest { effects.append(.cancelImage(imageRequest.generation)) }
        imageRequest = nil
        imageGeneration &+= 1
        layout = nil
        effects += [.closeRequested, .focusTrap(false), .scrollLock(false), .restoreFocus(restoreID)]
    }
    public mutating func updateOrigins(_ origins: [ID: Rect], at time: Double) {
        guard accepts(time), origins.values.allSatisfy(Self.valid) else { return }
        self.origins = origins
        lastTime = time
    }
    mutating func settle(at time: Double) {
        fx.set(0, at: time, duration: 0.35, curve: .spring(0.3), snap: reducedMotion || !available)
        fy.set(0, at: time, duration: 0.35, curve: .spring(0.3), snap: reducedMotion || !available)
        fo.set(1, at: time, duration: 0.15, curve: .easeOut, snap: reducedMotion || !available)
    }
    mutating func updateText() {
        countText = UIMasonryGallery.number(index + 1) + " / " + UIMasonryGallery.number(items.count)
        captionTitle = currentItem?.title ?? ""
        captionMeta = currentItem?.meta ?? ""
        captionWidth = -1
    }
    mutating func centerThumbnail() {
        guard let layout else { return }
        let total = Double(items.count) * 58 - 6
        thumbnailScroll = min(
            layout.thumbnailMaximum, max(0, Double(index) * 58 + 26 - (layout.thumbnails.width - 24) / 2))
        if total <= layout.thumbnails.width - 24 { thumbnailScroll = 0 }
    }
}

/// Exact source spring sampling, evaluated during preparation, never drawing.
struct UIMediaScalar: Sendable {
    enum Curve: Sendable {
        case easeOut, standard
        case spring(Double)
    }
    var value, target, from: Double, start: Double?, duration = 0.0, curve = Curve.easeOut
    init(_ value: Double) {
        self.value = value
        target = value
        from = value
    }
    var isAnimating: Bool { start != nil }
    mutating func reset(_ value: Double) { self = Self(value) }
    mutating func set(_ value: Double, at time: Double, duration: Double, curve: Curve, snap: Bool = false) {
        sample(time)
        guard target != value else {
            if snap { reset(value) }
            return
        }
        from = self.value
        target = value
        self.duration = duration
        self.curve = curve
        start = time
        if snap || duration <= 0 { reset(value) }
    }
    mutating func sample(_ time: Double, snap: Bool = false) {
        guard let start else { return }
        if snap || time >= start + duration {
            reset(target)
            return
        }
        guard time >= start else { return }
        let x = max(0, min(1, (time - start) / duration))
        let progress: Double
        switch curve {
        case .easeOut: progress = UIFeedbackCurve.easeOut.value(x)
        case .standard: progress = UIFeedbackCurve.standard.value(x)
        case .spring(let bounce): progress = UISpringCurve(bounce).value(x)
        }
        value = from + (target - from) * progress
    }
}
