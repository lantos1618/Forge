import Foundation

/// Source panel: max width 420, safe inset 16, padding 20, title 16/semibold,
/// description/error 13, footer gap 8. Oversize content scrolls inside the panel.
public struct UIAsyncAlertDialogLayout: Sendable {
    public private(set) var viewport, panel, contentClip, title, description, error, cancel, confirm: Rect
    public let titleLines, descriptionLines, errorLines: [String]
    public let descriptionStyledLines: [[StyledTextRun]]
    public let maximumScroll, scrollOffset: Double
    public init(
        viewport: Rect, title: String, description: String, error: String?, confirmLabel: String, cancelLabel: String,
        coarse: Bool = false, scroll: Double = 0, descriptionRuns: [StyledTextRun]? = nil
    ) {
        let valid = viewport.isFinite
        let v = valid ? viewport : Rect(0, 0, 0, 0)
        self.viewport = v
        let width = min(420, max(0, v.width - 32))
        let inner = max(0, width - 40)
        func lines(_ text: String, size: Double, bold: Bool = false) -> [String] {
            guard !text.isEmpty else { return [] }
            return TextTypography.chunks(
                runs: [StyledTextRun(text, .text, style: TextStyle(bold: bold))], width: max(1, inner), size: size,
                mono: false
            ).map(\.text)
        }
        titleLines = lines(title, size: 16, bold: true)
        let runs = descriptionRuns ?? [StyledTextRun(description, .muted)]
        let chunks = TextTypography.chunks(runs: runs, width: max(1, inner), size: 13, mono: false)
        descriptionLines = description.isEmpty ? [] : chunks.map(\.text)
        descriptionStyledLines =
            description.isEmpty
            ? []
            : chunks.map { chunk in
                let end = chunk.start + (chunk.text as NSString).length
                var offset = 0
                var result: [StyledTextRun] = []
                for run in runs {
                    let count = (run.text as NSString).length
                    let lo = max(offset, chunk.start)
                    let hi = min(offset + count, end)
                    if hi > lo {
                        var part = run
                        part.text = (run.text as NSString).substring(
                            with: NSRange(location: lo - offset, length: hi - lo))
                        result.append(part)
                    }
                    offset += count
                }
                return result
            }
        errorLines =
            error.map { TextTypography.chunks($0, width: max(1, inner - 20), size: 13, mono: false).map(\.text) } ?? []
        let titleHeight = Double(titleLines.count) * 24
        let descriptionHeight = Double(descriptionLines.count) * 19.5
        let errorHeight = Double(errorLines.count) * 19.5
        let buttonHeight = coarse ? 44.0 : 36.0
        let cancelWidth = min(inner, max(64, UIAsyncAlertDialogLayout.textWidth(cancelLabel) + 24))
        // Reserve the spinner slot so pending never shifts the action row.
        let confirmWidth = min(inner, max(80, UIAsyncAlertDialogLayout.textWidth(confirmLabel) + 44))
        let wrap = cancelWidth + confirmWidth + 8 > inner
        let buttonRows = wrap ? 2.0 : 1.0
        let contentHeight =
            40 + titleHeight + (titleHeight > 0 ? 6 : 0) + descriptionHeight + (errorHeight > 0 ? 12 + errorHeight : 0)
            + 16 + buttonRows * buttonHeight + (wrap ? 8 : 0)
        let height = min(max(0, v.height - 32), contentHeight)
        panel = Rect(v.x + (v.width - width) / 2, v.y + (v.height - height) / 2, width, height)
        contentClip = panel.inset(min(1, max(0, width / 2)))
        maximumScroll = max(0, contentHeight - height)
        scrollOffset = min(max(0, scroll.isFinite ? scroll : 0), maximumScroll)
        let x = panel.x + 20
        let y = panel.y + 20 - scrollOffset
        self.title = Rect(x, y, inner, titleHeight)
        self.description = Rect(x, y + titleHeight + (titleHeight > 0 ? 6 : 0), inner, descriptionHeight)
        let errorY = self.description.y + descriptionHeight + 12
        self.error = Rect(x + 20, errorY, max(0, inner - 20), errorHeight)
        let buttonY = self.description.y + descriptionHeight + (errorHeight > 0 ? 12 + errorHeight : 0) + 16
        cancel = Rect(wrap ? x : x + inner - cancelWidth - confirmWidth - 8, buttonY, cancelWidth, buttonHeight)
        confirm = Rect(x + inner - confirmWidth, buttonY + (wrap ? buttonHeight + 8 : 0), confirmWidth, buttonHeight)
    }
    /// Reuses measured text during the source's 180ms grid-row reveal.
    public func revealingError(_ progress: Double) -> Self {
        guard error.height > 0, maximumScroll == 0 else { return self }
        var result = self
        let hidden = (error.height + 12) * (1 - min(1, max(0, progress)))
        let dy = hidden / 2
        func shift(_ rect: Rect, _ delta: Double) -> Rect { Rect(rect.x, rect.y + delta, rect.width, rect.height) }
        result.panel = Rect(panel.x, panel.y + dy, panel.width, max(0, panel.height - hidden))
        result.contentClip = result.panel.inset(1)
        result.title = shift(title, dy)
        result.description = shift(description, dy)
        result.error = Rect(error.x, error.y + dy, error.width, error.height * progress)
        result.cancel = shift(cancel, -dy)
        result.confirm = shift(confirm, -dy)
        return result
    }
    private static func textWidth(_ text: String) -> Double {
        UIFeedbackText.width(text, size: UIControls.fontSize)
    }
}

extension UIAsyncAlertDialog {
    public func draw<L: ControlDrawing>(id: String, focused: String? = nil, hovered: String? = nil, into list: inout L)
    {
        guard mounted, let g = geometry, g.panel.width > 0, g.panel.height > 0 else { return }
        list.commands.append(.fill(g.viewport, Ink(0, 0, 0, 0.4 * backdropOpacity)))
        // The viewport hit must precede every panel target. The host also masks
        // the whole viewport and keyboard accessibility tree for its top modal.
        if open {
            let outside = ControlRegion<L.Action>(
                g.viewport, .choose, id + ".outside", accessibility: .init(hidden: true), keyboardID: nil)
            list.hits.append(outside)
        }
        var panel = DrawingList<L.Action>(width: g.viewport.width, height: g.viewport.height)
        panel.commands.append(.backdrop(g.panel, 14, 1))
        panel.commands.append(.rounded(g.panel, 14, .panel))
        panel.commands.append(.roundedStroke(g.panel.inset(0.5), 14, 1, .line))
        panel.commands.append(.clipRounded(g.contentClip, 13))
        func text(_ lines: [String], in rect: Rect, size: Double, pitch: Double, ink: Ink = .text, bold: Bool = false) {
            for (index, line) in lines.enumerated() {
                panel.commands.append(
                    .styledText(
                        Rect(rect.x, rect.y + Double(index) * pitch, rect.width, pitch),
                        [StyledTextRun(line, ink, style: TextStyle(bold: bold))], size, false))
            }
        }
        text(g.titleLines, in: g.title, size: 16, pitch: 24, bold: true)
        for (index, runs) in g.descriptionStyledLines.enumerated() {
            panel.commands.append(
                .styledText(
                    Rect(g.description.x, g.description.y + Double(index) * 19.5, g.description.width, 19.5), runs, 13,
                    false))
        }
        if !g.errorLines.isEmpty {
            panel.commands.append(.clip(Rect(g.panel.x + 20, g.error.y, max(0, g.panel.width - 40), g.error.height)))
            panel.commands.append(
                .icon(Rect(g.error.x - 20, g.error.y + 2, 14, 14), .warning, .danger.opacity(errorProgress)))
            text(g.errorLines, in: g.error, size: 13, pitch: 19.5, ink: .danger.opacity(errorProgress))
            panel.commands.append(.unclip)
        }
        func buttonState(_ value: String) -> UIControls.State {
            busy ? .disabled : (focused == value ? .focused : (hovered == value ? .hovered : .normal))
        }
        // UIControls owns label, spinner and focus-ring geometry. Disabled AX
        // children are retained explicitly because the shared drawer omits hits.
        for (suffix, label, rect, variant, loading) in [
            ("cancel", cancelLabel, g.cancel, UIControls.Variant.secondary, false),
            ("confirm", confirmLabel, g.confirm, tone == .danger ? .destructive : .primary, pending),
        ] {
            let value = id + "." + suffix
            UIControls.button(
                label, in: rect, variant: variant, state: buttonState(value), iconRotation: spinnerRotation,
                loading: loading,
                action: .choose, value: value, into: &panel)
            if busy {
                let hit = ControlRegion<L.Action>(
                    rect, .choose, value, accessibility: .init(label: label, role: .button, enabled: false, only: true))
                panel.hits.append(hit)
            }
        }
        panel.commands.append(.unclip)
        // A panel-only hit intercepts interior clicks without inventing an action.
        if open {
            let interior = ControlRegion<L.Action>(
                g.panel, .choose, id + ".panel", accessibility: .init(hidden: true), keyboardID: nil)
            panel.hits.insert(interior, at: 0)
        }
        let metadata = ControlRegion<L.Action>(
            g.panel, .choose, id + ".dialog",
            accessibility: .init(
                label: title, help: description, role: .alertDialog, only: true, busy: busy, modal: true),
            keyboardID: id + ".panel")
        panel.hits.append(metadata)
        if let error {
            let status = ControlRegion<L.Action>(
                g.error.clipped(to: g.contentClip), .choose, id + ".error",
                accessibility: .init(label: error, parentID: id + ".dialog", role: .staticText, only: true))
            panel.hits.append(status)
        }
        // Clip both normal and disabled children to the scrollport before the
        // finite transform, keeping pointer and accessibility frames identical.
        panel.hits = panel.hits.compactMap { hit in
            var next = hit
            if next.value != id + ".dialog" && next.value != id + ".panel" {
                next.rect = hit.rect.clipped(to: g.contentClip)
                next.accessibility.parentID = id + ".dialog"
            }
            return next.rect.width > 0 && next.rect.height > 0 ? next : nil
        }
        UIFeedbackDrawing.append(
            panel, dx: shakeX, dy: offsetY, scale: scale,
            anchor: .init(g.panel.x + g.panel.width / 2, g.panel.y + g.panel.height / 2), opacity: opacity,
            interactive: open, clip: g.viewport, into: &list)
    }
}
