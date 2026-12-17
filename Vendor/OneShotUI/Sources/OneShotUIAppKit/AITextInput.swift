import AppKit
import OneShotUI
import UniformTypeIdentifiers

/// Plain native editing for Metal AI surfaces. File import and wheel remainders
/// are host callbacks; constructing the client never requests microphone access.
@MainActor public final class UIAITextInput: NSObject, NSTextViewDelegate {
    private final class Clip: NSView { override var isFlipped: Bool { true } }
    private final class Scroll: NSScrollView {
        var wheel: ((NSEvent) -> Void)?
        override func scrollWheel(with event: NSEvent) {
            if let wheel { wheel(event) } else { super.scrollWheel(with: event) }
        }
    }
    private final class Editor: NSTextView {
        var focusChange: ((Bool) -> Void)?, markedChange: (() -> Void)?, importFiles: ((NSPasteboard) -> Bool)?
        var placeholder = "", placeholderInk = NSColor.secondaryLabelColor, multiline = true
        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { focusChange?(true) }
            return ok
        }
        override func resignFirstResponder() -> Bool {
            let ok = super.resignFirstResponder()
            if ok { focusChange?(false) }
            return ok
        }
        override func setMarkedText(_ value: Any, selectedRange: NSRange, replacementRange: NSRange) {
            super.setMarkedText(value, selectedRange: selectedRange, replacementRange: replacementRange)
            markedChange?()
        }
        override func unmarkText() {
            super.unmarkText()
            markedChange?()
        }
        override func paste(_ sender: Any?) {
            guard isEditable else { return }
            if importFiles?(NSPasteboard.general) == true { return }
            guard let value = NSPasteboard.general.string(forType: .string) else { return }
            insertText(
                multiline
                    ? value : value.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " "),
                replacementRange: selectedRange())
        }
        override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard isEditable else { return [] }
            if sender.draggingPasteboard.types?.contains(where: {
                [NSPasteboard.PasteboardType.fileURL, .png, .tiff].contains($0)
            }) == true {
                return .copy
            }
            return super.draggingEntered(sender)
        }
        override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            guard isEditable else { return false }
            if importFiles?(sender.draggingPasteboard) == true { return true }
            return super.performDragOperation(sender)
        }
        override func insertNewline(_ sender: Any?) { if multiline { super.insertNewline(sender) } }
        override func insertLineBreak(_ sender: Any?) { if multiline { super.insertLineBreak(sender) } }
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard string.isEmpty, !placeholder.isEmpty else { return }
            NSAttributedString(
                string: placeholder,
                attributes: [.font: font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: placeholderInk]
            ).draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: max(21, bounds.height)))
        }
    }
    public var view: NSView { clip }
    public var text: String { editor.string }
    public var selection: NSRange { editor.selectedRange() }
    public var isComposing: Bool { editor.hasMarkedText() }
    public var focused: Bool { clip.window?.firstResponder === editor }
    public var changed: (() -> Void)?, selectionChanged: (() -> Void)?, focusChanged: ((Bool) -> Void)?,
        command: ((Selector) -> Bool)?
    public var files: (([UIAIFilePart]) -> Void)?, wheelRemainder: ((Double, Double) -> Void)?
    private let clip = Clip(), scroll = Scroll(), editor = Editor()
    private var quiet = 0, removed = false, multiline: Bool, lastSelection = NSRange(location: 0, length: 0)
    private var temporaryFiles: [URL] = [], fontSize = 13.0, ink: Ink?, placeholderInk: Ink?
    public init(id: String, label: String, multiline: Bool = true, text: String = "") {
        self.multiline = multiline
        super.init()
        clip.wantsLayer = true
        clip.layer?.masksToBounds = true
        clip.isHidden = true
        clip.addSubview(scroll)
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = multiline
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.documentView = editor
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.multiline = multiline
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.font = .systemFont(ofSize: 13)
        editor.string = text
        lastSelection = NSRange(location: text.utf16.count, length: 0)
        normalize()
        editor.identifier = NSUserInterfaceItemIdentifier(id)
        editor.setAccessibilityIdentifier(id)
        editor.setAccessibilityLabel(label)
        editor.delegate = self
        editor.focusChange = { [weak self] on in
            guard let self, self.quiet == 0, !self.removed else { return }
            self.focusChanged?(on)
        }
        editor.markedChange = { [weak self] in self?.notifyChange() }
        editor.importFiles = { [weak self] in self?.importFiles(from: $0) ?? false }
        scroll.wheel = { [weak self] in self?.scrollWheel($0) }
    }
    public func synchronize(_ value: String, selection: NSRange? = nil, placeholder: String = "") {
        guard !removed else { return }
        editor.placeholder = placeholder
        editor.needsDisplay = true
        guard !isComposing else { return }
        quiet += 1
        defer { quiet -= 1 }
        if !editor.string.utf16.elementsEqual(value.utf16) {
            editor.string = value
            normalize()
        }
        let range = selection ?? (focused ? editor.selectedRange() : lastSelection)
        let count = value.utf16.count
        let start = min(count, max(0, range.location == NSNotFound ? count : range.location))
        lastSelection = NSRange(location: start, length: min(max(0, range.length), count - start))
        if editor.selectedRange() != lastSelection { editor.setSelectedRange(lastSelection) }
        resizeDocument()
    }
    public func place(
        in rect: Rect, viewport: Rect, font: Double = 13, ink: Ink, placeholderInk: Ink, opacity: Double = 1,
        hidden: Bool = false, enabled: Bool = true, editable: Bool = true
    ) {
        guard !removed,
            [
                rect.x, rect.y, rect.width, rect.height, viewport.x, viewport.y, viewport.width, viewport.height, font,
                opacity,
            ].allSatisfy(\.isFinite), rect.width >= 0, rect.height >= 0, font > 0
        else { return }
        let visible = rect.clipped(to: viewport)
        let hide = hidden || visible.width <= 0 || visible.height <= 0
        if hide, focused {
            guard clip.window?.makeFirstResponder(clip.superview) == true else { return }
            notifyChange()
        }
        clip.isHidden = hide
        clip.alphaValue = min(1, max(0, opacity))
        clip.frame = NSRect(x: visible.x, y: visible.y, width: max(0, visible.width), height: max(0, visible.height))
        scroll.frame = NSRect(x: rect.x - visible.x, y: rect.y - visible.y, width: rect.width, height: rect.height)
        editor.isEditable = enabled && editable
        editor.isSelectable = enabled
        editor.setAccessibilityEnabled(enabled)
        if fontSize != font {
            fontSize = font
            editor.font = .systemFont(ofSize: font)
            normalize()
        }
        if self.ink != ink {
            self.ink = ink
            let color = Self.color(ink)
            editor.textColor = color
            editor.insertionPointColor = color
        }
        if self.placeholderInk != placeholderInk {
            self.placeholderInk = placeholderInk
            editor.placeholderInk = Self.color(placeholderInk)
        }
        resizeDocument()
    }
    private static func color(_ ink: Ink) -> NSColor {
        NSColor(
            calibratedRed: min(1, max(0, ink.r)), green: min(1, max(0, ink.g)), blue: min(1, max(0, ink.b)),
            alpha: min(1, max(0, ink.a)))
    }
    private func normalize() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.minimumLineHeight = fontSize * 1.5
        paragraph.maximumLineHeight = fontSize * 1.5
        var attrs = editor.typingAttributes
        attrs[.font] = editor.font
        attrs[.paragraphStyle] = paragraph
        editor.typingAttributes = attrs
        if let storage = editor.textStorage, storage.length > 0 {
            storage.addAttributes(
                [.font: editor.font ?? .systemFont(ofSize: fontSize), .paragraphStyle: paragraph],
                range: NSRange(location: 0, length: storage.length))
        }
    }
    private func resizeDocument() {
        guard let container = editor.textContainer, let manager = editor.layoutManager else { return }
        let width = max(0, scroll.contentSize.width)
        guard width > 0 else { return }
        if editor.frame.width != width {
            editor.setFrameSize(NSSize(width: width, height: max(scroll.contentSize.height, editor.frame.height)))
        }
        manager.ensureLayout(for: container)
        let height = max(scroll.contentSize.height, manager.usedRect(for: container).height)
        if editor.frame.height != height { editor.setFrameSize(NSSize(width: width, height: height)) }
    }
    private func notifyChange() {
        guard !removed, quiet == 0 else { return }
        lastSelection = editor.selectedRange()
        resizeDocument()
        changed?()
    }
    public func textDidChange(_ notification: Notification) {
        guard !removed, quiet == 0 else { return }
        normalize()
        notifyChange()
    }
    public func textViewDidChangeSelection(_ notification: Notification) {
        lastSelection = editor.selectedRange()
        guard !removed, quiet == 0 else { return }
        selectionChanged?()
    }
    public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !removed else { return false }
        return command?(selector) ?? false
    }
    @discardableResult public func focus() -> Bool {
        guard !removed, !clip.isHidden, editor.isSelectable, let window = clip.window else { return false }
        if focused { return true }
        let ok = window.makeFirstResponder(editor)
        if ok, !isComposing { editor.setSelectedRange(lastSelection) }
        return ok && focused
    }
    public func capture() { notifyChange() }
    private func scrollWheel(_ event: NSEvent) {
        let factor = event.hasPreciseScrollingDeltas ? 1.0 : 20.0
        let dx = -Double(event.scrollingDeltaX) * factor
        let dy = -Double(event.scrollingDeltaY) * factor
        resizeDocument()
        let before = Double(scroll.contentView.bounds.origin.y)
        let maximum = multiline ? max(0, Double(editor.frame.height - scroll.contentSize.height)) : 0
        let next = min(maximum, max(0, before + dy))
        let consumed = next - before
        if consumed != 0 {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: next))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        if dy - consumed != 0 || dx != 0 { wheelRemainder?(dy - consumed, dx) }
    }
    /// Called only for an actual native paste/drop. Portable checks never read
    /// a system pasteboard or create native text clients.
    public func importFiles(from pasteboard: NSPasteboard) -> Bool {
        guard !removed, editor.isEditable, let files else { return false }
        let urls =
            (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if !urls.isEmpty {
            let values = urls.map { url -> UIAIFilePart in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize)
                return .init(
                    name: url.lastPathComponent,
                    mediaType: UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
                        ?? "application/octet-stream", url: url.absoluteString, size: size)
            }
            files(values)
            return true
        }
        for (type, extensionName, mime) in [
            (NSPasteboard.PasteboardType.png, "png", "image/png"), (.tiff, "tiff", "image/tiff"),
        ] {
            guard let data = pasteboard.data(forType: type) else { continue }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(
                "oneshot-paste-" + UUID().uuidString
            ).appendingPathExtension(extensionName)
            do {
                try data.write(to: url, options: .atomic)
                temporaryFiles.append(url)
                files([
                    .init(
                        name: "Pasted image." + extensionName, mediaType: mime, url: url.absoluteString,
                        size: data.count)
                ])
            } catch {}
            return true
        }
        return false
    }
    /// Transfer pasted-image URL cleanup to a host that retains messages or
    /// queued sends beyond this native field's lifetime.
    public func takeTemporaryFiles() -> [URL] {
        defer { temporaryFiles = [] }
        return temporaryFiles
    }
    @discardableResult public func remove() -> Bool {
        guard !removed else { return true }
        notifyChange()
        if focused {
            guard clip.window?.makeFirstResponder(clip.superview) == true else { return false }
            notifyChange()
        }
        editor.delegate = nil
        editor.focusChange = nil
        editor.markedChange = nil
        editor.importFiles = nil
        scroll.wheel = nil
        clip.removeFromSuperview()
        removed = true
        for url in temporaryFiles { try? FileManager.default.removeItem(at: url) }
        temporaryFiles = []
        changed = nil
        selectionChanged = nil
        focusChanged = nil
        command = nil
        files = nil
        wheelRemainder = nil
        return true
    }
}
