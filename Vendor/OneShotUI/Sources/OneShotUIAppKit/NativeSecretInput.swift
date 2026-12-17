import AppKit
import OneShotUI

/// Secure editing remains NSSecureTextField's job. The optional visible field
/// exists only for an explicit reveal and is emptied whenever it is hidden.
@MainActor public final class NativeSecretInput: NSObject, NSTextFieldDelegate {
    public let secure: NSSecureTextField
    public let visible = NSTextField()
    private let textColor: @MainActor (Bool) -> NSColor
    private weak var host: NSView?
    public private(set) var revealed = false
    private var hidden = true
    private var editable = true
    private var rect = Rect(0, 0, 0, 0)
    private var selection = NSRange(location: 0, length: 0)
    public var changed: ((String) -> Void)?
    public var focusChanged: ((Bool) -> Void)?
    public var command: ((Selector, NSTextView) -> Bool)?
    public var active: NSTextField { revealed ? visible : secure }
    public var focused: Bool { active.currentEditor() != nil }
    public var value: String {
        get { secure.stringValue }
        set {
            secure.stringValue = newValue
            synchronizeVisible()
        }
    }
    public init(
        in host: NSView, secure: NSSecureTextField = NSSecureTextField(), label: String,
        placeholder: String,
        textColor: @escaping @MainActor (Bool) -> NSColor = {
            $0 ? .labelColor : .secondaryLabelColor
        }
    ) {
        self.textColor = textColor
        self.secure = secure
        self.host = host
        super.init()
        for field in [secure, visible] {
            field.isBordered = false
            field.isBezeled = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.font = .systemFont(ofSize: 13)
            field.delegate = self
            field.placeholderString = placeholder
            field.setAccessibilityLabel(label)
            if field.superview !== host { host.addSubview(field) }
            field.isHidden = true
            field.setAccessibilityElement(false)
        }
    }
    public func place(in rect: Rect, hidden: Bool, enabled: Bool = true) {
        self.rect = rect
        self.hidden = hidden
        editable = enabled
        if hidden {
            if focused { host?.window?.makeFirstResponder(host) }
            revealed = false
        }
        synchronizeVisible()
        let color = textColor(enabled)
        for field in [secure, visible] {
            field.isHidden = hidden || field !== active
            field.setAccessibilityElement(!field.isHidden)
            field.isEditable = enabled
            field.isSelectable = enabled
            field.frame = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            field.textColor = color
        }
    }
    private func synchronizeVisible() {
        let text = revealed && !hidden ? secure.stringValue : ""
        guard visible.stringValue != text else { return }
        visible.stringValue = text
        if let editor = visible.currentEditor() as? NSTextView {
            let range = editor.selectedRange()
            editor.string = text
            editor.setSelectedRange(clamped(range, to: text))
        }
    }
    private func clamped(_ range: NSRange, to value: String) -> NSRange {
        let length = value.utf16.count
        let location = min(length, range.location == NSNotFound ? length : range.location)
        return NSRange(location: location, length: min(range.length, length - location))
    }
    public func toggle() {
        guard !hidden, editable else { return }
        if let editor = active.currentEditor() as? NSTextView {
            selection = editor.selectedRange()
            editor.unmarkText()
        }
        host?.window?.makeFirstResponder(host)
        revealed.toggle()
        place(in: rect, hidden: false, enabled: editable)
        focus()
        (active.currentEditor() as? NSTextView)?.setSelectedRange(clamped(selection, to: value))
    }
    public func focus() { if !hidden, editable { host?.window?.makeFirstResponder(active) } }
    public func reset() {
        if focused { host?.window?.makeFirstResponder(host) }
        revealed = false
        secure.stringValue = ""
        visible.stringValue = ""
        selection = NSRange(location: 0, length: 0)
        place(in: rect, hidden: hidden, enabled: editable)
    }
    public func controlTextDidChange(_ notification: Notification) {
        if notification.object as AnyObject? === visible {
            secure.stringValue = visible.stringValue
        }
        changed?(value)
    }
    public func controlTextDidBeginEditing(_ notification: Notification) { focusChanged?(true) }
    public func controlTextDidEndEditing(_ notification: Notification) {
        if let editor = host?.window?.fieldEditor(false, for: active) as? NSTextView {
            selection = editor.selectedRange()
        }
        focusChanged?(false)
    }
    public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector)
        -> Bool
    {
        selection = textView.selectedRange()
        return command?(selector, textView) ?? false
    }
}
