#if os(macOS)
    import AppKit
    import OneShotUI

    extension NSAttributedString.Key {
        fileprivate static let richTextBlock = Self("OneShotUI.RichText.block")
        fileprivate static let richTextCode = Self("OneShotUI.RichText.code")
        fileprivate static let richTextBold = Self("OneShotUI.RichText.bold")
        fileprivate static let richTextItalic = Self("OneShotUI.RichText.italic")
        fileprivate static let richTextUnderline = Self("OneShotUI.RichText.underline")
    }

    @MainActor private final class RichTextScrollView: NSScrollView {
        // The source editor grows with its contents; wheel scrolling belongs to the
        // containing document rather than a second scrolling viewport.
        override func scrollWheel(with event: NSEvent) { nextResponder?.scrollWheel(with: event) }
    }

    /// Native rich text with an explicit foreign-data boundary. No HTML importer,
    /// attachment import, window construction or global event monitor is involved.
    @MainActor public final class UIRichTextTextView: NSTextView {
        fileprivate var foreign: ((String?, String?, NSRange, Bool) -> Bool)?
        fileprivate var shortcut: ((String) -> Bool)?, space: (() -> Bool)?
        fileprivate var focusChange: ((Bool) -> Void)?, compositionChange: (() -> Void)?
        fileprivate var internallyDropping = false
        fileprivate var trustedInsertion = false
        public var placeholder = "", placeholderColor = NSColor.placeholderTextColor
        fileprivate var quoteBackground = NSColor.quaternaryLabelColor
        public override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted { focusChange?(true) }
            return accepted
        }
        public override func resignFirstResponder() -> Bool {
            let accepted = super.resignFirstResponder()
            if accepted { focusChange?(false) }
            return accepted
        }
        public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            compositionChange?()
        }
        public override func unmarkText() {
            super.unmarkText()
            compositionChange?()
        }
        public override func insertText(_ insertString: Any, replacementRange: NSRange) {
            if trustedInsertion || internallyDropping {
                super.insertText(insertString, replacementRange: replacementRange)
                return
            }
            if let attributed = insertString as? NSAttributedString {
                let text = NSMutableString(string: attributed.string)
                var attachments: [NSRange] = []
                attributed.enumerateAttribute(.attachment, in: NSRange(location: 0, length: attributed.length)) {
                    value, range, _ in if value != nil { attachments.append(range) }
                }
                for range in attachments.reversed() { text.deleteCharacters(in: range) }
                super.insertText(text as String, replacementRange: replacementRange)
            } else {
                super.insertText(insertString, replacementRange: replacementRange)
            }
        }
        public override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            if string.isEmpty, !placeholder.isEmpty {
                (placeholder as NSString).draw(
                    in: NSRect(
                        x: textContainerOrigin.x, y: textContainerOrigin.y, width: max(0, bounds.width - 32), height: 44
                    ), withAttributes: [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: placeholderColor])
            }
        }
        public override func drawBackground(in rect: NSRect) {
            super.drawBackground(in: rect)
            guard let storage = textStorage, let manager = layoutManager, let container = textContainer else { return }
            let text = storage.string as NSString
            var at = 0
            var counters: [String: Int] = [:]
            var items: Set<String> = []
            while at < text.length {
                let paragraph = text.paragraphRange(for: NSRange(location: at, length: 0))
                let attrs = storage.attributes(at: at, effectiveRange: nil)
                let block = UIRichTextAttributedDocument.block(from: attrs) ?? .init()
                let glyphs = manager.glyphRange(forCharacterRange: paragraph, actualCharacterRange: nil)
                let bounds = manager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(
                    dx: textContainerOrigin.x, dy: textContainerOrigin.y)
                if block.isQuoted {
                    quoteBackground.setFill()
                    NSBezierPath(
                        roundedRect: NSRect(
                            x: 4, y: bounds.minY - 5, width: max(0, self.bounds.width - 8), height: bounds.height + 10),
                        xRadius: 6, yRadius: 6
                    ).fill()
                }
                if let list = block.containers.last(where: { $0.kind == .ul || $0.kind == .ol }),
                    let item = block.containers.last(where: { $0.kind == .li }), items.insert(item.id).inserted
                {
                    counters[list.id, default: 0] += 1
                    let marker = list.kind == .ol ? "\(counters[list.id,default:0])." : "•"
                    let indent = Double(max(0, block.listDepth - 1)) * 20 + (block.isQuoted ? 12 : 0)
                    (marker as NSString).draw(
                        at: NSPoint(x: textContainerOrigin.x + 2 + indent, y: bounds.minY),
                        withAttributes: [
                            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: textColor ?? NSColor.labelColor,
                        ])
                }
                at = paragraph.location + paragraph.length
            }
        }
        public override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if handleShortcut(event) { return true }
            return super.performKeyEquivalent(with: event)
        }
        private func handleShortcut(_ event: NSEvent) -> Bool {
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard !hasMarkedText(), !flags.contains(.shift), !flags.contains(.option),
                flags.contains(.command) || flags.contains(.control),
                let key = event.charactersIgnoringModifiers?.lowercased(), UIRichTextEditor.Command.shortcut(key) != nil
            else { return false }
            return shortcut?(key) ?? false
        }
        public override func keyDown(with event: NSEvent) {
            if handleShortcut(event) { return }
            if !hasMarkedText(), event.characters == " ",
                event.modifierFlags.intersection([.command, .control, .option]).isEmpty, space?() == true
            {
                return
            }
            super.keyDown(with: event)
        }
        public override func paste(_ sender: Any?) {
            _ = foreign?(NSPasteboard.general.string(forType: .string), nil, selectedRange(), false)
        }
        public override func pasteAsPlainText(_ sender: Any?) { paste(sender) }
        public override func pasteAsRichText(_ sender: Any?) { paste(sender) }
        public override func readSelection(from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
            if internallyDropping { return super.readSelection(from: pasteboard, type: type) }
            return foreign?(pasteboard.string(forType: .string), nil, selectedRange(), false) ?? false
        }
        public override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
        public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            if sender.draggingSource as AnyObject? === self { return super.draggingEntered(sender) }
            return sender.draggingPasteboard.availableType(from: [.html, .string]) == nil ? [] : .copy
        }
        public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            draggingEntered(sender)
        }
        public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            if sender.draggingSource as AnyObject? === self {
                internallyDropping = true
                defer { internallyDropping = false }
                return super.performDragOperation(sender)
            }
            let point = convert(sender.draggingLocation, from: nil)
            let offset = min(string.utf16.count, characterIndexForInsertion(at: point))
            let pasteboard = sender.draggingPasteboard
            return foreign?(
                pasteboard.string(forType: .string), pasteboard.string(forType: .html),
                NSRange(location: offset, length: 0), true) ?? false
        }
    }

    /// Mount `view` inside an existing host. The host owns placement, lifetime,
    /// render invalidation and debounce delivery; the adapter owns NSTextStorage,
    /// first-responder selection, IME and the native undo stack.
    @MainActor public final class UIRichTextNativeEditor: NSObject, NSTextViewDelegate {
        public struct Colors {
            public var text, muted, accent, codeBackground: NSColor
            public init(
                text: NSColor = .labelColor, muted: NSColor = .secondaryLabelColor,
                accent: NSColor = .controlAccentColor, codeBackground: NSColor = .quaternaryLabelColor
            ) {
                self.text = text
                self.muted = muted
                self.accent = accent
                self.codeBackground = codeBackground
            }
        }
        public struct Snapshot: Sendable {
            public let document: UIRichTextDocument, selection: UIRichTextRange, isComposing: Bool,
                typingMarks: UIRichTextMarks
            public let linkDraft: String?
            /// Local text-view coordinates. Add the placed editor origin and subtract
            /// scroll offset before passing to the portable wrapper's selectionRect.
            public let selectionRect: Rect
        }
        public let view: NSScrollView, textView: UIRichTextTextView
        public private(set) var model: UIRichTextEditor
        public var changed: ((Snapshot) -> Void)?, selectionChanged: ((Snapshot) -> Void)?,
            focusChanged: ((Bool) -> Void)?
        public var command: ((Selector, Bool, Bool) -> Bool)?
        public var now: () -> Double = { ProcessInfo.processInfo.systemUptime }
        private var quiet = false, colors: Colors
        public var focused: Bool { textView.window?.firstResponder === textView }
        public var isComposing: Bool { textView.hasMarkedText() }
        public init(model: UIRichTextEditor = .init(), colors: Colors = .init(), id: String = "forms.richtext.body") {
            self.model = model
            self.colors = colors
            view = RichTextScrollView(frame: .zero)
            textView = UIRichTextTextView(frame: .zero)
            super.init()
            view.drawsBackground = false
            view.borderType = .noBorder
            view.hasVerticalScroller = false
            view.hasHorizontalScroller = false
            view.documentView = textView
            textView.delegate = self
            textView.isRichText = true
            textView.importsGraphics = false
            textView.allowsImageEditing = false
            textView.allowsUndo = true
            textView.drawsBackground = false
            textView.focusRingType = .none
            textView.isHorizontallyResizable = false
            textView.isVerticallyResizable = true
            textView.autoresizingMask = [.width]
            textView.textContainerInset = NSSize(width: 16, height: 16)
            textView.textContainer?.lineFragmentPadding = 0
            textView.textContainer?.widthTracksTextView = true
            textView.minSize = NSSize(width: 0, height: 200)
            textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isContinuousSpellCheckingEnabled = false
            textView.isAutomaticSpellingCorrectionEnabled = false
            textView.isAutomaticLinkDetectionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.setAccessibilityIdentifier(id)
            textView.identifier = NSUserInterfaceItemIdentifier(id)
            textView.setAccessibilityLabel(model.accessibilityLabel)
            textView.setAccessibilityHelp(model.placeholder)
            textView.focusChange = { [weak self] value in
                guard let self else { return }
                self.model.focus(value)
                if !self.quiet { self.focusChanged?(value) }
            }
            textView.compositionChange = { [weak self] in self?.publish(edit: true) }
            textView.shortcut = { [weak self] key in
                guard let command = UIRichTextEditor.Command.shortcut(key) else { return false }
                return self?.perform(command) ?? false
            }
            textView.space = { [weak self] in self?.markdownSpace() ?? false }
            textView.foreign = { [weak self] text, html, range, drop in
                self?.insertForeign(plainText: text, html: html, range: range, isDrop: drop) ?? false
            }
            synchronize(model: model)
        }
        private func font(_ marks: UIRichTextMarks, block: UIRichTextBlock) -> NSFont {
            let kind = block.paragraphStyle
            let size = kind == .h2 ? 22.0 : (kind == .h3 ? 16.0 : (marks.code ? 12.0 : 14.0))
            let base =
                marks.code
                ? NSFont.monospacedSystemFont(ofSize: size, weight: marks.bold ? .bold : .regular)
                : NSFont.systemFont(
                    ofSize: size, weight: marks.bold || kind == .h2 || kind == .h3 ? .semibold : .regular)
            return marks.italic || block.isQuoted
                ? NSFontManager.shared.convert(base, toHaveTrait: .italicFontMask) : base
        }
        private func attributes(_ marks: UIRichTextMarks, block: UIRichTextBlock) -> [NSAttributedString.Key: Any] {
            let kind = block.paragraphStyle
            let paragraph = NSMutableParagraphStyle()
            let size = kind == .h2 ? 22.0 : (kind == .h3 ? 16.0 : 14.0)
            paragraph.minimumLineHeight = ceil(size * 1.7)
            paragraph.maximumLineHeight = ceil(size * 1.7)
            paragraph.paragraphSpacing = kind == .h2 ? 8 : (kind == .h3 ? 6 : 10)
            let indent = Double(block.listDepth) * 20 + (block.isQuoted ? 12 : 0)
            paragraph.headIndent = indent
            paragraph.firstLineHeadIndent = indent
            paragraph.textLists = block.containers.compactMap { value in
                guard value.kind == .ul || value.kind == .ol else { return nil }
                return NSTextList(markerFormat: value.kind == .ul ? .disc : .decimal, options: 0)
            }
            if block.isQuoted {
                paragraph.tailIndent = -12
                paragraph.paragraphSpacingBefore = 8
                paragraph.paragraphSpacing = 18
            }
            var result = UIRichTextAttributedDocument.attributes(for: block, marks: marks)
            result.merge([
                .font: font(marks, block: block), .foregroundColor: block.isQuoted ? colors.muted : colors.text,
                .paragraphStyle: paragraph, .richTextBlock: kind.rawValue, .richTextCode: marks.code,
                .richTextBold: marks.bold, .richTextItalic: marks.italic, .richTextUnderline: marks.underline,
            ]) { _, new in new }
            if marks.underline { result[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            if marks.strike { result[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if marks.code { result[.backgroundColor] = colors.codeBackground }
            if let href = UIRichTextHTML.safeHref(marks.href) {
                result[.link] = href
                result[.foregroundColor] = colors.accent
                result[.underlineStyle] = NSUnderlineStyle.single.rawValue
            }
            return result
        }
        private func attributed(_ document: UIRichTextDocument) -> NSAttributedString {
            let result = NSMutableAttributedString(string: "")
            for (index, block) in document.blocks.enumerated() {
                let start = result.length
                for run in block.runs {
                    result.append(NSAttributedString(string: run.text, attributes: attributes(run.marks, block: block)))
                }
                if index < document.blocks.count - 1 {
                    result.append(
                        NSAttributedString(
                            string: "\n", attributes: attributes(block.runs.last?.marks ?? .init(), block: block)))
                }
                if let list = block.containers.last(where: { $0.kind == .ul || $0.kind == .ol }),
                    index < document.blocks.count - 1, document.blocks[index + 1].containers.contains(list),
                    result.length > start,
                    let paragraph = result.attribute(.paragraphStyle, at: start, effectiveRange: nil)
                        as? NSParagraphStyle, let next = paragraph.mutableCopy() as? NSMutableParagraphStyle
                {
                    next.paragraphSpacing = 0
                    result.addAttribute(
                        .paragraphStyle, value: next, range: NSRange(location: start, length: result.length - start))
                }
            }
            return result
        }
        /// Model echoes do not rewrite native storage or move the live range. Theme
        /// changes can restyle storage while preserving selection and native undo.
        public func synchronize(model: UIRichTextEditor, colors: Colors? = nil) {
            guard !isComposing else { return }
            let changed =
                self.model.document.blocks != model.document.blocks || textView.string != model.document.plainText
            self.model = model
            if let colors { self.colors = colors }
            quiet = true
            defer { quiet = false }
            if changed || colors != nil {
                textView.textStorage?.setAttributedString(attributed(model.document))
                textView.setSelectedRange(model.selection.clamped(in: textView.string).nsRange)
            }
            textView.placeholder = model.document.isEmpty ? model.placeholder : ""
            textView.placeholderColor = self.colors.muted
            textView.insertionPointColor = self.colors.text
            textView.quoteBackground = self.colors.codeBackground
            updateTypingAttributes()
            textView.needsDisplay = true
        }
        public func place(in frame: Rect, hidden: Bool) {
            guard [frame.x, frame.y, frame.width, frame.height].allSatisfy(\.isFinite) else { return }
            view.frame = NSRect(x: frame.x, y: frame.y, width: max(0, frame.width), height: max(0, frame.height))
            view.isHidden = hidden
            textView.minSize = NSSize(width: 0, height: max(200, frame.height))
            textView.frame.size = NSSize(width: view.contentSize.width, height: max(200, frame.height))
        }
        public func focus() {
            guard !view.isHidden else { return }
            _ = textView.window?.makeFirstResponder(textView)
            if !isComposing { textView.setSelectedRange(model.savedSelection.clamped(in: textView.string).nsRange) }
        }
        public func remove() {
            publish(edit: true)
            model.unmount()
            textView.delegate = nil
            textView.focusChange = nil
            textView.compositionChange = nil
            view.removeFromSuperview()
        }
        public func snapshot() -> Snapshot {
            let storage = textView.textStorage ?? NSTextStorage()
            let document = UIRichTextAttributedDocument.document(
                from: storage, typingAttributes: textView.typingAttributes)
            let typing = textView.typingAttributes
            let typingFont = typing[.font] as? NSFont
            let typingTraits = typingFont.map { NSFontManager.shared.traits(of: $0) } ?? []
            let typingKind = typing[.richTextBlock] as? String
            let typingMarks = UIRichTextMarks(
                bold: typing[.richTextBold] as? Bool
                    ?? (typingTraits.contains(.boldFontMask) && typingKind != "h2" && typingKind != "h3"),
                italic: typing[.richTextItalic] as? Bool
                    ?? (typingTraits.contains(.italicFontMask) && typingKind != "blockquote"),
                underline: typing[.richTextUnderline] as? Bool
                    ?? ((typing[.underlineStyle] as? Int ?? 0) > 0 && typing[.link] == nil),
                strike: (typing[.strikethroughStyle] as? Int ?? 0) > 0, code: typing[.richTextCode] as? Bool ?? false,
                href: typing[.link] as? String)
            return .init(
                document: document,
                selection: UIRichTextRange(textView.selectedRange().location, textView.selectedRange().length).clamped(
                    in: storage.string), isComposing: isComposing, typingMarks: typingMarks, linkDraft: model.linkDraft,
                selectionRect: selectionRect())
        }
        /// Pure text layout coordinates; this never converts through a screen rect.
        public func selectionRect() -> Rect {
            guard let manager = textView.layoutManager, let container = textView.textContainer else {
                return Rect(16, 16, 1, 24)
            }
            manager.ensureLayout(for: container)
            let range = textView.selectedRange()
            let origin = textView.textContainerOrigin
            if range.length > 0 {
                let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
                let r = manager.boundingRect(forGlyphRange: glyphs, in: container)
                return Rect(origin.x + r.minX, origin.y + r.minY, r.width, max(24, r.height))
            }
            if range.location >= textView.string.utf16.count, manager.extraLineFragmentTextContainer === container {
                let r = manager.extraLineFragmentRect
                return Rect(origin.x + r.minX, origin.y + r.minY, 1, max(24, r.height))
            }
            guard manager.numberOfGlyphs > 0 else { return Rect(origin.x, origin.y, 1, 24) }
            let glyph = manager.glyphIndexForCharacter(at: min(range.location, max(0, textView.string.utf16.count - 1)))
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let point = manager.location(forGlyphAt: glyph)
            let x =
                range.location >= textView.string.utf16.count
                ? manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).maxX
                : line.minX + point.x
            return Rect(origin.x + x, origin.y + line.minY, 1, max(24, line.height))
        }
        private func updateTypingAttributes() {
            let ranges = model.document.blockRanges()
            let index = ranges.lastIndex(where: { $0.location <= model.selection.location }) ?? 0
            textView.typingAttributes = attributes(model.typingMarks, block: model.document.blocks[index])
        }
        private func capture() {
            let current = snapshot()
            model.acceptNative(
                document: current.document, selection: current.selection, composing: current.isComposing,
                typingMarks: current.typingMarks, at: now())
        }
        private func publish(edit: Bool) {
            guard !quiet else { return }
            capture()
            textView.placeholder = model.document.isEmpty ? model.placeholder : ""
            textView.needsDisplay = true
            let current = snapshot()
            if edit { changed?(current) } else { selectionChanged?(current) }
        }
        private func applyModelEdit(_ edit: (inout UIRichTextEditor, Double) -> Bool) -> Bool {
            guard !isComposing else { return false }
            capture()
            var candidate = model
            guard edit(&candidate, now()) else { return false }
            let replacement = attributed(candidate.document)
            let changed = candidate.document != model.document
            quiet = true
            if changed {
                textView.breakUndoCoalescing()
                textView.trustedInsertion = true
                textView.insertText(
                    replacement, replacementRange: NSRange(location: 0, length: textView.string.utf16.count))
                textView.trustedInsertion = false
                textView.breakUndoCoalescing()
            }
            model = candidate
            textView.setSelectedRange(model.selection.clamped(in: textView.string).nsRange)
            updateTypingAttributes()
            quiet = false
            textView.needsDisplay = true
            self.changed?(snapshot())
            return true
        }
        @discardableResult public func perform(_ command: UIRichTextEditor.Command) -> Bool {
            applyModelEdit { $0.perform(command, at: $1) }
        }
        @discardableResult public func applyLink(_ value: String) -> Bool {
            applyModelEdit { $0.applyLink(value, at: $1) }
        }
        public func cancelLink(restoringFocus: Bool = true) {
            model.cancelLink()
            textView.setSelectedRange(model.selection.clamped(in: textView.string).nsRange)
            if restoringFocus { focus() }
        }
        private func markdownSpace() -> Bool { applyModelEdit { $0.markdownSpace(at: $1) } }
        @discardableResult public func insertForeign(plainText: String?, html: String?, range: NSRange, isDrop: Bool)
            -> Bool
        {
            applyModelEdit {
                $0.insertForeign(
                    plainText: plainText, html: html, isDrop: isDrop, at: .init(range.location, range.length), time: $1)
            }
        }
        public func textDidChange(_ notification: Notification) { publish(edit: true) }
        public func textViewDidChangeSelection(_ notification: Notification) { publish(edit: false) }
        public func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool { true }
        public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            if command?(selector, NSApp.currentEvent?.modifierFlags.contains(.shift) == true, isComposing) == true {
                return true
            }
            if selector == #selector(NSTextView.insertNewline(_:)), !isComposing {
                return applyModelEdit { $0.insertParagraph(at: $1) }
            }
            return false
        }
    }
#endif
