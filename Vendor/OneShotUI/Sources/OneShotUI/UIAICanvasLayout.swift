import CoreText
import Foundation

extension UIAICanvas {
    public struct Layout: Sendable {
        public let bounds, chat, log, input, inputContent, send, suggestion, document, header, documentBody, modes,
            previous, version, next, copy, fileLabel: Rect
        public let narrow: Bool
    }
    public static func measuredHeight(width: Double, viewportWidth: Double? = nil) -> Double {
        width.isFinite && width > 0 && (viewportWidth == nil || viewportWidth!.isFinite && viewportWidth! >= 0)
            ? ((viewportWidth ?? width) < 768 ? 780 : 480) : 0
    }
    public var lineHeight: Double { coarse ? 32 : 19.8 }
    public mutating func prepare(
        id: String = "ai.canvas", in bounds: Rect, viewport: Rect, viewportWidth: Double? = nil, at time: Double,
        available: Bool = true, reducedMotion: Bool = false, coarse: Bool = false, randomSample: () -> Double = { 0.5 }
    ) {
        guard accepts(time), Self.valid(bounds), Self.valid(viewport),
            viewportWidth == nil || viewportWidth!.isFinite && viewportWidth! >= 0
        else { return }
        prefix = id
        lastViewport = viewport
        let visible = available && bounds.clipped(to: viewport).width > 0 && bounds.clipped(to: viewport).height > 0
        advance(at: time, visible: visible, reducedMotion: reducedMotion, coarse: coarse, randomSample: randomSample)
        let mediaWidth = viewportWidth ?? bounds.width
        let narrow = mediaWidth < 768
        let chatWidth = narrow ? bounds.width : min(340, max(260, bounds.width * 0.4))
        let chatHeight = narrow ? min(340, bounds.height) : bounds.height
        let chat = Rect(bounds.x, bounds.y, chatWidth, chatHeight)
        let doc = Rect(
            narrow ? bounds.x : bounds.x + chatWidth, narrow ? bounds.y + chatHeight : bounds.y,
            narrow ? bounds.width : max(0, bounds.width - chatWidth),
            narrow ? max(0, bounds.height - chatHeight) : bounds.height)
        let suggestionHeight = nextSuggestion == nil ? 0.0 : (coarse ? 44.0 : 30.0)
        let inputH = coarse ? 44.0 : 42.0
        let input = Rect(chat.x + 12, chat.y + max(0, chat.height - 12 - inputH), max(0, chat.width - 24), inputH)
        let send = Rect(input.x + max(0, input.width - 36), input.y + (inputH - 32) / 2, min(32, input.width), 32)
        let editor = Rect(input.x + 16, input.y + 4, max(0, send.x - input.x - 24), max(0, input.height - 8))
        let logBottom = input.y - 10 - suggestionHeight - (suggestionHeight > 0 ? 10 : 0)
        let log = Rect(chat.x + 14, chat.y + 12, max(0, chat.width - 28), max(0, logBottom - chat.y - 12))
        let suggestion = Rect(chat.x + 12, input.y - 10 - suggestionHeight, max(0, chat.width - 24), suggestionHeight)
        let head = Rect(doc.x, doc.y, doc.width, min(48, doc.height))
        let body = Rect(doc.x, doc.y + head.height, doc.width, max(0, doc.height - head.height))
        let iconWidth = coarse ? 32.0 : 28.0
        let copy = Rect(
            doc.x + max(0, doc.width - iconWidth - 8), doc.y + (48 - iconWidth) / 2, min(iconWidth, doc.width),
            iconWidth)
        let next = Rect(copy.x - iconWidth - 4, copy.y, iconWidth, iconWidth)
        let version = Rect(next.x - 28, head.y + 14, 28, 20)
        let previous = Rect(version.x - iconWidth, copy.y, iconWidth, iconWidth)
        let filenameWidth =
            mediaWidth >= 640 ? min(max(0, previous.x - doc.x - 178), min(180, Self.textWidth(file, size: 13) + 20)) : 0
        let fileLabel = Rect(doc.x + 12, head.y + 14, filenameWidth, 20)
        let modeX = fileLabel.x + (filenameWidth > 0 ? filenameWidth + 10 : 0)
        let modes = Rect(modeX, head.y + 8, max(0, min(144, previous.x - modeX - 8)), 32)
        layout = .init(
            bounds: bounds, chat: chat, log: log, input: input, inputContent: editor, send: send,
            suggestion: suggestion, document: doc, header: head, documentBody: body, modes: modes, previous: previous,
            version: version, next: next, copy: copy, fileLabel: fileLabel, narrow: narrow)
        prepareLog(width: log.width)
        let maxY = maximumCodeVertical(in: body)
        let maxX = maximumCodeHorizontal(in: body)
        codeVertical = min(maxY, max(0, codeVertical))
        codeHorizontal = min(maxX, max(0, codeHorizontal))
        if logRevision != messageRevision || logWidth != log.width || logCoarse != coarse {
            prepareLog(width: log.width)
        }
        logVertical = min(max(0, logContentHeight - log.height), max(0, logVertical))
        if previewDocumentVersion != current || previewFingerprint != previewTheme.fingerprint {
            previewDocumentVersion = current
            previewFingerprint = previewTheme.fingerprint
            invalidatePreview()
        }
        if view == .preview, !shownCode.isEmpty, cachedPreview == nil {
            cachedPreview = .init(
                generation: previewGeneration, title: "Preview of \(file), version \(current+1)", html: shownCode,
                in: body, theme: previewTheme, allowRemote: allowRemote)
        }
    }
    @discardableResult public mutating func activate(_ value: String, at time: Double) -> Bool {
        guard accepts(time), visible, value.hasPrefix(prefix + ".") else { return false }
        lastTime = time
        switch value {
        case prefix + ".send": return send(draft, at: time)
        case prefix + ".suggestion":
            guard let suggestion = nextSuggestion else { return false }
            return send(suggestion, at: time)
        case prefix + ".mode.code":
            setView(.code, at: time)
            return true
        case prefix + ".mode.preview":
            setView(.preview, at: time)
            return true
        case prefix + ".previous":
            guard current > 0, edit == nil else { return false }
            selectVersion(current - 1, at: time)
            return true
        case prefix + ".next":
            guard current + 1 < versions.count, edit == nil else { return false }
            selectVersion(current + 1, at: time)
            return true
        case prefix + ".copy":
            copySequence &+= 1
            pendingCopy = copySequence
            effects.append(.copy(generation: copySequence, text: shownCode))
            return true
        case prefix + ".input":
            guard canRespond else { return false }
            effects.append(.focus(id: value, selectAll: false))
            return true
        case prefix + ".askLine":
            guard let selectedLine else { return false }
            askLine(selectedLine, at: time)
            return true
        default: break
        }
        if value.hasPrefix(prefix + ".line."), let index = Int(value.dropFirst((prefix + ".line.").count)),
            shownLines.indices.contains(index), edit == nil, canRespond || canExplain
        {
            activeLine = index
            selectedLine = selectedLine == index + 1 ? nil : index + 1
            effects.append(.focus(id: value, selectAll: false))
            changed()
            return true
        }
        if value.hasPrefix(prefix + ".retry."), let number = UInt64(value.dropFirst((prefix + ".retry.").count)) {
            return retry(message: number, at: time)
        }
        if value.hasPrefix(prefix + ".version."), let number = Int(value.dropFirst((prefix + ".version.").count)),
            versions.indices.contains(number), edit == nil
        {
            selectVersion(number, at: time)
            setView(.preview, at: time)
            if let g = layout, g.narrow { effects.append(.reveal(g.document)) }
            return true
        }
        return false
    }
    @discardableResult public mutating func key(
        _ key: String, focused: String?, at time: Double, modifiers: UICompositeModifiers = [], isEditing: Bool = false,
        isComposing: Bool = false
    ) -> Bool {
        guard accepts(time), visible, !isComposing, !modifiers.reservesNavigation else { return false }
        lastTime = time
        if focused == prefix + ".input" {
            if key == .enter { return send(draft, at: time) }
            return false
        }
        guard !isEditing, let focused, focused.hasPrefix(prefix + ".") else { return false }
        if focused.hasPrefix(prefix + ".mode.") {
            let next: View
            switch key {
            case .arrowLeft, .home: next = .code
            case .arrowRight, .end: next = .preview
            case .enter, .space: return activate(focused, at: time)
            default: return false
            }
            setView(next, at: time)
            effects.append(.focus(id: prefix + ".mode." + next.rawValue, selectAll: false))
            return true
        }
        if focused.hasPrefix(prefix + ".line."), edit == nil {
            let next: Int
            switch key {
            case .arrowUp: next = max(0, activeLine - 1)
            case .arrowDown: next = min(shownLines.count - 1, activeLine + 1)
            case .home: next = 0
            case .end: next = max(0, shownLines.count - 1)
            case .enter, .space: return activate(prefix + ".line.\(activeLine)", at: time)
            case .escape:
                guard selectedLine != nil else { return false }
                selectedLine = nil
                changed()
                return true
            default: return false
            }
            activeLine = next
            let y = 12 + Double(next) * lineHeight
            if let body = layout?.documentBody {
                if y < codeVertical {
                    codeVertical = y
                } else if y + lineHeight > codeVertical + body.height {
                    codeVertical = max(0, y + lineHeight - body.height)
                }
                effects.append(.reveal(Rect(body.x, body.y + y - codeVertical, body.width, lineHeight)))
            }
            effects.append(.focus(id: prefix + ".line.\(next)", selectAll: false))
            changed()
            return true
        }
        if key == .enter || key == .space { return activate(focused, at: time) }
        if key == .escape, selectedLine != nil {
            selectedLine = nil
            changed()
            return true
        }
        return false
    }
    @discardableResult public mutating func commitField(_ id: String, at time: Double) -> Bool {
        guard id == prefix + ".input", !composition else { return false }
        return send(draft, at: time)
    }
    public mutating func cancelField(_ id: String, at time: Double) {
        guard accepts(time), id == prefix + ".input" else { return }
        lastTime = time
        composition = false
    }
    @discardableResult public mutating func scroll(
        by dy: Double, horizontal dx: Double, x: Double, y: Double, at time: Double
    ) -> ScrollResult {
        guard accepts(time), visible, dy.isFinite, dx.isFinite, x.isFinite, y.isFinite, let g = layout else {
            return .init(
                consumedVertical: 0, consumedHorizontal: 0, remainderVertical: dy.isFinite ? dy : 0,
                remainderHorizontal: dx.isFinite ? dx : 0)
        }
        lastTime = time
        var usedY = 0.0
        var usedX = 0.0
        if g.documentBody.contains(x, y), view == .code {
            let sy = UIScrollTransfer(delta: dy, offset: codeVertical, maximum: maximumCodeVertical(in: g.documentBody))
            let sx = UIScrollTransfer(
                delta: dx, offset: codeHorizontal, maximum: maximumCodeHorizontal(in: g.documentBody))
            usedY = sy.offset - codeVertical
            usedX = sx.offset - codeHorizontal
            codeVertical = sy.offset
            codeHorizontal = sx.offset
            selectedLine = nil
        } else if g.log.contains(x, y) {
            let s = UIScrollTransfer(delta: dy, offset: logVertical, maximum: max(0, logContentHeight - g.log.height))
            usedY = s.offset - logVertical
            logVertical = s.offset
        }
        if usedY != 0 || usedX != 0 { changed() }
        return .init(
            consumedVertical: usedY, consumedHorizontal: usedX, remainderVertical: dy - usedY,
            remainderHorizontal: dx - usedX)
    }
}

extension UIAICanvas {
    struct LogRow: Sendable {
        let id: UInt64, role: Role, frame: Rect, lines: [String], toolFrame: Rect, retryFrame: Rect, versionFrame: Rect
    }
    static func valid(_ r: Rect) -> Bool {
        [r.x, r.y, r.width, r.height, r.x + r.width, r.y + r.height].allSatisfy(\.isFinite) && r.width >= 0
            && r.height >= 0
    }
    static func textWidth(_ text: String, size: Double = 12, mono: Bool = false) -> Double {
        let runs = [StyledTextRun(text, .text)]
        return ceil(
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(TextTypography.attributed(runs, size: size, mono: mono)), nil, nil, nil
            ))
    }
    static func codeWidth(_ runs: [StyledTextRun]) -> Double {
        ceil(
            CTLineGetTypographicBounds(
                CTLineCreateWithAttributedString(TextTypography.attributed(runs, size: 12, mono: true)), nil, nil, nil))
    }
    static func wrapped(_ text: String, width: Double, size: Double = 13) -> [String] {
        guard width > 0 else { return [] }
        let attributed = TextTypography.attributed([StyledTextRun(text, .text)], size: size, mono: false)
        let typesetter = CTTypesetterCreateWithAttributedString(attributed)
        let source = text as NSString
        if source.length == 0 { return [] }
        var result: [String] = []
        var position = 0
        while position < source.length {
            let count = max(1, CTTypesetterSuggestLineBreak(typesetter, position, width))
            result.append(
                source.substring(with: NSRange(location: position, length: min(source.length - position, count))))
            position += count
        }
        return result
    }
    mutating func prepareLog(width: Double) {
        guard logRevision != messageRevision || logWidth != width || logCoarse != coarse else { return }
        logRevision = messageRevision
        logWidth = width
        logCoarse = coarse
        var y = 0.0
        var rows: [LogRow] = []
        for message in messages {
            let user = message.role == .user
            let maxWidth = max(0, width * (user ? 0.85 : 0.95))
            let textWidth = max(0, maxWidth - (user ? 24 : 0))
            let lines = Self.wrapped(message.shownText, width: textWidth)
            let lineH = 19.5
            let textHeight = Double(lines.count) * lineH
            let toolH = message.tool == nil ? 0.0 : (coarse ? 72.0 : 64.0)
            let failureH = message.failure == nil ? 0.0 : (coarse ? 44.0 : 30.0)
            let bodyHeight = max(message.dots ? 20 : 0, textHeight)
            let height = user ? textHeight + 16 : 20 + toolH + (toolH > 0 ? 8 : 0) + bodyHeight + failureH
            let x = user ? max(0, width - maxWidth) : 0
            let frame = Rect(x, y, maxWidth, max(20, height))
            let toolFrame = Rect(x, y + 20, maxWidth, toolH)
            let retryFrame = Rect(x, y + max(0, height - failureH), min(76, maxWidth), failureH)
            let versionFrame = Rect(x + max(0, maxWidth - 86), y + 20 + max(0, toolH - 28), min(86, maxWidth), 28)
            rows.append(
                .init(
                    id: message.id, role: message.role, frame: frame, lines: lines, toolFrame: toolFrame,
                    retryFrame: retryFrame, versionFrame: versionFrame))
            y += frame.height + 10
        }
        let changedContent = logContentHeight != max(0, y - 10)
        logContentHeight = max(0, y - 10)
        logRows = rows
        if changedContent, let g = layout { logVertical = max(0, logContentHeight - g.log.height) }
    }
    func maximumCodeVertical(in body: Rect) -> Double { max(0, 12 + codeRowsHeight + 48 - body.height) }
    func maximumCodeHorizontal(in body: Rect) -> Double {
        max(0, 56 + (edit == nil ? documentMaxWidths[current] : diffMaxWidth) + 12 - body.width)
    }
    var codeRowsHeight: Double {
        guard let e = edit else { return Double(shownLines.count) * lineHeight }
        let exit = e.phase == .collapse ? min(1, e.elapsed / 0.18) : 0
        return Double(e.rows.count) * lineHeight - Double(e.rows.count - diffKeptIndices.count) * lineHeight * exit
    }
}
