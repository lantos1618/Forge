#if os(macOS)
    import AppKit
    import OneShotUI

    @MainActor private final class NativeDraftFormatter: Formatter, @unchecked Sendable {
        public var transform: ((String, NSRange, String, NSRange) -> UIFormattedEdit)?
        var composing: (() -> Bool)?
        var edited: (() -> Void)?
        nonisolated override func string(for object: Any?) -> String? { object as? String }
        nonisolated override func getObjectValue(
            _ object: AutoreleasingUnsafeMutablePointer<AnyObject?>?, for string: String,
            errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?
        ) -> Bool {
            object?.pointee = string as NSString
            return true
        }
        nonisolated override func isPartialStringValid(
            _ proposed: AutoreleasingUnsafeMutablePointer<NSString>, proposedSelectedRange selection: NSRangePointer?,
            originalString: String, originalSelectedRange: NSRange,
            errorDescription error: AutoreleasingUnsafeMutablePointer<NSString?>?
        ) -> Bool {
            let raw = proposed.pointee as String
            let range = selection?.pointee ?? NSRange(location: raw.utf16.count, length: 0)
            let result: UIFormattedEdit? = MainActor.assumeIsolated {
                guard composing?() != true, let transform else { return nil }
                let result = transform(raw, range, originalString, originalSelectedRange)
                edited?()
                return result
            }
            guard let result else { return true }
            if result.text != raw || result.selection != range {
                proposed.pointee = result.text as NSString
                selection?.pointee = result.selection
                return false
            }
            return result.accepted
        }
    }

    /// Native field editing with shared Swift formatting and Metal-owned chrome.
    @MainActor public final class NativeFormattedInput: NSObject, NSTextFieldDelegate {
        public let field = NSTextField()
        private weak var host: NSView?
        private let textColor: @MainActor () -> NSColor
        private let draftFormatter = NativeDraftFormatter()
        private var pending = false
        private var generation = 0
        private var lastText = ""
        private var validatedText: String?
        private var undoObservers: [NSObjectProtocol] = []
        public var transform: ((String, NSRange, String, NSRange) -> UIFormattedEdit)?
        public var changed: (() -> Void)?
        public var focusChanged: ((Bool) -> Void)?
        public var command: ((Selector) -> Bool)?
        public var focused: Bool { field.currentEditor() != nil }
        public var text: String { field.stringValue }
        public init(
            in host: NSView, label: String, placeholder: String, monospaced: Bool = false,
            textColor: @escaping @MainActor () -> NSColor = { .labelColor }
        ) {
            self.host = host
            self.textColor = textColor
            super.init()
            field.isBordered = false
            field.isBezeled = false
            field.drawsBackground = false
            field.focusRingType = .none
            field.font = monospaced ? .monospacedSystemFont(ofSize: 13, weight: .regular) : .systemFont(ofSize: 13)
            field.alignment = monospaced ? .right : .left
            field.placeholderString = placeholder
            field.delegate = self
            field.formatter = draftFormatter
            field.setAccessibilityLabel(label)
            host.addSubview(field)
            draftFormatter.transform = { [weak self] raw, range, original, originalRange in
                // AppKit revalidates the restored string after a formatter correction.
                // That pass must not erase an error from the rejected edit.
                if raw == original {
                    self?.validatedText = raw
                    return UIFormattedEdit(raw, selection: range)
                }
                // AppKit supplies the replaced range for deletion, not the original caret.
                // Preserve multi-character replacement ranges for paste/select-all.
                let editor = self?.field.currentEditor() as? NSTextView
                let before =
                    originalRange.length <= 1 && editor?.string == original
                    ? (editor?.selectedRange() ?? originalRange) : originalRange
                let result = self?.transform?(raw, range, original, before) ?? UIFormattedEdit(raw, selection: range)
                self?.validatedText = result.text
                return result
            }
            draftFormatter.composing = { [weak self] in
                (self?.field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
            }
            draftFormatter.edited = { [weak self] in self?.notifyAfterEditing() }
        }
        public func synchronize(_ text: String, placeholder: String? = nil) {
            generation += 1
            pending = false
            validatedText = nil
            if let placeholder { field.placeholderString = placeholder }
            guard field.stringValue != text else {
                lastText = text
                return
            }
            let editor = field.currentEditor() as? NSTextView
            let range = editor?.selectedRange()
            field.stringValue = text
            lastText = text
            if let editor {
                editor.string = text
                let location = min(range?.location ?? text.utf16.count, text.utf16.count)
                editor.setSelectedRange(
                    NSRange(location: location, length: min(range?.length ?? 0, text.utf16.count - location)))
                // A format/country switch establishes a new editing baseline.
                editor.undoManager?.removeAllActions()
            }
        }
        public func place(in rect: Rect, hidden: Bool) {
            if hidden, focused, host?.window?.makeFirstResponder(host) != true { host?.window?.makeFirstResponder(nil) }
            field.isHidden = hidden
            field.frame = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            field.textColor = textColor()
        }
        public func focus() { if !field.isHidden { host?.window?.makeFirstResponder(field) } }
        private func notifyAfterEditing() {
            guard !pending else { return }
            pending = true
            let expected = generation
            Task { @MainActor [weak self] in
                guard let self, self.generation == expected else { return }
                self.pending = false
                self.lastText = self.field.stringValue
                self.changed?()
            }
        }
        private func reconcileEditor() {
            guard let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText() else { return }
            // Undo and text services can change the native editor without a formatter preflight.
            let range = editor.selectedRange()
            if editor.string != validatedText, editor.string != lastText,
                let result = transform?(editor.string, range, lastText, range), result.text != editor.string
            {
                editor.string = result.text
                editor.setSelectedRange(result.selection)
                field.stringValue = result.text
            }
            validatedText = nil
            lastText = field.stringValue
            notifyAfterEditing()
        }
        public func controlTextDidChange(_ notification: Notification) { reconcileEditor() }
        private func stopObservingUndo() {
            for token in undoObservers { NotificationCenter.default.removeObserver(token) }
            undoObservers = []
        }
        public func controlTextDidBeginEditing(_ notification: Notification) {
            stopObservingUndo()
            lastText = field.stringValue
            if let manager = (field.currentEditor() as? NSTextView)?.undoManager {
                for name in [
                    Notification.Name.NSUndoManagerDidUndoChange, Notification.Name.NSUndoManagerDidRedoChange,
                ] {
                    undoObservers.append(
                        NotificationCenter.default.addObserver(forName: name, object: manager, queue: .main) {
                            [weak self] _ in
                            MainActor.assumeIsolated { self?.reconcileEditor() }
                        })
                }
            }
            focusChanged?(true)
        }
        public func controlTextDidEndEditing(_ notification: Notification) {
            stopObservingUndo()
            focusChanged?(false)
        }
        public func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            command?(selector) ?? false
        }
        isolated deinit { for token in undoObservers { NotificationCenter.default.removeObserver(token) } }
    }
#endif
