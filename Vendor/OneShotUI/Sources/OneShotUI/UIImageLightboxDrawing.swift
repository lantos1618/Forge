import CoreText
import Foundation

extension UIImageLightbox {
    mutating func rebuildLayout() {
        guard isPresented, let item = currentItem, viewport.width > 0, viewport.height > 0 else {
            layout = nil
            return
        }
        let captionWidth = max(0, viewport.width - 24)
        if self.captionWidth != captionWidth {
            self.captionWidth = captionWidth
            captionLines = TextTypography.chunks(
                runs: [StyledTextRun(captionTitle, .text, style: TextStyle(bold: true))], width: max(1, captionWidth),
                size: 13, mono: false
            ).map { line in
                let text = line.text
                let ct = CTLineCreateWithAttributedString(
                    TextTypography.attributed([StyledTextRun(text, .text, style: TextStyle(bold: true))], size: 13))
                return (text, ceil(CTLineGetTypographicBounds(ct, nil, nil, nil)))
            }
        }
        let stage = Rect(
            viewport.x, viewport.y + 64 + insets.top, viewport.width,
            max(0, viewport.height - 194 - insets.top - insets.bottom))
        let stageH = max(120, stage.height)
        let width = max(0, min(stage.width * 0.92, 1100, stageH / item.ratio))
        let height = width * item.ratio
        let frame = Rect(stage.x + (stage.width - width) / 2, stage.y + (stage.height - height) / 2, width, height)
        cacheImageComposition(item: item, width: width, height: height)
        let fw = max(0, width * fs.value)
        let fh = max(0, height * fs.value)
        let displayed = Rect(frame.x + (width - fw) / 2 + fx.value, frame.y + (height - fh) / 2 + fy.value, fw, fh)
        let iw = max(0, fw * zs.value)
        let ih = max(0, fh * zs.value)
        let image = Rect(
            displayed.x + (fw - iw) / 2 + zx.value * fs.value, displayed.y + (fh - ih) / 2 + zy.value * fs.value, iw, ih
        )
        let thumbs = Rect(
            viewport.x, viewport.y + max(0, viewport.height - 76 - insets.bottom), viewport.width, 76 + insets.bottom)
        let maximum = max(0, Double(items.count) * 58 - 6 + 24 - thumbs.width)
        let content = max(0, Double(items.count) * 58 - 6)
        let origin = thumbs.x + max(12, (thumbs.width - content) / 2) - thumbnailScroll
        var controls: [Control: Rect] = [
            .backdrop: viewport, .stage: stage,
            .close: Rect(viewport.x + max(0, viewport.width - 50), viewport.y + max(12, insets.top), 38, 38),
            .zoom: Rect(viewport.x + max(0, viewport.width - 94), viewport.y + max(12, insets.top), 38, 38),
        ]
        if viewport.width >= 640 {
            controls[.previous] = Rect(viewport.x + 16, viewport.y + viewport.height / 2 - 24, 48, 48)
            controls[.next] = Rect(
                viewport.x + max(0, viewport.width - 64), viewport.y + viewport.height / 2 - 24, 48, 48)
        }
        for (i, item) in items.enumerated() {
            controls[.thumbnail(item.id)] = Rect(origin + Double(i) * 58, thumbs.y + 12 - (i == index ? 2 : 0), 52, 52)
        }
        let captionHeight = Double(captionLines.count) * 20 + (captionMeta.isEmpty ? 0 : 18)
        layout = Layout(
            viewport: viewport, stage: stage, frame: frame, displayedFrame: displayed, displayedImage: image,
            caption: Rect(
                viewport.x + 12, viewport.y + max(0, viewport.height - 86 - insets.bottom - captionHeight),
                captionWidth, captionHeight), thumbnails: thumbs, controls: controls, thumbnailMaximum: maximum)
    }
    public func draw<L: ControlDrawing>(focused: String? = nil, hovered: String? = nil, into list: inout L) {
        guard isPresented, available, let g = layout, let item = currentItem else { return }
        let first = list.hits.count
        let white = Ink(1, 1, 1)
        let alpha = min(1, max(0, chrome.value))
        let imageAlpha = min(1, max(0, fo.value))
        list.commands.append(.clip(g.viewport))
        list.commands.append(.backdrop(g.viewport, 0, min(1, max(0, backdrop.value))))
        list.commands.append(.fill(g.viewport, Ink(8 / 255, 8 / 255, 10 / 255, 0.92 * min(1, max(0, backdrop.value)))))
        let modal = ControlRegion<L.Action>(
            g.viewport, .choose, prefix,
            accessibility: .init(label: "Image viewer", role: .dialog, only: true, modal: true))
        list.hits.append(modal)
        list.hits.append(
            .init(
                g.viewport, .choose, id(for: .backdrop, id: prefix),
                accessibility: .init(label: "Close image viewer", hidden: true)))
        list.commands.append(.clip(g.stage))
        if g.frame.width > 0, g.frame.height > 0, !imageCommands.isEmpty {
            // fo belongs to the source parent frame. Compose overlapping
            // fallback/full pixels first, then apply that opacity once. The
            // canonical unzoomed raster remains warm while pan/zoom/shared-
            // element transforms alter only this destination and group alpha.
            let scale = g.displayedImage.width / g.frame.width
            let destination = Rect(
                g.displayedImage.x, g.displayedImage.y, g.displayedImage.width, g.displayedImage.height + 12 * scale)
            list.commands.append(
                .layer(
                    .init(
                        id: prefix + ".image." + item.id.token, revision: imageContentRevision, width: g.frame.width,
                        height: g.frame.height + 12, in: destination, opacity: imageAlpha, commands: imageCommands)))
        }
        list.commands.append(.unclip)
        let stageHit = ControlRegion<L.Action>(
            g.stage, .choose, id(for: .stage, id: prefix),
            accessibility: .init(
                label: item.title,
                help:
                    "Swipe left or right to change image; pinch or use + and − to zoom; swipe down or Escape to close",
                role: .group))
        list.hits.append(stageHit)
        list.commands.append(
            .text(
                Rect(g.viewport.x + 12, g.viewport.y + max(12, insets.top) + 10, max(0, g.viewport.width - 120), 22),
                countText, 13, white.opacity(alpha), true))
        for control in [Control.zoom, .close, .previous, .next] {
            guard let rect = g.controls[control] else { continue }
            let value = id(for: control, id: prefix)
            let icon: IconName =
                control == .close
                ? .close : control == .previous ? .chevronLeft : control == .next ? .chevronRight : .search
            list.commands.append(
                .ellipse(
                    rect, white.opacity((hovered == value ? 0.2 : control == .zoom && zoom > 1 ? 0.25 : 0.1) * alpha)))
            list.commands.append(
                .icon(
                    Rect(rect.x + (rect.width - 18) / 2, rect.y + (rect.height - 18) / 2, 18, 18), icon,
                    white.opacity(alpha)))
            if focused == value {
                list.commands.append(.roundedStroke(rect.inset(-2), rect.width / 2 + 2, 2, white.opacity(alpha)))
            }
            let label =
                control == .close
                ? UIStrings.Action.close
                : control == .previous
                    ? UIStrings.Action.previous
                    : control == .next
                        ? UIStrings.Action.next : zoom > 1 ? UIStrings.Action.zoomOut : UIStrings.Action.zoomIn
            var hit = ControlRegion<L.Action>(
                rect, .choose, value,
                accessibility: .init(label: label, role: control == .zoom ? .toggleButton : .button))
            if control == .zoom { hit.accessibility.pressed = zoom > 1 }
            list.hits.append(hit)
        }
        for (i, line) in captionLines.enumerated() {
            let width = min(g.caption.width, line.1)
            list.commands.append(
                .styledText(
                    Rect(g.caption.x + (g.caption.width - width) / 2, g.caption.y + Double(i) * 20, width, 22),
                    [StyledTextRun(line.0, white.opacity(alpha), style: TextStyle(bold: true))], 13, false))
        }
        if !captionMeta.isEmpty {
            list.commands.append(
                .centerText(
                    Rect(g.caption.x, g.caption.y + Double(captionLines.count) * 20, g.caption.width, 20), captionMeta,
                    12, white.opacity(alpha * 0.65), false))
        }
        list.commands.append(.clip(g.thumbnails.clipped(to: g.viewport)))
        for (i, item) in items.enumerated() {
            guard let rect = g.controls[.thumbnail(item.id)] else { continue }
            let clipped = rect.clipped(to: g.thumbnails).clipped(to: g.viewport)
            guard clipped.width > 0, clipped.height > 0 else { continue }
            let value = id(for: .thumbnail(item.id), id: prefix)
            let opacity = alpha * (i == index ? 1 : hovered == value ? 0.8 : 0.45)
            list.commands.append(.clipRounded(rect, 8))
            list.commands.append(.rounded(rect, 8, Ink(0.13, 0.13, 0.13, opacity)))
            if !item.thumbnailKey.isEmpty {
                let image = Self.cover(in: rect, ratio: item.ratio)
                list.commands.append(.preparedImage(image, item.thumbnailKey, opacity))
            }
            list.commands.append(.unclip)
            if i == index || focused == value {
                list.commands.append(.roundedStroke(rect.inset(-2), 10, 2, white.opacity(alpha)))
            }
            let hit = ControlRegion<L.Action>(
                clipped, .choose, value,
                accessibility: .init(
                    label: item.title, role: .button, pressed: i == index, positionInSet: i + 1, setSize: items.count))
            list.hits.append(hit)
        }
        list.commands.append(.unclip)
        list.commands.append(.unclip)
        for i in first..<list.hits.count {
            list.hits[i].accessibility.parentID = prefix
            if phase == .closing { list.hits[i].accessibility.enabled = false }
            list.hits[i].rect = list.hits[i].rect.clipped(to: g.viewport)
        }
    }
    static func cover(in rect: Rect, ratio: Double) -> Rect {
        let width = max(rect.width, rect.height / ratio)
        let height = width * ratio
        return Rect(rect.x + (rect.width - width) / 2, rect.y + (rect.height - height) / 2, width, height)
    }
    mutating func cacheImageComposition(item: Item, width: Double, height: Double) {
        let signature = ImageContentSignature(
            width: width, height: height, thumbnailKey: item.thumbnailKey, fullKey: item.fullKey, fullReady: fullReady)
        guard imageContentSignature != signature else { return }
        let image = Rect(0, 0, width, height)
        var commands: [DrawCommand] = [
            .rounded(Rect(0, 12, width, height), 8, Ink(0, 0, 0, 0.3)), .clipRounded(image, 8),
            .rounded(image, 8, Ink(0.13, 0.13, 0.13)),
        ]
        if !item.thumbnailKey.isEmpty { commands.append(.preparedImage(image, item.thumbnailKey, 1)) }
        if fullReady, let key = item.fullKey, !key.isEmpty { commands.append(.preparedImage(image, key, 1)) }
        commands.append(.unclip)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(commands) else {
            imageCommands = []
            imageContentSignature = nil
            return
        }
        var fingerprint = UIContentFingerprint("OneShotUI.Lightbox.image.v1")
        fingerprint.append(data)
        imageContentSignature = signature
        imageCommands = commands
        imageContentRevision = fingerprint.value
    }
}
