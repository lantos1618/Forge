import Foundation

private enum Metrics {
    static let controlsX = UIAvatarCropper.cropBoxSize + 16
}

extension UIAvatarCropper {
    public struct Layout: Sendable {
        public let bounds, cropBox, circle, controls, zoomLabel, zoomValue, choose, instruction, error: Rect
        public let previews: [Rect], slider: UISliderLayout, height: Double, stacked: Bool, errorLines: [String]
        func translated(x: Double, y: Double) -> Self {
            func r(_ rect: Rect) -> Rect { Rect(rect.x + x, rect.y + y, rect.width, rect.height) }
            return .init(
                bounds: r(bounds), cropBox: r(cropBox), circle: r(circle), controls: r(controls),
                zoomLabel: r(zoomLabel), zoomValue: r(zoomValue), choose: r(choose), instruction: r(instruction),
                error: r(error), previews: previews.map(r),
                slider: .init(track: r(slider.track), hitRect: r(slider.hitRect), thumbDiameter: slider.thumbDiameter),
                height: height, stacked: stacked, errorLines: errorLines)
        }
    }
    @discardableResult public mutating func measure(width: Double, coarse: Bool = false) -> Double {
        guard !disposed, width.isFinite, width >= 0, width <= 1_000_000 else { return height }
        guard layoutWidth != width || layoutCoarse != coarse || layoutError != errorMessage || layout == nil else {
            return height
        }
        layoutWidth = width
        layoutCoarse = coarse
        layoutError = errorMessage
        let stacked = width < 356
        let controlsWidth = stacked ? max(180, width) : max(180, width - Metrics.controlsX)
        let chooseWidth = ceil(UIFeedbackText.width("Choose photo", size: 12)) + Double(coarse ? 32 : 24) + 2
        let chooseHeight = coarse ? 40.0 : 30.0
        let instruction = coarse ? "Drag to move, pinch to zoom" : "Drag the image to reposition"
        let instructionWidth = ceil(UIFeedbackText.width(instruction, size: 11))
        let chooseY = coarse ? 121.0 : 117.0
        let wrap = chooseWidth + 8 + instructionWidth > controlsWidth
        let instructionY = wrap ? chooseY + chooseHeight + 8 : chooseY + (chooseHeight - 17.6) / 2
        let base = max(coarse ? 163.0 : 149.0, instructionY + 17.6)
        let errorLines = errorMessage.map { UIFeedbackText.lines($0, width: controlsWidth, size: 12) } ?? []
        let errorHeight = Double(errorLines.count) * 18
        let controlsHeight = base + (errorLines.isEmpty ? 0 : 8 + errorHeight)
        height = stacked ? Metrics.controlsX + controlsHeight : max(Self.cropBoxSize, controlsHeight)
        let cx = stacked ? 0.0 : Metrics.controlsX
        let cy = stacked ? Metrics.controlsX : max(0, (height - controlsHeight) / 2)
        let cropY = stacked ? 0.0 : max(0, (height - Self.cropBoxSize) / 2)
        let crop = Rect(0, cropY, Self.cropBoxSize, Self.cropBoxSize)
        let controls = Rect(cx, cy, controlsWidth, controlsHeight)
        let hit = Rect(cx, cy + 87, controlsWidth, coarse ? 26 : 22)
        let track = Rect(cx + 8, hit.y + (hit.height - 6) / 2, max(0, controlsWidth - 16), 6)
        let previewY = cy
        let previews = [
            Rect(cx, previewY, 48, 48), Rect(cx + 60, previewY + 8, 32, 32), Rect(cx + 104, previewY + 13, 22, 22),
        ]
        let local = Layout(
            bounds: Rect(0, 0, width, height), cropBox: crop,
            circle: crop.inset((Self.cropBoxSize - Self.circleDiameter) / 2), controls: controls,
            zoomLabel: Rect(cx, cy + 60, max(0, controlsWidth - 50), 21),
            zoomValue: Rect(cx + max(0, controlsWidth - 50), cy + 60, min(50, controlsWidth), 21),
            choose: Rect(cx, cy + chooseY, chooseWidth, chooseHeight),
            instruction: Rect(
                wrap ? cx : cx + chooseWidth + 8, cy + instructionY,
                wrap ? controlsWidth : max(0, controlsWidth - chooseWidth - 8), 17.6),
            error: Rect(cx, cy + base + 8, controlsWidth, errorHeight), previews: previews,
            slider: .init(track: track, hitRect: hit, thumbDiameter: 16), height: height, stacked: stacked,
            errorLines: errorLines)
        layout = local.translated(x: preparedBounds.x, y: preparedBounds.y)
        geometryRevision += 1
        return height
    }
    public mutating func prepare(
        in bounds: Rect, viewport: Rect, at time: Double, available: Bool = true, reducedMotion: Bool = false,
        coarse: Bool = false
    ) {
        guard accepts(time), Self.valid(bounds), Self.valid(viewport), bounds.width <= 1_000_000 else { return }
        _ = measure(width: bounds.width, coarse: coarse)
        if let layout, layout.bounds.x != bounds.x || layout.bounds.y != bounds.y {
            self.layout = layout.translated(x: bounds.x - layout.bounds.x, y: bounds.y - layout.bounds.y)
            geometryRevision += 1
        }
        preparedBounds = Rect(bounds.x, bounds.y, bounds.width, height)
        self.viewport = viewport
        self.coarse = coarse
        let readable = preparedBounds.clipped(to: viewport)
        advance(at: time, visible: available && readable.width > 0 && readable.height > 0, reducedMotion: reducedMotion)
    }
    mutating func rebuildPreview() {
        let side = Double(Self.previewRasterPixels)
        let frame = Rect(0, 0, side, side)
        guard let descriptor = cropDescriptor, let rect = descriptor.imageRect(in: frame) else {
            previewCommands = []
            contentRevision = 0
            return
        }
        previewCommands = [
            .clipRounded(frame, side / 2), .fill(frame, .raised), .preparedImage(rect, descriptor.imageKey, 1), .unclip,
        ]
        var fingerprint = UIContentFingerprint("OneShotUI.AvatarCropper.preview.v1")
        fingerprint.append(descriptor.imageKey)
        fingerprint.append(UInt64(descriptor.naturalWidth))
        fingerprint.append(UInt64(descriptor.naturalHeight))
        fingerprint.append(descriptor.sourceRect.x.bitPattern)
        fingerprint.append(descriptor.sourceRect.y.bitPattern)
        fingerprint.append(descriptor.sourceRect.width.bitPattern)
        contentRevision = fingerprint.value
    }
    public func id(for control: Control, id: String = "avatar.cropper") -> String { id + "." + control.rawValue }
    public func control(for value: String, id: String = "avatar.cropper") -> Control? {
        Control.allCases.first { self.id(for: $0, id: id) == value }
    }
    @discardableResult public mutating func activate(_ control: Control, at time: Double) -> Bool {
        guard control == .choose else { return false }
        return choose(at: time) != nil
    }
}
