import AppKit
import OneShotUI

/// The shared renderer already positions the native text content rectangle.
/// AppKit must not add the standard NSTextFieldCell's padding a second time.
@MainActor private final class NativeTextInputCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect { rect }
    override func titleRect(forBounds rect: NSRect) -> NSRect { rect }
}

/// A genuine single-line AppKit editor for host-rendered controls. The caller owns
/// model commits, popup routing and appearance; this object owns no timers,
/// cursor rendering, text shaping or global appearance lookup.
@MainActor public final class NativeTextInput: NSObject, NSTextFieldDelegate {
    public let field: NSTextField
    private weak var host: NSView?
    private weak var editingView: NSTextView?
    public var changed: (() -> Void)?
    public var selectionChanged: (() -> Void)?
    public var focusChanged: ((Bool) -> Void)?
    public var command: ((Selector) -> Bool)?

    public var editor: NSTextView? { field.currentEditor() as? NSTextView }
    public var focused: Bool { editor != nil }
    public var text: String { editor?.string ?? field.stringValue }
    public var selection: NSRange {
        editor.map { Self.clamp($0.selectedRange(), in: $0.string) } ?? lastSelection
    }
    public var isComposing: Bool { editor?.hasMarkedText() ?? false }

    private var lastSelection: NSRange
    private var lastComposing = false, lastText: String, reportedFocus = false
    private var quietDepth = 0, removed = false
    private var pendingFocusSelection: NSRange?
    private var placedFrame: NSRect?, placedFont = 13.0, placedMono = false, placedAlpha = 1.0,
        placedInk: Ink?
    private var placedWeight: NSFont.Weight = .regular
    private var color: NSColor?, placeholder: String

    public init(in host: NSView, id: String, label: String, placeholder: String, value: String = "") {
        field = NSTextField(frame: .zero)
        self.host = host
        self.placeholder = placeholder
        lastText = value
        lastSelection = NSRange(location: value.utf16.count, length: 0)
        super.init()
        field.cell = NativeTextInputCell(textCell: "")
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.isEditable = true
        field.isSelectable = true
        field.allowsEditingTextAttributes = false
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.cell?.lineBreakMode = .byClipping
        field.font = .systemFont(ofSize: placedFont)
        field.placeholderString = placeholder
        field.stringValue = value
        field.identifier = NSUserInterfaceItemIdentifier(id)
        field.setAccessibilityIdentifier(id)
        field.setAccessibilityLabel(label)
        field.isHidden = true
        field.delegate = self
        host.addSubview(field)
        let center = NotificationCenter.default
        center.addObserver(
            self, selector: #selector(editorSelectionChanged(_:)),
            name: NSTextView.didChangeSelectionNotification, object: nil)
        center.addObserver(
            self, selector: #selector(undoOrRedoFinished(_:)),
            name: Notification.Name.NSUndoManagerDidUndoChange, object: nil)
        center.addObserver(
            self, selector: #selector(undoOrRedoFinished(_:)),
            name: Notification.Name.NSUndoManagerDidRedoChange, object: nil)
    }

    public func place(
        _ rect: OneShotUI.Rect, font: Double, weight: NSFont.Weight = .regular, mono: Bool = false,
        alpha: Double = 1, ink: Ink,
        hidden: Bool
    ) {
        guard !removed,
            [rect.x, rect.y, rect.width, rect.height, font, alpha, ink.r, ink.g, ink.b, ink.a]
                .allSatisfy(\.isFinite), font > 0
        else { return }
        if hidden, focused {
            observeNativeChange()
            _ = host?.window?.makeFirstResponder(host)
        }
        if field.isHidden != hidden { field.isHidden = hidden }
        let frame = NSRect(
            x: rect.x, y: rect.y, width: max(0, rect.width), height: max(0, rect.height))
        if placedFrame != frame {
            field.frame = frame
            placedFrame = frame
        }
        var placeholderChanged = false
        if placedFont != font || placedMono != mono || placedWeight != weight {
            placedWeight = weight
            placedFont = font
            placedMono = mono
            field.font =
                mono
                ? (NSFont(name: "Menlo", size: font)
                    ?? .monospacedSystemFont(ofSize: font, weight: .regular))
                : .systemFont(ofSize: font, weight: weight)
            editor?.font = field.font
            placeholderChanged = true
        }
        let opacity = min(1, max(0, alpha))
        if placedAlpha != opacity {
            placedAlpha = opacity
            field.alphaValue = opacity
            updateEditorAlpha()
        }
        if placedInk != ink {
            placedInk = ink
            let next = NSColor(
                calibratedRed: Self.unit(ink.r), green: Self.unit(ink.g), blue: Self.unit(ink.b),
                alpha: Self.unit(ink.a))
            color = next
            field.textColor = next
            editor?.textColor = next
            editor?.insertionPointColor = next
            placeholderChanged = true
        }
        if placeholderChanged { updatePlaceholder() }
    }

    /// Model synchronization is silent and never interrupts marked text. An
    /// unchanged value/range takes no native setter, preserving caret and scroll.
    public func synchronize(
        _ value: String, selection proposed: NSRange? = nil, placeholder: String? = nil
    ) {
        guard !removed else { return }
        if let placeholder, placeholder != self.placeholder {
            self.placeholder = placeholder
            updatePlaceholder()
        }
        guard !isComposing else { return }
        let native = editor
        let current = text
        let valueChanged = !Self.same(current, value)
        let target = Self.clamp(proposed ?? selection, in: value)
        guard valueChanged || target != selection else { return }
        quietDepth += 1
        defer { quietDepth -= 1 }
        if valueChanged {
            if !Self.same(field.stringValue, value) { field.stringValue = value }
            if let native, !Self.same(native.string, value) { native.string = value }
        }
        if let native, native.selectedRange() != target { native.setSelectedRange(target) }
        lastText = value
        lastSelection = target
        lastComposing = false
    }

    /// Programmatic entry restores the last UTF-16 selection. Repeated focus
    /// calls on the active field preserve its selection and horizontal scroll.
    public func focus() {
        guard !removed, !field.isHidden, field.isEnabled, field.isSelectable, !focused,
            let window = host?.window
        else { return }
        let alreadyReported = reportedFocus
        let entryQuietDepth = quietDepth
        pendingFocusSelection = lastSelection
        quietDepth += 1
        let accepted = window.makeFirstResponder(field)
        if accepted, let native = editor {
            configure(native)
            restorePendingSelection(in: native)
        }
        if !accepted { pendingFocusSelection = nil }
        quietDepth -= 1
        if accepted, focused {
            if !alreadyReported, entryQuietDepth == 0 {
                reportedFocus = true
                focusChanged?(true)
            } else {
                reportFocus(true)
            }
        }
    }

    /// One validation-aware native edit. Callers commit their candidate model
    /// only after true; native edit/focus/selection callbacks are silent here.
    /// AppKit's field editor must be available and unmarked for the transaction.
    @discardableResult public func apply(_ edit: UIFormattedEdit, originalSelection: NSRange? = nil)
        -> Bool
    {
        guard !removed, edit.accepted, !field.isHidden, field.isEnabled, field.isEditable,
            !isComposing
        else { return false }
        quietDepth += 1
        defer { quietDepth -= 1 }
        focus()
        guard let native = editor, !native.hasMarkedText() else { return false }
        configure(native)
        let before = native.string
        let beforeSelection = Self.clamp(native.selectedRange(), in: before)
        let afterSelection = Self.clamp(edit.selection, in: edit.text)
        if Self.same(before, edit.text) {
            if native.selectedRange() != afterSelection {
                native.setSelectedRange(afterSelection)
                native.scrollRangeToVisible(afterSelection)
            }
            lastSelection = afterSelection
            lastText = before
            lastComposing = false
            return true
        }
        let original = Self.clamp(originalSelection ?? beforeSelection, in: before)
        let replacement = Self.replacement(
            from: before, to: edit.text, selection: originalSelection.map { _ in original })
        if native.selectedRange() != original { native.setSelectedRange(original) }
        native.breakUndoCoalescing()
        let undo = native.undoManager
        undo?.beginUndoGrouping()
        defer {
            undo?.endUndoGrouping()
            native.breakUndoCoalescing()
        }
        guard native.shouldChangeText(in: replacement.range, replacementString: replacement.text)
        else {
            if native.selectedRange() != beforeSelection {
                native.setSelectedRange(beforeSelection)
            }
            lastSelection = beforeSelection
            return false
        }
        native.replaceCharacters(in: replacement.range, with: replacement.text)
        native.didChangeText()
        if !Self.same(field.stringValue, native.string) { field.stringValue = native.string }
        native.setSelectedRange(afterSelection)
        native.scrollRangeToVisible(afterSelection)
        lastText = native.string
        lastSelection = Self.clamp(native.selectedRange(), in: native.string)
        lastComposing = native.hasMarkedText()
        return true
    }

    public func remove() {
        guard !removed else { return }
        let hadFocus = focused || reportedFocus
        captureSelection(notify: false)
        quietDepth += 1
        if focused { _ = host?.window?.makeFirstResponder(host) }
        NotificationCenter.default.removeObserver(self)
        field.delegate = nil
        field.removeFromSuperview()
        removed = true
        quietDepth -= 1
        reportedFocus = false
        if hadFocus { focusChanged?(false) }
    }

    private func configure(_ native: NSTextView) {
        editingView = native
        native.isRichText = false
        native.allowsUndo = true
        native.isAutomaticTextCompletionEnabled = false
        native.textContainerInset = .zero
        native.textContainer?.lineFragmentPadding = 0
        native.textContainer?.maximumNumberOfLines = 1
        if native.font != field.font { native.font = field.font }
        if let color {
            native.textColor = color
            native.insertionPointColor = color
        }
        updateEditorAlpha()
    }
    /// Window field editors can be outside the NSTextField view subtree. Apply
    /// opacity once, and restore it on resignation before another control reuses it.
    private func updateEditorAlpha() {
        guard let native = editor else { return }
        let opacity = native.isDescendant(of: field) ? 1.0 : placedAlpha
        if native.alphaValue != opacity { native.alphaValue = opacity }
    }
    private func updatePlaceholder() {
        guard let color else {
            field.placeholderString = placeholder
            return
        }
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .font: field.font ?? NSFont.systemFont(ofSize: placedFont),
                .foregroundColor: color.withAlphaComponent(color.alphaComponent * 0.6),
            ])
    }
    private func restorePendingSelection(in native: NSTextView) {
        guard let pending = pendingFocusSelection else { return }
        pendingFocusSelection = nil
        let target = Self.clamp(pending, in: native.string)
        if native.selectedRange() != target { native.setSelectedRange(target) }
        lastSelection = target
        lastComposing = native.hasMarkedText()
    }
    @discardableResult private func captureSelection(notify: Bool) -> Bool {
        let range = editor.map { Self.clamp($0.selectedRange(), in: $0.string) } ?? lastSelection
        let marked = isComposing
        let changed = range != lastSelection || marked != lastComposing
        lastSelection = range
        lastComposing = marked
        if changed, notify, quietDepth == 0, !removed { selectionChanged?() }
        return changed
    }
    private func observeNativeChange() {
        guard !removed else { return }
        let value = text
        let selectionDidChange = captureSelection(notify: false)
        let didChange = !Self.same(lastText, value)
        lastText = value
        guard quietDepth == 0 else { return }
        if didChange { changed?() }
        if selectionDidChange { selectionChanged?() }
    }
    private func reportFocus(_ value: Bool) {
        guard reportedFocus != value else { return }
        reportedFocus = value
        if quietDepth == 0, !removed { focusChanged?(value) }
    }
    @objc private func editorSelectionChanged(_ notification: Notification) {
        guard let native = editor, notification.object as AnyObject? === native else { return }
        captureSelection(notify: true)
    }
    @objc private func undoOrRedoFinished(_ notification: Notification) {
        guard let manager = editor?.undoManager, notification.object as AnyObject? === manager
        else { return }
        observeNativeChange()
    }
    public func controlTextDidChange(_ notification: Notification) {
        guard notification.object as AnyObject? === field else { return }
        observeNativeChange()
    }
    public func controlTextDidBeginEditing(_ notification: Notification) {
        guard notification.object as AnyObject? === field else { return }
        if let native = editor {
            configure(native)
            restorePendingSelection(in: native)
        }
        lastText = text
        captureSelection(notify: false)
        reportFocus(true)
    }
    public func controlTextDidEndEditing(_ notification: Notification) {
        guard notification.object as AnyObject? === field else { return }
        observeNativeChange()
        if let native = editingView { native.alphaValue = 1 }
        editingView = nil
        reportFocus(false)
    }
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector)
        -> Bool
    {
        guard control === field else { return false }
        return command?(selector) ?? false
    }
    private static func same(_ a: String, _ b: String) -> Bool { a.utf16.elementsEqual(b.utf16) }
    private static func clamp(_ range: NSRange, in text: String) -> NSRange {
        let count = text.utf16.count
        let start = min(count, range.location == NSNotFound ? count : max(0, range.location))
        return NSRange(location: start, length: min(max(0, range.length), count - start))
    }
    private static func unit(_ value: Double) -> Double { min(1, max(0, value)) }
    /// Emoji insertion can validate just its original selected range. General
    /// controlled updates safely fall back to a whole-string native replacement.
    private static func replacement(from before: String, to after: String, selection: NSRange?) -> (
        range: NSRange, text: String
    ) {
        let whole = NSRange(location: 0, length: before.utf16.count)
        guard let selection, let oldRange = Range(selection, in: before) else {
            return (whole, after)
        }
        let prefix = String(before[..<oldRange.lowerBound])
        let suffix = String(before[oldRange.upperBound...])
        let length = after.utf16.count - prefix.utf16.count - suffix.utf16.count
        guard length >= 0,
            let prefixRange = Range(NSRange(location: 0, length: prefix.utf16.count), in: after),
            let suffixRange = Range(
                NSRange(
                    location: after.utf16.count - suffix.utf16.count, length: suffix.utf16.count),
                in: after),
            let middle = Range(NSRange(location: prefix.utf16.count, length: length), in: after),
            same(prefix, String(after[prefixRange])), same(suffix, String(after[suffixRange]))
        else { return (whole, after) }
        return (selection, String(after[middle]))
    }
    isolated deinit { NotificationCenter.default.removeObserver(self) }
}
