import Foundation

/// AvatarCropper, media.tsx831–922 / motion.tsx usePinchPan, OneShot UI0.13
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. Prepared pixels, chooser, clock,
/// decoding, actual capture/focus and PNG export belong to the host.
public struct UIAvatarCropper: Sendable {
    public struct Limits: Sendable, Equatable {
        public let maxBytes: Int, maxPixels: Double, maxAxis: Int
        public init(maxBytes: Int = 15 * 1024 * 1024, maxPixels: Double = 40_000_000, maxAxis: Int = 16_384) {
            self.maxBytes = maxBytes >= 0 ? maxBytes : 15 * 1024 * 1024
            self.maxPixels = maxPixels.isFinite && maxPixels >= 0 ? maxPixels : 40_000_000
            self.maxAxis = maxAxis > 0 ? min(16_384, maxAxis) : 16_384
        }
    }
    public enum Failure: Sendable, Equatable {
        case notImage
        case tooLarge(bytes: Int, limit: Int)
        case dimensions(width: Int, height: Int, maxPixels: Double)
        case unreadable
        public var message: String {
            switch self {
            case .notImage: return "Choose an image file (JPEG, PNG, WebP…)."
            case .tooLarge(let bytes, let limit):
                return "That photo is \(UIAvatarCropper.bytes(bytes)); the limit is \(UIAvatarCropper.bytes(limit))."
            case .dimensions(let width, let height, let maxPixels):
                let value = maxPixels.isFinite ? max(0, maxPixels / 1_000_000) : 40
                let megapixels = value < Double(Int.max) ? String(Int(value.rounded())) : "\(value.rounded())"
                return "That photo is \(width) × \(height) px; the limit is \(megapixels) megapixels."
            case .unreadable: return "That file couldn’t be read as an image."
            }
        }
    }
    public struct ChooseRequest: Sendable, Equatable {
        public let generation: UInt64, requestedAt: Double, limits: Limits
    }
    public struct CropDescriptor: Sendable, Equatable {
        public let imageKey: String, naturalWidth, naturalHeight: Int, sourceRect: Rect, outputPixels: Int,
            circularMask: Bool
        /// Coordinates are ORIGINAL oriented natural pixels. A downsampling host
        /// scales sourceRect by decodedWidth/naturalWidth (and the matching y).
        public func imageRect(in output: Rect) -> Rect? {
            guard UIAvatarCropper.valid(output), output.width > 0, output.height > 0, sourceRect.width > 0,
                sourceRect.height > 0
            else { return nil }
            let sx = output.width / sourceRect.width
            let sy = output.height / sourceRect.height
            let rect = Rect(
                output.x - sourceRect.x * sx, output.y - sourceRect.y * sy, Double(naturalWidth) * sx,
                Double(naturalHeight) * sy)
            return UIAvatarCropper.valid(rect) ? rect : nil
        }
    }
    public struct ExportRequest: Sendable, Equatable {
        public let generation, imageGeneration, cropGeneration: UInt64, descriptor: CropDescriptor
    }
    public enum Control: String, Sendable, CaseIterable { case crop, zoom, choose }
    public enum Key: Sendable { case left, right, up, down, home, end, zoomIn, zoomOut, enter, space }
    public enum Effect: Sendable, Equatable {
        case choose(ChooseRequest)
        case cancelChoose(ChooseRequest)
        case export(ExportRequest)
        case cancelExport(ExportRequest)
        case error(String)
        case capturePointer(id: Int, captured: Bool)
        case focus(Control)
    }
    public static let cropBoxSize = 160.0, circleDiameter = 140.0, previewRasterPixels = 96, exportPixels = 256,
        exportDebounce = 0.25
    public let limits: Limits, defaultZoom: Double
    public internal(set) var imageKey: String?, naturalWidth = 0, naturalHeight = 0, zoom: Double
    /// Source keeps the previous physical offset when zoom shrinks. Rendering
    /// clamps it without destroying it, so zooming back can reveal that offset.
    public internal(set) var offset = UIChartVertex(0, 0), errorMessage: String?
    var lastTime = 0.0, visible = false, reducedMotion = false, coarse = false, disposed = false
    var imageGeneration: UInt64 = 0, cropGeneration: UInt64 = 0, contentRevision: UInt64 = 0
    public internal(set) var pendingChoice: ChooseRequest?, pendingExport: ExportRequest?
    var exportDeadline: Double?
    public internal(set) var exportEnabled: Bool
    var layout: Layout?, height = 0.0, geometryRevision = 0
    var effects: [Effect] = [], choiceSequence: UInt64 = 0, exportSequence: UInt64 = 0, needsInitialExport = false
    var points: [Int: UIChartVertex] = [:], pointOrder: [Int] = [], pan: Pan?, pinch: Pinch?, sliderPointer: Int?,
        sliderDrag = UISliderDrag()
    struct Pan: Sendable { let start, offset: UIChartVertex }
    struct Pinch: Sendable { let distance, zoom: Double }
    var entranceAt: Double?, previewCommands: [DrawCommand] = []
    var preparedBounds = Rect(0, 0, 0, 0), viewport = Rect(0, 0, 0, 0), layoutWidth = -1.0, layoutCoarse = false,
        layoutError: String?
    public init(
        imageKey: String? = nil, naturalWidth: Int = 0, naturalHeight: Int = 0, defaultZoom: Double = 1.2,
        exportEnabled: Bool = false, limits: Limits = .init()
    ) {
        self.limits = limits
        self.defaultZoom = defaultZoom.isFinite ? min(3, max(1, defaultZoom)) : 1.2
        zoom = self.defaultZoom
        self.exportEnabled = exportEnabled
        if let imageKey, !imageKey.isEmpty, Self.validDimensions(naturalWidth, naturalHeight) {
            self.imageKey = imageKey
            self.naturalWidth = naturalWidth
            self.naturalHeight = naturalHeight
            imageGeneration = 1
            cropGeneration = 1
            needsInitialExport = exportEnabled
            rebuildPreview()
        }
    }
    static func validDimensions(_ width: Int, _ height: Int) -> Bool {
        width > 0 && height > 0 && width <= 16_384 && height <= 16_384
    }
    static func valid(_ rect: Rect) -> Bool {
        [rect.x, rect.y, rect.width, rect.height, rect.x + rect.width, rect.y + rect.height].allSatisfy(\.isFinite)
            && rect.width >= 0 && rect.height >= 0
    }
    func accepts(_ time: Double) -> Bool { !disposed && time.isFinite && time >= lastTime }
    public static func validateSelection(
        isImage: Bool, byteCount: Int, pixelWidth: Int, pixelHeight: Int, limits: Limits = .init()
    ) -> Failure? {
        guard byteCount >= 0, pixelWidth >= 0, pixelHeight >= 0 else { return .unreadable }
        if !isImage { return .notImage }
        if byteCount > limits.maxBytes { return .tooLarge(bytes: byteCount, limit: limits.maxBytes) }
        if pixelWidth == 0 || pixelHeight == 0 || pixelWidth > limits.maxAxis || pixelHeight > limits.maxAxis
            || Double(pixelWidth) * Double(pixelHeight) > limits.maxPixels
        {
            return .dimensions(width: pixelWidth, height: pixelHeight, maxPixels: limits.maxPixels)
        }
        return nil
    }
    static func bytes(_ count: Int) -> String {
        let n = max(0, count)
        if n < 1000 { return "\(n) B" }
        if n < 1_000_000 { return "\(Int((Double(n)/1000).rounded())) KB" }
        let unit = n < 1_000_000_000 ? 1_000_000.0 : 1_000_000_000.0
        let value = Int((Double(n) / unit * 10).rounded())
        return "\(value/10).\(value%10) \(n<1_000_000_000 ? "MB":"GB")"
    }
    public var visibleOffset: UIChartVertex { clamp(offset) }
    public var imageScale: Double {
        naturalWidth > 0 && naturalHeight > 0 ? Self.cropBoxSize / Double(min(naturalWidth, naturalHeight)) * zoom : 1
    }
    public var imageSize: (width: Double, height: Double) {
        (
            naturalWidth > 0 ? Double(naturalWidth) * imageScale : Self.cropBoxSize,
            naturalHeight > 0 ? Double(naturalHeight) * imageScale : Self.cropBoxSize
        )
    }
    func clamp(_ value: UIChartVertex) -> UIChartVertex {
        let size = imageSize
        let mx = max(0, (size.width - 140) / 2)
        let my = max(0, (size.height - 140) / 2)
        return .init(min(mx, max(-mx, value.x)), min(my, max(-my, value.y)))
    }
    public var cropDescriptor: CropDescriptor? {
        guard let imageKey, naturalWidth > 0, naturalHeight > 0 else { return nil }
        let o = visibleOffset
        let side = 140 / imageScale
        // Clamping roundoff to the source bounds keeps exported regions valid
        // at both drag extremes without changing ordinary source transforms.
        let x = min(max(0, Double(naturalWidth) - side), max(0, Double(naturalWidth) / 2 - (70 + o.x) / imageScale))
        let y = min(max(0, Double(naturalHeight) - side), max(0, Double(naturalHeight) / 2 - (70 + o.y) / imageScale))
        return .init(
            imageKey: imageKey, naturalWidth: naturalWidth, naturalHeight: naturalHeight,
            sourceRect: Rect(x, y, side, side), outputPixels: 256, circularMask: true)
    }
    public var sliderValue: UISliderValue { .init(zoom, range: 1...3, step: 0.01) }
    public var zoomLabel: String {
        let n = Int((sliderValue.value * 10).rounded())
        return "\(n/10).\(n%10)×"
    }
    public var activePointerIDs: [Int] { pointOrder + (sliderPointer.map { [$0] } ?? []) }
    public var isDragging: Bool { pan != nil || sliderPointer != nil }
    public var isPinching: Bool { pinch != nil }
    public var isAnimating: Bool { visible && !reducedMotion && entranceAt != nil }
    /// Crop export is a logical deadline even when visual motion is unavailable.
    public var nextDeadline: Double? {
        [exportDeadline, isAnimating ? lastTime + max(1 / 60, lastTime.ulp) : nil].compactMap { $0 }.filter(\.isFinite)
            .min()
    }
    public var presentationScale: Double {
        guard let began = entranceAt, visible, !reducedMotion else { return 1 }
        return 0.96 + 0.04 * Self.spring((lastTime - began) / 0.35)
    }
    public var presentedCropBox: Rect? {
        layout.map { g in
            let scale = presentationScale
            return Rect(
                g.cropBox.x + Self.cropBoxSize / 2 * (1 - scale), g.cropBox.y + Self.cropBoxSize / 2 * (1 - scale),
                Self.cropBoxSize * scale, Self.cropBoxSize * scale)
        }
    }
    public mutating func takeEffects() -> [Effect] {
        return effects.drain()
    }
    @discardableResult public mutating func choose(at time: Double) -> ChooseRequest? {
        guard accepts(time), visible, choiceSequence < UInt64.max else { return nil }
        lastTime = time
        if let pendingChoice { effects.append(.cancelChoose(pendingChoice)) }
        choiceSequence += 1
        let request = ChooseRequest(generation: choiceSequence, requestedAt: time, limits: limits)
        pendingChoice = request
        effects.append(.choose(request))
        return request
    }
    @discardableResult public mutating func completeChoice(
        _ request: ChooseRequest, imageKey: String, naturalWidth: Int, naturalHeight: Int, at time: Double
    ) -> Bool {
        guard accepts(time), pendingChoice == request, !imageKey.isEmpty,
            Self.validateSelection(
                isImage: true, byteCount: 0, pixelWidth: naturalWidth, pixelHeight: naturalHeight, limits: limits)
                == nil, imageGeneration < UInt64.max
        else { return false }
        let old = cropDescriptor
        lastTime = time
        pendingChoice = nil
        self.imageKey = imageKey
        self.naturalWidth = naturalWidth
        self.naturalHeight = naturalHeight
        imageGeneration += 1
        zoom = defaultZoom
        offset = .init(0, 0)
        errorMessage = nil
        cancelPointers(at: time)
        entranceAt = visible && !reducedMotion && (time + 0.35).isFinite && time + 0.35 > time ? time : nil
        cropChanged(from: old, at: time, force: true)
        return true
    }
    @discardableResult public mutating func failChoice(_ request: ChooseRequest, failure: Failure, at time: Double)
        -> Bool
    {
        guard accepts(time), pendingChoice == request else { return false }
        switch failure {
        case .tooLarge(let bytes, let limit): guard bytes >= 0, limit >= 0 else { return false }
        case .dimensions(let w, let h, let pixels):
            guard w >= 0, h >= 0, pixels.isFinite, pixels >= 0 else { return false }
        default: break
        }
        lastTime = time
        pendingChoice = nil
        errorMessage = failure.message
        effects.append(.error(failure.message))
        return true
    }
    @discardableResult public mutating func cancelChoice(_ request: ChooseRequest, at time: Double) -> Bool {
        guard accepts(time), pendingChoice == request else { return false }
        lastTime = time
        pendingChoice = nil
        return true
    }
    /// Call only when replacement prepared pixels and oriented metadata are ready.
    /// Source prop replacement preserves zoom; its image load resets the offset.
    @discardableResult public mutating func synchronize(
        imageKey: String?, naturalWidth: Int = 0, naturalHeight: Int = 0, at time: Double
    ) -> Bool {
        guard accepts(time), imageGeneration < UInt64.max else { return false }
        if let imageKey {
            guard !imageKey.isEmpty, Self.validDimensions(naturalWidth, naturalHeight) else { return false }
        } else {
            guard naturalWidth == 0, naturalHeight == 0 else { return false }
        }
        guard imageKey != self.imageKey || naturalWidth != self.naturalWidth || naturalHeight != self.naturalHeight
        else { return false }
        let old = cropDescriptor
        lastTime = time
        if let pendingChoice { effects.append(.cancelChoose(pendingChoice)) }
        pendingChoice = nil
        self.imageKey = imageKey
        self.naturalWidth = naturalWidth
        self.naturalHeight = naturalHeight
        imageGeneration += 1
        offset = .init(0, 0)
        cancelPointers(at: time)
        cropChanged(from: old, at: time, force: true)
        return true
    }
    @discardableResult public mutating func setZoom(_ value: Double, at time: Double) -> Bool {
        guard accepts(time), value.isFinite else { return false }
        let next = min(3, max(1, value))
        guard next != zoom else { return false }
        let old = cropDescriptor
        lastTime = time
        zoom = next
        cropChanged(from: old, at: time)
        return true
    }
    @discardableResult public mutating func setSliderValue(_ value: Double, at time: Double) -> Bool {
        guard value.isFinite else { return false }
        return setZoom(sliderValue.setting(value).value, at: time)
    }
    @discardableResult public mutating func pan(byX dx: Double, y dy: Double, at time: Double) -> Bool {
        guard accepts(time), dx.isFinite, dy.isFinite else { return false }
        let o = visibleOffset
        let next = UIChartVertex(o.x + dx, o.y + dy)
        guard next.x.isFinite, next.y.isFinite else { return false }
        return setOffset(next, at: time)
    }
    @discardableResult mutating func setOffset(_ value: UIChartVertex, at time: Double) -> Bool {
        guard accepts(time), value.x.isFinite, value.y.isFinite else { return false }
        let next = clamp(value)
        guard next != offset else { return false }
        let old = cropDescriptor
        lastTime = time
        offset = next
        cropChanged(from: old, at: time)
        return true
    }
    @discardableResult public mutating func key(
        _ key: Key, from control: Control = .crop, shift: Bool = false, modifiers: UICompositeModifiers = [],
        at time: Double
    ) -> Bool {
        guard accepts(time), visible, !modifiers.reservesNavigation else { return false }
        if control == .choose {
            if key == .enter || key == .space { return choose(at: time) != nil }
            return false
        }
        if control == .zoom {
            switch key {
            case .left, .down: _ = setSliderValue(sliderValue.adjusting(by: -1).value, at: time)
            case .right, .up: _ = setSliderValue(sliderValue.adjusting(by: 1).value, at: time)
            case .home: _ = setSliderValue(1, at: time)
            case .end: _ = setSliderValue(3, at: time)
            default: return false
            }
            return true
        }
        let step = shift ? 20.0 : 6.0
        switch key {
        case .left: _ = pan(byX: -step, y: 0, at: time)
        case .right: _ = pan(byX: step, y: 0, at: time)
        case .up: _ = pan(byX: 0, y: -step, at: time)
        case .down: _ = pan(byX: 0, y: step, at: time)
        case .zoomIn: _ = setZoom(zoom + 0.1, at: time)
        case .zoomOut: _ = setZoom(zoom - 0.1, at: time)
        default: return false
        }
        return true
    }
    @discardableResult public mutating func wheel(deltaY: Double, x: Double, y: Double, at time: Double) -> Bool {
        guard accepts(time), visible, [deltaY, x, y].allSatisfy(\.isFinite), presentedCropBox?.contains(x, y) == true,
            viewport.contains(x, y)
        else { return false }
        _ = setZoom(deltaY < 0 ? zoom * 1.06 : zoom / 1.06, at: time)
        return true
    }
    /// Absolute native magnification; host retains its real gesture baseline.
    @discardableResult public mutating func pinchZoom(_ value: Double, at time: Double) -> Bool {
        guard visible else { return false }
        return setZoom(value, at: time)
    }
    public mutating func setExportEnabled(_ enabled: Bool, at time: Double) {
        guard accepts(time), enabled != exportEnabled else { return }
        lastTime = time
        exportEnabled = enabled
        cancelExport()
        if enabled { scheduleExport(at: time) }
    }
    @discardableResult public mutating func completeExport(_ request: ExportRequest, at time: Double) -> Bool {
        guard accepts(time), pendingExport == request, request.imageGeneration == imageGeneration,
            request.cropGeneration == cropGeneration
        else { return false }
        lastTime = time
        pendingExport = nil
        return true
    }
    mutating func cancelExport() {
        exportDeadline = nil
        needsInitialExport = false
        if let pendingExport { effects.append(.cancelExport(pendingExport)) }
        pendingExport = nil
    }
    mutating func scheduleExport(at time: Double) {
        guard exportEnabled, cropDescriptor != nil else { return }
        let deadline = time + 0.25
        if deadline.isFinite, deadline > time { exportDeadline = deadline }
    }
    mutating func cropChanged(from old: CropDescriptor?, at time: Double, force: Bool = false) {
        guard force || old != cropDescriptor else { return }
        cropGeneration &+= 1
        cancelExport()
        rebuildPreview()
        scheduleExport(at: time)
    }
    public mutating func advance(at time: Double, visible: Bool, reducedMotion: Bool = false) {
        guard accepts(time) else { return }
        lastTime = time
        self.visible = visible
        self.reducedMotion = reducedMotion
        if !visible { cancelPointers(at: time) }
        if !visible || reducedMotion || entranceAt.map({ time - $0 >= 0.35 }) == true { entranceAt = nil }
        if needsInitialExport {
            needsInitialExport = false
            scheduleExport(at: time)
        }
        if let deadline = exportDeadline, time >= deadline {
            exportDeadline = nil
            if exportEnabled, let descriptor = cropDescriptor, exportSequence < UInt64.max {
                exportSequence += 1
                let request = ExportRequest(
                    generation: exportSequence, imageGeneration: imageGeneration, cropGeneration: cropGeneration,
                    descriptor: descriptor)
                pendingExport = request
                effects.append(.export(request))
            }
        }
    }
    public mutating func dispose(at time: Double) {
        guard accepts(time) else { return }
        lastTime = time
        cancelPointers(at: time)
        cancelExport()
        if let pendingChoice { effects.append(.cancelChoose(pendingChoice)) }
        pendingChoice = nil
        entranceAt = nil
        visible = false
        disposed = true
    }
    private static let springCurve = UISpringCurve(0.4)
    static func spring(_ t: Double) -> Double { springCurve.value(t) }
}
