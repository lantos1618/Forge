#if os(macOS)
    import AppKit
    import OneShotUI

    /// AppKit draws native inline attachments; the host supplies resolved theme colors.
    @MainActor private final class MentionsTokenCell: NSTextAttachmentCell {
        let label: String, foreground: NSColor, background: NSColor
        let measuredSize: NSSize
        var scale = 1.0
        init(label: String, foreground: NSColor, background: NSColor) {
            self.label = label
            self.foreground = foreground
            self.background = background
            let size = (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium)])
            measuredSize = NSSize(width: ceil(size.width) + 12, height: 21)
            super.init(textCell: label)
        }
        required init(coder: NSCoder) { fatalError("MentionsTokenCell is constructed from its document") }
        nonisolated override func cellSize() -> NSSize { measuredSize }
        nonisolated override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: -4) }
        override func draw(withFrame frame: NSRect, in controlView: NSView?) {
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            let transform = NSAffineTransform()
            transform.translateX(by: frame.midX, yBy: frame.midY)
            transform.scale(by: scale)
            transform.translateX(by: -frame.midX, yBy: -frame.midY)
            transform.concat()
            background.setFill()
            NSBezierPath(roundedRect: frame, xRadius: 4, yRadius: 4).fill()
            (label as NSString).draw(
                in: frame.insetBy(dx: 6, dy: 1),
                withAttributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: foreground])
        }
    }
    @MainActor private final class MentionsTokenAttachment: NSTextAttachment {
        let token: UIMentionsDocument.Token
        init(token: UIMentionsDocument.Token, foreground: NSColor, background: NSColor) {
            self.token = token
            super.init(data: nil, ofType: nil)
            attachmentCell = MentionsTokenCell(label: token.value, foreground: foreground, background: background)
        }
        required init?(coder: NSCoder) { return nil }
    }

    /// A real multiline NSTextView. Native selection, text services, marked text,
    /// copy, cut, undo and atomic attachment deletion remain AppKit's responsibility.
    /// Foreign paste and drop are always plain text, including RTF/HTML lookalikes.
    @MainActor public final class MentionsTextView: NSTextView {
        public var focusChanged: ((Bool) -> Void)?
        public var compositionChanged: (() -> Void)?
        public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
            compositionChanged?()
        }
        public override func unmarkText() {
            super.unmarkText()
            compositionChanged?()
        }
        public var plainDropCompleted: (() -> Void)?
        public var placeholder = "Write a message…"
        public var placeholderColor = NSColor.placeholderTextColor
        fileprivate var acceptingDocumentInsertion = false
        public override func insertText(_ insertString: Any, replacementRange: NSRange) {
            // Native before-input paths (services, quotation paste, kill-ring yank)
            // cannot import attributed token lookalikes. IME's marked-text protocol
            // remains native; final attributed commits carry their plain string.
            if !acceptingDocumentInsertion, undoManager?.isUndoing != true, undoManager?.isRedoing != true,
                let attributed = insertString as? NSAttributedString
            {
                super.insertText(attributed.string, replacementRange: replacementRange)
            } else {
                super.insertText(insertString, replacementRange: replacementRange)
            }
        }
        public override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted { focusChanged?(true) }
            return accepted
        }
        public override func resignFirstResponder() -> Bool {
            let accepted = super.resignFirstResponder()
            if accepted { focusChanged?(false) }
            return accepted
        }
        public override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            if string.isEmpty {
                let origin = textContainerOrigin
                (placeholder as NSString).draw(
                    in: NSRect(x: origin.x, y: origin.y, width: max(0, bounds.width - origin.x), height: 24),
                    withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 14), .foregroundColor: placeholderColor])
            }
        }
        public override func paste(_ sender: Any?) { insertPlain(from: .general, replacing: selectedRange()) }
        public override func pasteAsPlainText(_ sender: Any?) { paste(sender) }
        public override func pasteAsRichText(_ sender: Any?) { paste(sender) }
        public override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
            insertPlain(from: pboard, replacing: selectedRange())
        }
        public override var readablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
        public override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }
        public var plainTextForRange: ((NSRange) -> String)?
        public override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
            guard type == .string else { return false }
            return pboard.setString(
                plainTextForRange?(selectedRange()) ?? (string as NSString).substring(with: selectedRange()),
                forType: .string)
        }
        @discardableResult private func insertPlain(from pboard: NSPasteboard, replacing range: NSRange) -> Bool {
            guard let text = pboard.string(forType: .string), !text.isEmpty else { return false }
            insertText(text, replacementRange: range)
            return true
        }
        public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            sender.draggingPasteboard.string(forType: .string) == nil ? [] : .copy
        }
        public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            draggingEntered(sender)
        }
        public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            let point = convert(sender.draggingLocation, from: nil)
            let index = characterIndexForInsertion(at: point)
            let accepted = insertPlain(
                from: sender.draggingPasteboard, replacing: NSRange(location: min(index, string.utf16.count), length: 0)
            )
            if accepted { plainDropCompleted?() }
            return accepted
        }
    }

    /// Does not create a window or activate an application. Mount `view` in the
    /// host's existing hierarchy and route typed command callbacks through its model.
    @MainActor public final class NativeMentionsInput: NSObject, NSTextViewDelegate {
        public struct Snapshot: Sendable {
            public let document: UIMentionsDocument, selection: NSRange, caret: Rect, generation: UInt64,
                isComposing: Bool
        }
        public struct Colors {
            public var text: NSColor, placeholder: NSColor, mention: NSColor, mentionBackground: NSColor,
                command: NSColor, commandBackground: NSColor
            public init(
                text: NSColor = .labelColor, placeholder: NSColor = .placeholderTextColor,
                mention: NSColor = .controlAccentColor, mentionBackground: NSColor = .selectedTextBackgroundColor,
                command: NSColor = .systemOrange, commandBackground: NSColor = .quaternaryLabelColor
            ) {
                self.text = text
                self.placeholder = placeholder
                self.mention = mention
                self.mentionBackground = mentionBackground
                self.command = command
                self.commandBackground = commandBackground
            }
        }
        public let view = MentionsTextView(frame: .zero)
        public var changed: ((Snapshot) -> Void)?
        public var focusChanged: ((Bool, UInt64) -> Void)?
        public var command: ((Selector, Bool, Bool, UInt64) -> Bool)?
        public private(set) var generation: UInt64 = 0
        private var document = UIMentionsDocument(), synchronizing = false, colors = Colors(),
            knownTokens: [UInt64: UIMentionsDocument.Token] = [:]
        public var focused: Bool { view.window?.firstResponder === view }
        public init(colors: Colors = Colors()) {
            super.init()
            self.colors = colors
            view.delegate = self
            view.isRichText = true
            view.importsGraphics = false
            view.allowsUndo = true
            view.drawsBackground = false
            view.focusRingType = .none
            view.isHorizontallyResizable = false
            view.isVerticallyResizable = true
            view.autoresizingMask = [.width]
            view.textContainerInset = .zero
            view.textContainer?.lineFragmentPadding = 0
            view.textContainer?.widthTracksTextView = true
            view.font = .systemFont(ofSize: 14)
            view.textColor = colors.text
            view.insertionPointColor = colors.text
            view.isAutomaticQuoteSubstitutionEnabled = false
            view.isAutomaticDashSubstitutionEnabled = false
            view.isAutomaticLinkDetectionEnabled = false
            view.isAutomaticSpellingCorrectionEnabled = false
            view.isAutomaticTextReplacementEnabled = false
            view.isContinuousSpellCheckingEnabled = false
            view.setAccessibilityLabel("Message")
            view.setAccessibilityHelp(
                "Type @ to mention someone or / for a command. Up and Down choose. Enter or Tab inserts. Enter sends; Shift Enter adds a new line."
            )
            view.focusChanged = { [weak self] focused in
                guard let self else { return }
                self.focusChanged?(focused, self.generation)
            }
            view.plainDropCompleted = { [weak self] in self?.publish() }
            view.compositionChanged = { [weak self] in self?.publish() }
            view.plainTextForRange = { [weak self] range in
                guard let self else { return "" }
                let current = self.snapshot().document
                guard current.valid(range) else { return "" }
                var text = (current.text as NSString).substring(with: range)
                for token in current.tokens.reversed()
                where token.location >= range.location && token.location < range.location + range.length {
                    text = (text as NSString).replacingCharacters(
                        in: NSRange(location: token.location - range.location, length: 1), with: token.value)
                }
                return text.replacingOccurrences(of: "\u{00a0}", with: " ")
            }
        }
        private func attributed(_ document: UIMentionsDocument) -> NSAttributedString {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 2
            let result = NSMutableAttributedString(
                string: document.text,
                attributes: [
                    .font: NSFont.systemFont(ofSize: 14), .foregroundColor: colors.text, .paragraphStyle: paragraph,
                ])
            for token in document.tokens {
                let isCommand = token.kind == .command
                let attachment = MentionsTokenAttachment(
                    token: token, foreground: isCommand ? colors.command : colors.mention,
                    background: isCommand ? colors.commandBackground : colors.mentionBackground)
                result.addAttribute(.attachment, value: attachment, range: NSRange(location: token.location, length: 1))
            }
            return result
        }
        /// Selection is restored only for model edits; an echoed native snapshot
        /// leaves the field editor and its IME marked range untouched.
        public func synchronize(
            document: UIMentionsDocument, selection: NSRange, generation: UInt64, placeholder: String,
            colors: Colors? = nil, tokenScales: [UInt64: Double] = [:]
        ) {
            let same = self.document == document && view.string == document.text
            self.generation = generation
            self.document = document
            view.placeholder = placeholder
            for token in document.tokens { knownTokens[token.identity] = token }
            if let colors { self.colors = colors }
            view.textColor = self.colors.text
            view.insertionPointColor = self.colors.text
            view.placeholderColor = self.colors.placeholder
            guard !view.hasMarkedText() else {
                view.needsDisplay = true
                return
            }
            if !same {
                synchronizing = true
                // insertText provides AppKit undo for token insertion/send, unlike
                // assigning string or replacing the storage outside the editor.
                view.acceptingDocumentInsertion = true
                view.insertText(
                    attributed(document), replacementRange: NSRange(location: 0, length: view.string.utf16.count))
                view.acceptingDocumentInsertion = false
                if document.valid(selection) { view.setSelectedRange(selection) }
                synchronizing = false
            } else if colors != nil {
                synchronizing = true
                let selected = view.selectedRange()
                view.textStorage?.setAttributedString(attributed(document))
                view.setSelectedRange(selected)
                synchronizing = false
            }
            view.typingAttributes = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: self.colors.text]
            view.textStorage?.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.string.utf16.count))
            { value, _, _ in
                if let attachment = value as? MentionsTokenAttachment,
                    let cell = attachment.attachmentCell as? MentionsTokenCell
                {
                    cell.scale = tokenScales[attachment.token.identity] ?? 1
                }
            }
            view.needsDisplay = true
        }
        public func place(in frame: Rect, hidden: Bool) {
            view.frame = NSRect(x: frame.x, y: frame.y, width: frame.width, height: frame.height)
            view.isHidden = hidden
        }
        public func focus() { if !view.isHidden { view.window?.makeFirstResponder(view) } }
        public func snapshot() -> Snapshot {
            var locations: [UIMentionsDocument.TokenLocation] = []
            view.textStorage?.enumerateAttribute(.attachment, in: NSRange(location: 0, length: view.string.utf16.count))
            { value, range, _ in
                if let attachment = value as? MentionsTokenAttachment {
                    locations.append(.init(identity: attachment.token.identity, location: range.location))
                }
            }
            let current = document.reconciling(
                text: view.string, tokenLocations: locations, knownTokens: Array(knownTokens.values))
            return Snapshot(
                document: current, selection: view.selectedRange(), caret: caretRect(), generation: generation,
                isComposing: view.hasMarkedText())
        }
        /// Local text-view coordinates, derived solely from the text layout manager.
        /// This needs no screen, cursor, firstRect screen conversion or ordered window.
        public func caretRect() -> Rect {
            guard let manager = view.layoutManager, let container = view.textContainer else { return Rect(0, 0, 1, 22) }
            manager.ensureLayout(for: container)
            let offset = min(view.selectedRange().location, view.string.utf16.count)
            let origin = view.textContainerOrigin
            if offset == view.string.utf16.count, manager.extraLineFragmentTextContainer === container {
                let rect = manager.extraLineFragmentRect
                return Rect(origin.x + rect.minX, origin.y + rect.minY, 1, max(22, rect.height))
            }
            guard manager.numberOfGlyphs > 0 else { return Rect(origin.x, origin.y, 1, 22) }
            let glyph = manager.glyphIndexForCharacter(at: min(offset, max(0, view.string.utf16.count - 1)))
            let line = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let point = manager.location(forGlyphAt: glyph)
            var x = line.minX + point.x
            if offset == view.string.utf16.count {
                x = manager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).maxX
            }
            return Rect(origin.x + x, origin.y + line.minY, 1, max(22, line.height))
        }
        private func publish() {
            guard !synchronizing else { return }
            let value = snapshot()
            document = value.document
            view.needsDisplay = true
            changed?(value)
        }
        public func textDidChange(_ notification: Notification) { publish() }
        public func textViewDidChangeSelection(_ notification: Notification) { publish() }
        public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            command?(
                selector, NSApp.currentEvent?.modifierFlags.contains(.shift) == true, view.hasMarkedText(), generation)
                ?? false
        }
    }
#endif
