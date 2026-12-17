import AppKit
import OneShotUI

/// Each cell remains an actual native text input client. Insert/paste commits
/// feed the shared model; marked-text composition remains owned by NSTextView.
@MainActor public final class NativeCodeCell: NSTextView {
    public var commit: ((String, Bool) -> Void)?
    public var navigation: ((UInt16, NSEvent.ModifierFlags) -> Bool)?
    public var focusChanged: ((Bool) -> Void)?
    public var readPasteboard: () -> String? = { NSPasteboard.general.string(forType: .string) }
    private var synchronizing = false
    private var committedDigit = ""
    public func setDigit(_ digit: String) {
        synchronizing = true
        if hasMarkedText() { unmarkText() }
        if string != digit { string = digit }
        committedDigit = digit
        synchronizing = false
    }
    public override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let text = (insertString as? String) ?? (insertString as? NSAttributedString)?.string ?? ""
        synchronizing = true
        unmarkText()
        synchronizing = false
        commit?(text, false)
    }
    public override func paste(_ sender: Any?) {
        if let text = readPasteboard() {
            synchronizing = true
            unmarkText()
            synchronizing = false
            commit?(text, true)
        }
    }
    public override func didChangeText() {
        super.didChangeText()
        if !synchronizing, !hasMarkedText(), string != committedDigit { commit?(string, false) }
    }
    public override func keyDown(with event: NSEvent) {
        if !hasMarkedText(), navigation?(event.keyCode, event.modifierFlags) == true { return }
        super.keyDown(with: event)
    }
    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            setSelectedRange(NSRange(location: 0, length: (string as NSString).length))
            focusChanged?(true)
        }
        return accepted
    }
    public override func resignFirstResponder() -> Bool {
        let accepted = super.resignFirstResponder()
        if accepted { focusChanged?(false) }
        return accepted
    }
}

@MainActor public final class NativeCodeInput {
    public let cells: [NativeCodeCell]
    private weak var host: NSView?
    public private(set) var state = UIOneTimeCode()
    /// Advances for an accepted numeric commit completing all cells, including
    /// repeating the same pasted code. Ignored text and focus changes do not retry.
    public private(set) var completionRevision: UInt64 = 0
    public var changed: ((UIOneTimeCode) -> Void)?
    public var focusChanged: ((Int?) -> Void)?
    public var navigate: ((Int, Bool) -> Void)?
    public init(
        in host: NSView,
        readPasteboard: @escaping () -> String? = { NSPasteboard.general.string(forType: .string) }
    ) {
        self.host = host
        cells = (0..<6).map { index in
            let cell = NativeCodeCell(frame: .zero)
            cell.drawsBackground = false
            cell.isRichText = false
            cell.isFieldEditor = true
            cell.isAutomaticQuoteSubstitutionEnabled = false
            cell.isAutomaticTextReplacementEnabled = false
            cell.isContinuousSpellCheckingEnabled = false
            cell.isAutomaticSpellingCorrectionEnabled = false
            cell.font = .monospacedDigitSystemFont(ofSize: 20, weight: .regular)
            cell.alignment = .center
            cell.textContainerInset = NSSize(width: 0, height: 11)
            cell.textContainer?.lineFragmentPadding = 0
            cell.textContainer?.maximumNumberOfLines = 1
            cell.setAccessibilityRole(.textField)
            cell.setAccessibilityLabel("Code digit \(index+1) of 6")
            cell.readPasteboard = readPasteboard
            host.addSubview(cell)
            return cell
        }
        for (index, cell) in cells.enumerated() {
            cell.commit = { [weak self] text, paste in
                guard let self else { return }
                let next = self.state.insert(text, at: index, paste: paste)
                if self.state.complete, !UIOneTimeCode.numbers(in: text).isEmpty {
                    self.completionRevision &+= 1
                }
                self.synchronize()
                self.changed?(self.state)
                self.focus(next)
            }
            cell.focusChanged = { [weak self] focused in self?.focusChanged?(focused ? index : nil)
            }
            cell.navigation = { [weak self] code, flags in
                self?.key(code, flags: flags, index: index) ?? false
            }
        }
    }
    private func synchronize() {
        for (index, cell) in cells.enumerated() { cell.setDigit(state.digits[index]) }
    }
    public func reset() {
        state = UIOneTimeCode()
        synchronize()
        changed?(state)
    }
    public func focus(_ index: Int) {
        guard cells.indices.contains(index), !cells[index].isHidden else { return }
        host?.window?.makeFirstResponder(cells[index])
        cells[index].setSelectedRange(
            NSRange(location: 0, length: (cells[index].string as NSString).length))
    }
    public func place(_ layout: UIOneTimeCodeLayout, viewport: Rect, color: NSColor) {
        for (index, cell) in cells.enumerated() {
            let box = layout.cells[index]
            let hidden = !viewport.contains(box)
            if hidden, host?.window?.firstResponder === cell {
                host?.window?.makeFirstResponder(host)
            }
            if cell.isHidden != hidden { cell.isHidden = hidden }
            guard !hidden else { continue }
            let frame = NSRect(x: box.x, y: box.y, width: box.width, height: box.height)
            if cell.frame != frame { cell.frame = frame }
            if cell.textColor != color { cell.textColor = color }
            if cell.insertionPointColor != color { cell.insertionPointColor = color }
        }
    }
    private func key(_ code: UInt16, flags: NSEvent.ModifierFlags, index: Int) -> Bool {
        guard flags.intersection([.command, .control, .option]).isEmpty else { return false }
        switch code {
        case 123: focus(max(0, index - 1))
        case 124: focus(min(5, index + 1))
        case 115: focus(0)
        case 119: focus(5)
        case 51:
            let next = state.backspace(at: index)
            synchronize()
            changed?(state)
            focus(next)
        case 48:
            host?.window?.makeFirstResponder(host)
            navigate?(index, flags.contains(.shift))
        case 53: host?.window?.makeFirstResponder(host)
        case 36: host?.window?.makeFirstResponder(host)
        default: return false
        }
        return true
    }
}
