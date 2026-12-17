import AppKit
import OneShotUI

/// Plain native multiline editing for form content. It retains the text system's
/// IME, selection and undo ownership; the shared renderer supplies field chrome.
@MainActor public final class NativeTextArea: NSObject, NSTextViewDelegate {
    @MainActor private final class Editor: NSTextView {
        var placeholder = ""
        var submit: (() -> Void)?
        var dismiss: (() -> Void)?
        override func draw(_ dirtyRect: NSRect) {
            super.draw(dirtyRect)
            guard string.isEmpty, !placeholder.isEmpty else { return }
            NSAttributedString(
                string: placeholder,
                attributes: [
                    .font: font ?? NSFont.systemFont(ofSize: 13),
                    .foregroundColor: NSColor.placeholderTextColor,
                ]
            )
            .draw(
                in: NSRect(
                    x: textContainerInset.width + (textContainer?.lineFragmentPadding ?? 0),
                    y: textContainerInset.height, width: bounds.width - 8, height: bounds.height))
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            if event.keyCode == 36,
                event.modifierFlags.intersection([.command, .control, .option]) == .command,
                let submit
            {
                submit()
                return true
            }
            return super.performKeyEquivalent(with: event)
        }
        override func cancelOperation(_ sender: Any?) {
            if let dismiss { dismiss() } else { super.cancelOperation(sender) }
        }
        var focusChanged: ((Bool) -> Void)?
        override func becomeFirstResponder() -> Bool {
            let ok = super.becomeFirstResponder()
            if ok { focusChanged?(true) }
            return ok
        }
        override func resignFirstResponder() -> Bool {
            let ok = super.resignFirstResponder()
            if ok { focusChanged?(false) }
            return ok
        }
    }
    public var textView: NSTextView { editor }
    public var submit: (() -> Void)? {
        get { editor.submit }
        set { editor.submit = newValue }
    }
    public var dismiss: (() -> Void)? {
        get { editor.dismiss }
        set { editor.dismiss = newValue }
    }
    public static func placeholder(for editor: NSTextView) -> String? {
        (editor as? Editor)?.placeholder
    }
    public let scroll: NSScrollView
    private let editor: Editor
    private weak var host: NSView?
    public var changed: (() -> Void)?, selectionChanged: (() -> Void)?,
        focusChanged: ((Bool) -> Void)?,
        command: ((Selector) -> Bool)?
    private var quiet = false, removed = false, ink: Ink?, fontSize = 13.0, frame: NSRect?,
        lastSelection = NSRange(location: 0, length: 0)
    public var text: String { editor.string }
    public var selection: NSRange { editor.selectedRange() }
    public var isComposing: Bool { editor.hasMarkedText() }
    public var focused: Bool { host?.window?.firstResponder === editor }
    public var enabled: Bool {
        get { editor.isEditable }
        set {
            editor.isEditable = newValue
            editor.isSelectable = true
        }
    }
    public init(
        in host: NSView, id: String, label: String, value: String = "", placeholder: String? = nil
    ) {
        self.host = host
        scroll = NSScrollView(frame: .zero)
        editor = Editor(frame: .zero)
        super.init()
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.documentView = editor
        scroll.isHidden = true
        editor.drawsBackground = false
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.autoresizingMask = [.width]
        editor.placeholder = placeholder ?? ""
        editor.textContainerInset = NSSize(width: 0, height: placeholder == nil ? 0 : 2)
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.textContainer?.heightTracksTextView = false
        editor.textContainer?.containerSize = NSSize(
            width: 0, height: CGFloat.greatestFiniteMagnitude)
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.font = .systemFont(ofSize: fontSize)
        editor.string = value
        lastSelection = NSRange(location: value.utf16.count, length: 0)
        editor.setAccessibilityIdentifier(id)
        editor.setAccessibilityLabel(label)
        editor.delegate = self
        editor.focusChanged = { [weak self] on in
            guard let self, !self.quiet, !self.removed else { return }
            self.focusChanged?(on)
        }
        host.addSubview(scroll)
    }
    public func setHelp(_ help: String?) { editor.setAccessibilityHelp(help) }
    public func synchronize(_ value: String, selection: NSRange? = nil) {
        guard !removed, !isComposing else { return }
        let before = editor.string
        guard !before.utf16.elementsEqual(value.utf16) || selection != nil else { return }
        quiet = true
        defer { quiet = false }
        let range = selection ?? (focused ? editor.selectedRange() : lastSelection)
        if !before.utf16.elementsEqual(value.utf16) {
            editor.string = value
            normalizeTypography()
            editor.needsDisplay = true
        }
        let start = min(
            value.utf16.count,
            range.location == NSNotFound ? value.utf16.count : max(0, range.location))
        let length = min(max(0, range.length), value.utf16.count - start)
        lastSelection = NSRange(location: start, length: length)
        if editor.selectedRange() != lastSelection { editor.setSelectedRange(lastSelection) }
    }
    public func place(_ rect: OneShotUI.Rect, font: Double, ink: Ink, hidden: Bool) {
        guard !removed,
            [rect.x, rect.y, rect.width, rect.height, font, ink.r, ink.g, ink.b, ink.a].allSatisfy(
                \.isFinite), font > 0
        else { return }
        if hidden, focused {
            // A native validation veto must not discard a composing editor.
            guard host?.window?.makeFirstResponder(host) == true else { return }
        }
        if scroll.isHidden != hidden { scroll.isHidden = hidden }
        let next = NSRect(
            x: rect.x, y: rect.y, width: max(0, rect.width), height: max(0, rect.height))
        if frame != next {
            scroll.frame = next
            editor.setFrameSize(
                NSSize(width: next.width, height: max(next.height, editor.frame.height)))
            frame = next
        }
        if fontSize != font {
            fontSize = font
            editor.font = .systemFont(ofSize: font)
            normalizeTypography()
        }
        if self.ink != ink {
            self.ink = ink
            let c = NSColor(
                calibratedRed: min(1, max(0, ink.r)), green: min(1, max(0, ink.g)),
                blue: min(1, max(0, ink.b)), alpha: min(1, max(0, ink.a)))
            editor.textColor = c
            editor.insertionPointColor = c
        }
    }
    @discardableResult public func focus() -> Bool {
        guard !removed, !scroll.isHidden, editor.isSelectable, let window = host?.window else {
            return false
        }
        if focused { return true }
        let ok = window.makeFirstResponder(editor)
        if ok, !isComposing { editor.setSelectedRange(lastSelection) }
        return ok && focused
    }
    private func normalizeTypography() {
        guard !isComposing else { return }
        let font = NSFont.systemFont(ofSize: fontSize)
        // AppKit substitutes emoji fonts into text storage during layout. A
        // replacement or paste must return to this plain textarea's font rather
        // than inherit the emoji font's very wide space character.
        if let storage = editor.textStorage {
            storage.addAttribute(
                .font, value: font, range: NSRange(location: 0, length: storage.length))
        }
        var attributes = editor.typingAttributes
        attributes[.font] = font
        editor.typingAttributes = attributes
    }
    public func textDidChange(_ notification: Notification) {
        guard !quiet, !removed else { return }
        normalizeTypography()
        changed?()
    }
    public func textViewDidChangeSelection(_ notification: Notification) {
        lastSelection = editor.selectedRange()
        guard !quiet, !removed else { return }
        selectionChanged?()
    }
    public func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard !removed else { return false }
        return command?(selector) ?? false
    }
    public func remove() {
        guard !removed else { return }
        quiet = true
        if focused { _ = host?.window?.makeFirstResponder(host) }
        editor.delegate = nil
        editor.focusChanged = nil
        scroll.removeFromSuperview()
        removed = true
        changed = nil
        selectionChanged = nil
        focusChanged = nil
        command = nil
        submit = nil
        dismiss = nil
        quiet = false
    }
}
