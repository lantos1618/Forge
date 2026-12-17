import CoreText
import Foundation

public enum UIRichTextEditorDrawing {
    public struct Line: Sendable {
        public let runs: [UIRichTextRun], rect: Rect, size: Double, offset: Int, kind: UIRichTextBlock.Kind,
            quoted: Bool
    }
    public struct Prepared: Sendable {
        public let lines: [Line], quotes: [Rect], markers: [(String, Rect)], height: Double
    }
    private static func styled(_ runs: [UIRichTextRun], block: UIRichTextBlock.Kind, quoted: Bool = false)
        -> [StyledTextRun]
    {
        runs.map { run in
            .init(
                run.text, run.marks.href == nil ? (quoted || block == .blockquote ? .muted : .text) : .accent,
                style: .init(
                    bold: run.marks.bold || block == .h2 || block == .h3,
                    italic: run.marks.italic || quoted || block == .blockquote, code: run.marks.code,
                    link: run.marks.href))
        }
    }
    private static func advance(_ runs: [UIRichTextRun], size: Double) -> Double {
        let line = CTLineCreateWithAttributedString(
            TextTypography.attributed(styled(runs, block: .paragraph), size: size))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }
    public static func prepare(_ document: UIRichTextDocument, width: Double, coarse: Bool = false) -> Prepared {
        guard width.isFinite, width > 0, width <= 16384 else {
            return .init(lines: [], quotes: [], markers: [], height: 200)
        }
        var y = 16.0
        var offset = 0
        var counters: [String: Int] = [:]
        var items: Set<String> = []
        var lines: [Line] = []
        var quotes: [Rect] = []
        var markers: [(String, Rect)] = []
        for (blockIndex, block) in document.blocks.enumerated() {
            let list = block.listKind != nil
            let quote = block.isQuoted
            let kind = block.paragraphStyle
            let size = kind == .h2 ? 22.0 : (kind == .h3 || coarse ? 16.0 : 14.0)
            let lineHeight = ceil(size * 1.7)
            let indent = Double(block.listDepth) * 20 + (quote ? 12.0 : 0)
            let x = 16 + indent
            let available = max(1, width - 32 - indent - (quote ? 12 : 0))
            if kind == .h3 { y += 12 }
            let startY = y
            if quote { y += 8 }
            if let container = block.containers.last(where: { $0.kind == .ul || $0.kind == .ol }),
                let item = block.containers.last(where: { $0.kind == .li }), items.insert(item.id).inserted
            {
                counters[container.id, default: 0] += 1
                markers.append(
                    (
                        container.kind == .ol ? "\(counters[container.id,default:0])." : "•",
                        Rect(16 + max(0, indent - 20), y, 18, lineHeight)
                    ))
            }
            let chunks = TextTypography.chunks(
                runs: styled(block.runs, block: kind, quoted: quote), width: available, size: size, mono: kind == .pre)
            for chunk in chunks {
                let runs = UIRichTextDocument.slice(block.runs, .init(chunk.start, chunk.text.utf16.count))
                lines.append(
                    .init(
                        runs: runs, rect: Rect(x, y, available, lineHeight), size: size, offset: offset + chunk.start,
                        kind: kind, quoted: quote))
                y += lineHeight
            }
            if quote {
                y += 8
                quotes.append(Rect(16, startY, width - 32, y - startY))
            }
            let continuesList =
                list && document.blocks.indices.contains(blockIndex + 1)
                && document.blocks[blockIndex + 1].containers.contains(where: { container in
                    block.containers.contains(container) && (container.kind == .ul || container.kind == .ol)
                })
            y += continuesList ? 0 : (kind == .h2 ? 8 : (kind == .h3 ? 6 : 10))
            offset += block.text.utf16.count + 1
        }
        return .init(lines: lines, quotes: quotes, markers: markers, height: max(200, y + 6))
    }
    /// Selection geometry for deterministic headless poses. Native hosts replace
    /// this with NSTextLayoutManager geometry in catalog coordinates.
    public static func selectionRect(_ selection: UIRichTextRange, prepared: Prepared, body: Rect) -> Rect {
        guard
            let line = prepared.lines.first(where: {
                selection.location >= $0.offset
                    && selection.location <= $0.offset + $0.runs.map(\.text).joined().utf16.count
            }) ?? prepared.lines.last
        else { return Rect(body.x + 16, body.y + 16, 1, 24) }
        let length = line.runs.map(\.text).joined().utf16.count
        let start = max(0, selection.location - line.offset)
        let selected = min(selection.length, max(0, length - start))
        let prefix = UIRichTextDocument.slice(line.runs, .init(0, start))
        let middle = UIRichTextDocument.slice(line.runs, .init(start, selected))
        return Rect(
            body.x + line.rect.x + advance(prefix, size: line.size), body.y + line.rect.y,
            max(1, advance(middle, size: line.size)), line.rect.height)
    }
    public static func bubbleRect(selection: Rect, host: Rect, viewport: Rect, link: Bool, coarse: Bool) -> Rect {
        let half = link ? 130.0 : 90.0
        let width = min(max(0, host.width - 8), link ? 246.0 : (coarse ? 164.0 : 136.0))
        let height = coarse ? 44.0 : 38.0
        let center = min(
            host.x + max(half, host.width - half),
            max(host.x + min(half, host.width / 2), selection.x + selection.width / 2))
        let x = min(
            max(viewport.x + 4, center - width / 2), max(viewport.x + 4, viewport.x + viewport.width - width - 4))
        let y = coarse ? selection.y + selection.height + 10 : selection.y - height - 8
        return Rect(
            x, min(max(viewport.y + 4, y), max(viewport.y + 4, viewport.y + viewport.height - height - 4)), width,
            height)
    }
    public static func draw<L: ControlDrawing>(
        _ model: UIRichTextEditor, prepared: Prepared, layout: UIRichTextEditor.Layout, id: String,
        nativeInputs: Set<String> = [], focused: String? = nil, hovered: String? = nil,
        saveState: UIRichTextEditor.SaveState? = nil, savePose: UIRichTextEditorMotion.Pose = .init(),
        into list: inout L
    ) {
        list.commands.append(.rounded(layout.bounds, 10, .panel))
        list.commands.append(.roundedStroke(layout.bounds, 10, 1, .line))
        list.commands.append(
            .line(
                layout.toolbar.x, layout.toolbar.y + layout.toolbar.height, layout.toolbar.x + layout.toolbar.width,
                layout.toolbar.y + layout.toolbar.height, 1, .line))
        let bar = ControlRegion<L.Action>(
            layout.toolbar, .choose, id + ".toolbar",
            accessibility: .init(label: "Formatting", role: .toolbar, only: true))
        list.hits.append(bar)
        for tool in layout.tools {
            drawTool(
                tool.command, rect: tool.rect, id: id + ".tool." + tool.command.rawValue, model: model, bubble: false,
                focused: focused, hovered: hovered, into: &list)
        }
        for index in [4, 7] where layout.tools.indices.contains(index) {
            let r = layout.tools[index].rect
            if index > 0, layout.tools[index - 1].rect.y == r.y {
                list.commands.append(.line(r.x - 6, r.y + 4, r.x - 6, r.y + r.height - 4, 1, .line))
            }
        }
        let body = layout.body
        if !nativeInputs.contains(id + ".body") {
            list.commands.append(.clip(body))
            if model.document.isEmpty {
                list.text(model.placeholder, body.x + 16, body.y + 16, max(0, body.width - 32), size: 14, ink: .muted)
            }
            for rect in prepared.quotes {
                list.commands.append(
                    .rounded(Rect(body.x + rect.x, body.y + rect.y, rect.width, rect.height), 6, .raised))
            }
            for (marker, rect) in prepared.markers {
                list.text(marker, body.x + rect.x, body.y + rect.y, rect.width, size: 14)
            }
            for line in prepared.lines {
                let rect = Rect(body.x + line.rect.x, body.y + line.rect.y, line.rect.width, line.rect.height)
                list.commands.append(
                    .styledText(
                        rect, styled(line.runs, block: line.kind, quoted: line.quoted), line.size, line.kind == .pre))
                var x = rect.x
                for run in line.runs {
                    let width = advance([run], size: line.size)
                    if run.marks.underline || run.marks.href != nil {
                        list.commands.append(
                            .line(
                                x, rect.y + line.size * 1.15, x + width, rect.y + line.size * 1.15, 1,
                                run.marks.href == nil ? .text : .accent))
                    }
                    if run.marks.strike {
                        list.commands.append(
                            .line(x, rect.y + line.size * 0.7, x + width, rect.y + line.size * 0.7, 1, .text))
                    }
                    x += width
                }
            }
            list.commands.append(.unclip)
        }
        let region = ControlRegion<L.Action>(
            body, .choose, id + ".body",
            accessibility: .init(
                label: model.accessibilityLabel, help: "Editable multiline rich text. " + model.placeholder,
                role: .group, hidden: nativeInputs.contains(id + ".body")))
        list.hits.append(region)
        list.commands.append(
            .line(layout.footer.x, layout.footer.y, layout.footer.x + layout.footer.width, layout.footer.y, 1, .line))
        list.text(
            model.footerText, layout.footer.x + 12, layout.footer.y + 8, max(0, layout.footer.width - 24), size: 12,
            ink: .muted)
        let save = saveState ?? model.visibleSaveState
        if save != .idle {
            list.commands.append(
                .rightText(
                    Rect(
                        layout.footer.x + 12, layout.footer.y + 8 + savePose.offsetY, max(0, layout.footer.width - 24),
                        20), save.text, 12, (save == .error ? Ink.danger : Ink.muted).opacity(savePose.opacity), false))
            let approximateTextWidth = save == .saved ? 34.0 : 82.0
            if save == .saved || save == .error {
                list.commands.append(
                    .icon(
                        Rect(
                            layout.footer.x + layout.footer.width - 12 - approximateTextWidth - 16,
                            layout.footer.y + 10 + savePose.offsetY, 12, 12), save == .saved ? .check : .warning,
                        (save == .saved ? Ink.success : Ink.danger).opacity(savePose.opacity)))
            }
            let status = ControlRegion<L.Action>(
                layout.footer, .choose, id + ".save-status",
                accessibility: .init(label: save.text, role: .staticText, only: true))
            list.hits.append(status)
        }
    }
    public static func drawTool<L: ControlDrawing>(
        _ command: UIRichTextEditor.Command, rect: Rect, id: String, model: UIRichTextEditor, bubble: Bool,
        focused: String?, hovered: String?, into list: inout L
    ) {
        let active = model.active.contains(command)
        let ink: Ink = bubble ? .onPrimary : .text
        if active || hovered == id {
            list.commands.append(.rounded(rect, 6, bubble ? .onPrimary.opacity(0.15) : .raised))
        }
        if focused == id { list.commands.append(.roundedStroke(rect.inset(1), 5, 1, .accent)) }
        let cx = rect.x + rect.width / 2
        let cy = rect.y + rect.height / 2
        switch command {
        case .insertUnorderedList, .insertOrderedList:
            for row in 0..<3 {
                let y = cy - 5 + Double(row) * 5
                if command == .insertUnorderedList {
                    list.commands.append(.ellipse(Rect(cx - 7, y - 1, 2, 2), ink))
                } else {
                    list.text("\(row+1)", cx - 8, y - 5, 5, size: 7, ink: ink)
                }
                list.commands.append(.line(cx - 2, y, cx + 7, y, 1.25, ink))
            }
        case .blockquote:
            for dx in [-5.0, 2.0] {
                list.commands.append(.roundedStroke(Rect(cx + dx, cy - 5, 4, 6), 1, 1.2, ink))
                list.commands.append(.line(cx + dx + 4, cy + 1, cx + dx + 1, cy + 5, 1.2, ink))
            }
        case .code: list.commands.append(.icon(Rect(cx - 7.5, cy - 7.5, 15, 15), .code, ink))
        case .link:
            list.commands.append(.arc(Rect(cx - 7, cy - 1, 8, 8), 0.1, 4.2, 1.3, ink))
            list.commands.append(.arc(Rect(cx - 1, cy - 7, 8, 8), 3.2, 7.3, 1.3, ink))
            list.commands.append(.line(cx - 3, cy + 3, cx + 3, cy - 3, 1.3, ink))
        case .bold, .italic:
            var style = TextStyle(bold: command == .bold, italic: command == .italic)
            if command == .italic { style.math = true }
            list.commands.append(
                .styledText(
                    Rect(cx - (command == .bold ? 4.5 : 3), cy - 10, 12, 21), [.init(command.glyph, ink, style: style)],
                    13, false))
        default:
            list.commands.append(.centerText(rect, command.glyph, 13, ink, false))
            if command == .underline { list.commands.append(.line(cx - 4.5, cy + 6, cx + 4.5, cy + 6, 1, ink)) }
            if command == .strikeThrough { list.commands.append(.line(cx - 5, cy, cx + 5, cy, 1, ink)) }
        }
        var hit = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: command.label,
                parentID: id.components(separatedBy: bubble ? ".bubble." : ".tool.").first.map {
                    $0 + (bubble ? ".bubble" : ".toolbar")
                }, role: .toggleButton, pressed: active))
        switch command {
        case .bold: hit.accessibility.keyShortcuts = "Meta+B Control+B"
        case .italic: hit.accessibility.keyShortcuts = "Meta+I Control+I"
        case .underline: hit.accessibility.keyShortcuts = "Meta+U Control+U"
        case .link: hit.accessibility.keyShortcuts = "Meta+K Control+K"
        default: break
        }
        list.hits.append(hit)
    }
}
