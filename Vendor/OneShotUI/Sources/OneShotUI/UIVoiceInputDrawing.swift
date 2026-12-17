import Foundation

extension UIVoiceInput {
    public func draw<L: ControlDrawing>(
        in rect: Rect, id: String = "ai.voice", coarse: Bool = false, focused: String? = nil, hovered: String? = nil,
        into list: inout L
    ) {
        guard visible, !disposed else { return }
        let g = layout(in: rect, coarse: coarse)
        let buttonID = id + ".toggle"
        let b = g.button
        let scale = buttonScale
        let r = Rect(
            b.x + b.width * (1 - scale) / 2, b.y + b.height * (1 - scale) / 2, b.width * scale, b.height * scale)
        let ink: Ink = listening ? .danger : .text
        if pulseOpacity > 0 {
            let scale = 1 + 0.7 * UIProfileChecklistMetrics.sample(UIProfileChecklistMetrics.easeOut, pulseProgress)
            list.commands.append(
                .ellipse(
                    Rect(
                        b.x + b.width * (1 - scale) / 2, b.y + b.height * (1 - scale) / 2, b.width * scale,
                        b.height * scale), .danger.opacity(pulseOpacity)))
        }
        list.commands.append(.ellipse(r, ink))
        if hovered == buttonID { list.commands.append(.ellipse(r, .onPrimary.opacity(0.12))) }
        UIControls.focus(b, state: focused == buttonID ? .focused : .normal, into: &list)
        list.commands.append(
            .icon(
                Rect(r.x + (r.width - 15) / 2, r.y + (r.height - 15) / 2, 15, 15), listening ? .stop : .microphone,
                .onPrimary))
        let hit = ControlRegion<L.Action>(
            b, .choose, buttonID,
            accessibility: .init(label: listening ? "Stop listening" : "Start listening", pressed: listening))
        list.hits.append(hit)
        list.commands.append(.clip(g.waveform))
        for bar in bars(in: g.waveform) { list.commands.append(.rounded(bar, 1.5, listening ? .text : .muted)) }
        list.commands.append(.unclip)
        let text = displayText
        let size = displaySize
        let lines =
            preparedWidth == g.transcript.width && preparedText == text && preparedSize == size
            ? preparedLines
            : TextTypography.chunks(text, width: max(1, g.transcript.width), size: size, mono: false).map(\.text)
        for (i, line) in lines.enumerated() {
            let r = Rect(g.transcript.x, g.transcript.y + Double(i) * 20, g.transcript.width, 20)
            let ink: Ink = listening || final == nil ? .muted : .text
            // The drawing vocabulary has no foreground-filter command. A four
            // sample glyph spread preserves the source's finite 2px blur settle.
            if !listening, finalBlur > 0 {
                for (dx, dy) in [(-1.0, 0.0), (1.0, 0.0), (0.0, -1.0), (0.0, 1.0)] {
                    list.commands.append(
                        .text(
                            Rect(r.x + dx * finalBlur, r.y + dy * finalBlur, r.width, r.height), line, size,
                            ink.opacity((1 - finalProgress) * 0.12), false))
                }
            }
            list.commands.append(
                .styledText(
                    r,
                    [
                        .init(
                            line, ink.opacity(listening ? 1 : finalOpacity),
                            style: .init(bold: final != nil && !listening))
                    ], size, false))
        }
        let semantic = ControlRegion<L.Action>(
            g.transcript, .choose, id + ".transcript", accessibility: .init(label: text, role: .staticText, only: true))
        list.hits.append(semantic)
    }
}
