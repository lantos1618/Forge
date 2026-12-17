import Foundation

extension UIAvatarCropper {
    public func draw<L: ControlDrawing>(
        id: String = "avatar.cropper", focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard visible, let g = layout else { return }
        let first = list.hits.count
        var box = DrawingList<L.Action>(width: g.bounds.width, height: g.bounds.height)
        box.commands.append(.clipRounded(g.cropBox, 12))
        box.commands.append(.fill(g.cropBox, .raised))
        if let key = imageKey {
            let size = imageSize
            let o = visibleOffset
            let rect = Rect(
                g.cropBox.x + 80 - size.width / 2 + o.x, g.cropBox.y + 80 - size.height / 2 + o.y, size.width,
                size.height)
            box.commands.append(.preparedImage(rect, key, 1))
        }
        box.commands.append(
            .radialGradient(
                g.cropBox, .init(0.5, 0.5), 0, .init(0.5, 0.5), 0.5,
                [.init(69 / 80.0, Ink(0, 0, 0, 0)), .init(70 / 80.0, Ink(0, 0, 0, 0.5))]))
        box.commands.append(.arc(g.circle.inset(-0.75), 0, 2 * Double.pi, 1.5, Ink(1, 1, 1, 0.85)))
        box.commands.append(.unclip)
        let cropID = self.id(for: .crop, id: id)
        if focused == cropID { box.commands.append(.roundedStroke(g.cropBox.inset(-2), 14, 2, .accent)) }
        let crop = ControlRegion<L.Action>(
            g.cropBox, .choose, cropID,
            accessibility: .init(
                label: "Crop area. Drag or use arrow keys to reposition, + and − to zoom", role: .group),
            keyboardID: cropID)
        box.hits.append(crop)
        UIFeedbackDrawing.append(
            box, scale: presentationScale, anchor: .init(g.cropBox.x + 80, g.cropBox.y + 80), clip: viewport,
            into: &list)
        for (index, rect) in g.previews.enumerated() {
            if previewCommands.isEmpty {
                list.commands.append(.ellipse(rect, .raised))
            } else {
                list.commands.append(
                    .layer(
                        .init(
                            id: id + ".preview", revision: contentRevision, width: Double(Self.previewRasterPixels),
                            height: Double(Self.previewRasterPixels), in: rect, commands: previewCommands)))
            }
            let preview = ControlRegion<L.Action>(
                rect, .choose, id + ".preview.\(index)",
                accessibility: .init(label: "\(Int(rect.width)) px preview", role: .staticText, only: true))
            list.hits.append(preview)
        }
        list.text("Zoom", g.zoomLabel.x, g.zoomLabel.y, g.zoomLabel.width, size: 13, ink: .muted)
        list.commands.append(.rightText(g.zoomValue, zoomLabel, 13, .text, false))
        let track = g.slider.track
        let fraction = sliderValue.fraction
        let x = g.slider.x(for: fraction)
        list.commands.append(.rounded(track, 3, .raised))
        list.commands.append(.rounded(Rect(track.x, track.y, track.width * fraction, 6), 3, .text))
        let thumb = Rect(x - 8, track.y - 5, 16, 16)
        let zoomID = self.id(for: .zoom, id: id)
        if focused == zoomID { list.commands.append(.ellipse(thumb.inset(-4), .accent.opacity(0.35))) }
        list.commands.append(.ellipse(thumb, .text))
        let slider = ControlRegion<L.Action>(
            g.slider.hitRect, .choose, zoomID, accessibility: .init(label: "Zoom", help: zoomLabel), keyboardID: zoomID,
            slider: sliderValue)
        list.hits.append(slider)
        let chooseID = self.id(for: .choose, id: id)
        UIControls.button(
            "Choose photo", in: g.choose,
            state: focused == chooseID ? .focused : hovered == chooseID ? .hovered : .normal, action: .choose,
            value: chooseID, into: &list)
        list.text(
            coarse ? "Drag to move, pinch to zoom" : "Drag the image to reposition", g.instruction.x, g.instruction.y,
            g.instruction.width, size: 11, ink: .muted)
        for (index, line) in g.errorLines.enumerated() {
            list.text(line, g.error.x, g.error.y + Double(index) * 18, g.error.width, size: 12, ink: .danger)
        }
        if let errorMessage {
            let error = ControlRegion<L.Action>(
                g.error, .choose, id + ".error",
                accessibility: .init(label: errorMessage, role: .staticText, only: true))
            list.hits.append(error)
        }
        UIFeedbackText.clipHits(from: first, to: g.bounds.clipped(to: viewport), into: &list)
    }
}
