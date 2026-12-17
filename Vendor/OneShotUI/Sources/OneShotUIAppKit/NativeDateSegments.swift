#if os(macOS)
    import AppKit
    import OneShotUI

    /// Genuine native text clients for a prepared segmented date/time field. The
    /// host owns its value model; callbacks report native edits, not keyboard text.
    /// Apply model effects against a value-copy before committing that copy.
    @MainActor public final class NativeDateSegments {
        public var insert: ((String, UIDateSegments.Segment, Bool) -> Void)?
        public var paste: ((String, UIDateSegments.Segment) -> Void)?
        public var key: ((UIDateSegments.Key, UIDateSegments.Segment, UICompositeModifiers, Bool) -> Bool)?
        public var focusChanged: ((UIDateSegments.Segment?) -> Void)?
        public var navigate: ((UIDateSegments.Segment, Bool) -> Void)?
        /// Undo and other native text-system changes provide the complete segment
        /// text. Hosts reconcile that value rather than inserting it a second time.
        public var nativeValueChanged: ((String, UIDateSegments.Segment, Bool) -> Void)?
        public var compositionChanged: ((UIDateSegments.Segment, Bool) -> Void)?
        private weak var host: NSView?
        private let id: String
        private let clip = DateSegmentClipView(frame: .zero)
        private var cells: [UIDateSegments.Segment: DateSegmentTextView] = [:]
        private var silentDepth = 0, removed = false
        private let readPasteboard: () -> String?
        public init(
            in host: NSView, id: String, label: String = "Date and time",
            readPasteboard: @escaping () -> String? = { NSPasteboard.general.string(forType: .string) }
        ) {
            self.host = host
            self.id = id
            self.readPasteboard = readPasteboard
            clip.isHidden = true
            clip.wantsLayer = true
            clip.layer?.masksToBounds = true
            clip.setAccessibilityElement(true)
            clip.setAccessibilityRole(.group)
            clip.setAccessibilityLabel(label)
            host.addSubview(clip)
        }
        public var focusedSegment: UIDateSegments.Segment? {
            cells.first { host?.window?.firstResponder === $0.value }?.key
        }
        public var isComposing: Bool { cells.values.contains { $0.hasMarkedText() } }
        public func editor(for segment: UIDateSegments.Segment) -> NSTextView? { cells[segment] }
        public var nativeViews: [NSView] { [clip] }

        /// Geometry/font/ink are supplied by the same prepared model used to draw
        /// chrome. Unchanged placement does not set text, selection or frame again.
        public func synchronize(
            _ model: UIDateSegments, in rect: OneShotUI.Rect, viewport: OneShotUI.Rect, resolveInk: (Ink) -> Ink,
            alpha: Double = 1, fontScale: Double = 1, transform: ((OneShotUI.Rect) -> OneShotUI.Rect)? = nil
        ) {
            guard !removed, fontScale.isFinite, fontScale > 0 else { return }
            guard let geometry = model.geometry(in: rect) else {
                for cell in cells.values { hide(cell) }
                clip.isHidden = true
                return
            }
            func presented(_ rect: OneShotUI.Rect) -> OneShotUI.Rect { transform?(rect) ?? rect }
            let content = presented(geometry.content).clipped(to: viewport)
            let clipFrame = NSRect(x: content.x, y: content.y, width: content.width, height: content.height)
            if clip.frame != clipFrame { clip.frame = clipFrame }
            let ownerHidden = content.width <= 0 || content.height <= 0
            clip.isHidden = ownerHidden
            clip.setAccessibilityEnabled(!model.disabled)
            let presentations = model.nativeEditors(id: id, in: rect)
            let active = Set(presentations.map(\.segment))
            for (segment, cell) in cells where !active.contains(segment) { hide(cell) }
            for p in presentations {
                let cell = cells[p.segment] ?? makeCell(p.segment)
                let hidden = ownerHidden || p.frame.width <= 0
                if hidden { hide(cell) } else { cell.isHidden = false }
                if p.disabled, host?.window?.firstResponder === cell { host?.window?.makeFirstResponder(host) }
                cell.isEditable = !p.disabled && !p.readOnly
                cell.isSelectable = !p.disabled
                cell.setAccessibilityEnabled(!p.disabled)
                cell.setAccessibilityRequired(p.required)
                cell.setAccessibilityLabel(p.label)
                cell.setAccessibilityIdentifier(p.id)
                cell.setAccessibilityPlaceholderValue(p.placeholder)
                cell.setAccessibilityMinValue(p.minimum)
                cell.setAccessibilityMaxValue(p.maximum)
                cell.setAccessibilityHelp(
                    "\(p.label). \(p.minimum) to \(p.maximum). Up and Down step; Left and Right change segment."
                        + (p.readOnly ? " Read-only." : "") + (p.invalid ? " Invalid value." : ""))
                cell.stepEnabled = !p.disabled && !p.readOnly && !hidden
                let actual = presented(p.frame)
                let frame = NSRect(
                    x: actual.x - content.x, y: actual.y - content.y, width: actual.width, height: actual.height)
                if cell.frame != frame { cell.frame = frame }
                let visible = actual.clipped(to: content)
                if !hidden, let host, let window = host.window {
                    let local = NSRect(x: visible.x, y: visible.y, width: visible.width, height: visible.height)
                    cell.updateAccessibilityFrame(window.convertToScreen(host.convert(local, to: nil)))
                } else {
                    cell.updateAccessibilityFrame(.zero)
                }
                let focused = model.focused == p.segment
                let ink = resolveInk(p.disabled ? .muted : (focused ? .onPrimary : .text))
                cell.place(fontSize: p.fontSize * fontScale, ink: ink, alpha: alpha)
                if !cell.hasMarkedText() { cell.synchronize(p.text) }
            }
        }
        private func hide(_ cell: DateSegmentTextView) {
            cell.stepEnabled = false
            cell.updateAccessibilityFrame(.zero)
            if host?.window?.firstResponder === cell { host?.window?.makeFirstResponder(host) }
            if !cell.isHidden { cell.isHidden = true }
        }
        /// Validate every changed native segment before the first replacement, then
        /// register one undo group for the accepted event. Text already inserted by
        /// NSTextView is not inserted again. Focus effects use actual first responders.
        @discardableResult public func apply(_ event: UIDateSegments.Event) -> Bool {
            guard !removed else { return false }
            // A native resignation may commit marked text. Do not transfer focus
            // inside a silent model transaction while that commit is outstanding.
            if isComposing,
                event.effects.contains(where: {
                    if case .focus = $0 { return true }
                    return false
                })
            {
                return false
            }
            var edits: [(DateSegmentTextView, UIFormattedEdit)] = []
            for effect in event.effects {
                guard case .edit(let segment, let edit) = effect, let cell = cells[segment] else { continue }
                guard edit.accepted, !cell.hasMarkedText() else { return false }
                if cell.string != edit.text {
                    guard cell.isEditable,
                        cell.shouldChangeText(
                            in: NSRange(location: 0, length: cell.string.utf16.count), replacementString: edit.text)
                    else { return false }
                    edits.append((cell, edit))
                }
            }
            silentDepth += 1
            defer { silentDepth -= 1 }
            let undo = host?.window?.undoManager
            if !edits.isEmpty { undo?.beginUndoGrouping() }
            for (cell, edit) in edits { cell.replaceApproved(edit) }
            if !edits.isEmpty { undo?.endUndoGrouping() }
            for effect in event.effects {
                if case .focus(let segment, let selectAll) = effect { focus(segment, selectAll: selectAll) }
            }
            return true
        }
        public func focus(_ segment: UIDateSegments.Segment, selectAll: Bool = true) {
            guard !removed, let cell = cells[segment], !cell.isHiddenOrHasHiddenAncestor, cell.isSelectable,
                let window = host?.window
            else { return }
            if window.firstResponder !== cell { _ = window.makeFirstResponder(cell) }
            if selectAll { cell.setSelectedRange(NSRange(location: 0, length: cell.string.utf16.count)) }
            cell.scrollRangeToVisible(cell.selectedRange())
        }
        public func remove() {
            guard !removed else { return }
            silentDepth += 1
            if focusedSegment != nil { host?.window?.makeFirstResponder(host) }
            for cell in cells.values {
                cell.increment = nil
                cell.command = nil
                cell.inserted = nil
                cell.pasted = nil
                cell.changed = nil
                cell.composition = nil
                cell.focused = nil
                cell.readPasteboard = { nil }
                cell.removeFromSuperview()
            }
            cells.removeAll()
            clip.removeFromSuperview()
            removed = true
            silentDepth -= 1
        }
        /// Cell callbacks hold the owner weakly and go quiet during silent model
        /// transactions. The body receives the owner so it never captures `self`.
        private func relay<each Argument, Result>(
            _ silent: Result, _ body: @escaping (NativeDateSegments, repeat each Argument) -> Result
        ) -> (repeat each Argument) -> Result {
            { [weak self] (argument: repeat each Argument) in
                guard let self, self.silentDepth == 0 else { return silent }
                return body(self, repeat each argument)
            }
        }
        private func makeCell(_ segment: UIDateSegments.Segment) -> DateSegmentTextView {
            let cell = DateSegmentTextView(frame: .zero)
            cell.isHidden = true
            cell.drawsBackground = false
            cell.isRichText = false
            cell.isFieldEditor = true
            cell.allowsUndo = true
            cell.isAutomaticQuoteSubstitutionEnabled = false
            cell.isAutomaticDashSubstitutionEnabled = false
            cell.isAutomaticTextReplacementEnabled = false
            cell.isAutomaticTextCompletionEnabled = false
            cell.isContinuousSpellCheckingEnabled = false
            cell.isAutomaticSpellingCorrectionEnabled = false
            cell.textContainerInset = .zero
            cell.textContainer?.lineFragmentPadding = 0
            cell.textContainer?.maximumNumberOfLines = 1
            cell.alignment = .center
            cell.setAccessibilityRole(.textField)
            cell.readPasteboard = readPasteboard
            cell.inserted = relay((), { $0.insert?($1, segment, $2) })
            cell.pasted = relay((), { $0.paste?($1, segment) })
            cell.changed = relay((), { $0.nativeValueChanged?($1, segment, $2) })
            cell.composition = relay((), { $0.compositionChanged?(segment, $1) })
            cell.focused = relay((), { $0.focusChanged?($1 ? segment : nil) })
            cell.command = relay(
                false,
                { owner, code, flags, marked in
                    if code == 48, !marked, flags.intersection([.command, .control, .option]).isEmpty {
                        owner.navigate?(segment, flags.contains(.shift))
                        return owner.navigate != nil
                    }
                    let keys: [UInt16: UIDateSegments.Key] = [
                        123: .left, 124: .right, 126: .up, 125: .down, 116: .pageUp, 121: .pageDown, 115: .home,
                        119: .end, 51: .backspace, 117: .delete,
                    ]
                    guard let key = keys[code] else { return false }
                    var modifiers: UICompositeModifiers = []
                    if flags.contains(.command) { modifiers.insert(.command) }
                    if flags.contains(.control) { modifiers.insert(.control) }
                    if flags.contains(.option) { modifiers.insert(.option) }
                    if flags.contains(.shift) { modifiers.insert(.shift) }
                    return owner.key?(key, segment, modifiers, marked) ?? false
                })
            cell.increment = relay(false, { $0.key?($1 ? .up : .down, segment, [], false) ?? false })
            clip.addSubview(cell)
            cells[segment] = cell
            return cell
        }
    }

    @MainActor private final class DateSegmentClipView: NSView {
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard !isHidden, let superview, bounds.contains(convert(point, from: superview)) else { return nil }
            return super.hitTest(point)
        }
    }

    /// A real NSTextInputClient owns composition, selection, validation and undo.
    /// Only committed insertText/paste and editing commands reach the shared model.
    @MainActor private final class DateSegmentTextView: NSTextView {
        var inserted: ((String, Bool) -> Void)?, changed: ((String, Bool) -> Void)?
        var pasted: ((String) -> Void)?, composition: ((Bool) -> Void)?, focused: ((Bool) -> Void)?
        var command: ((UInt16, NSEvent.ModifierFlags, Bool) -> Bool)?, increment: ((Bool) -> Bool)?
        var readPasteboard: () -> String? = { nil }
        private final class StepState: @unchecked Sendable {
            let lock = NSLock()
            var enabled = false
            var frame = NSRect.zero
        }
        nonisolated private let stepState = StepState()
        var stepEnabled = true {
            didSet { stepState.lock.withLock { stepState.enabled = stepEnabled && !hasMarkedText() } }
        }
        private var nativeDepth = 0, lastText = "", lastMarked = false
        private var placedFont = 0.0, placedInk: Ink?, placedAlpha = 1.0
        private var placedLineHeight: CGFloat = 0
        func place(fontSize: Double, ink: Ink, alpha: Double) {
            guard fontSize.isFinite, fontSize > 0, [ink.r, ink.g, ink.b, ink.a, alpha].allSatisfy(\.isFinite) else {
                return
            }
            if placedFont != fontSize {
                font = .monospacedDigitSystemFont(ofSize: fontSize, weight: .regular)
                placedFont = fontSize
                if let font {
                    placedLineHeight =
                        layoutManager?.defaultLineHeight(for: font) ?? (font.ascender - font.descender + font.leading)
                }
            }
            if placedInk != ink {
                let color = NSColor(calibratedRed: ink.r, green: ink.g, blue: ink.b, alpha: ink.a)
                textColor = color
                insertionPointColor = .clear
                selectedTextAttributes = [.foregroundColor: color, .backgroundColor: NSColor.clear]
                placedInk = ink
            }
            let inset = NSSize(width: 0, height: max(0, (bounds.height - placedLineHeight) / 2))
            if textContainerInset != inset { textContainerInset = inset }
            let next = min(1, max(0, alpha))
            if placedAlpha != next {
                alphaValue = next
                placedAlpha = next
            }
        }
        func synchronize(_ value: String) {
            guard !hasMarkedText() else { return }
            nativeDepth += 1
            defer { nativeDepth -= 1 }
            if string != value { string = value }
            lastText = value
            lastMarked = false
        }
        func replaceApproved(_ edit: UIFormattedEdit) {
            nativeDepth += 1
            defer { nativeDepth -= 1 }
            breakUndoCoalescing()
            replaceCharacters(in: NSRange(location: 0, length: string.utf16.count), with: edit.text)
            didChangeText()
            let start = min(string.utf16.count, max(0, edit.selection.location))
            let count = min(max(0, edit.selection.length), string.utf16.count - start)
            setSelectedRange(NSRange(location: start, length: count))
            lastText = string
            lastMarked = hasMarkedText()
            breakUndoCoalescing()
        }
        override func insertText(_ value: Any, replacementRange: NSRange) {
            guard isEditable else { return }
            let text = (value as? String) ?? (value as? NSAttributedString)?.string ?? ""
            // Committed text is interpreted by the shared formatter first. Its
            // accepted replacement is the native edit, so ignored letters create
            // neither transient glyphs nor an extra undo entry. Marked composition
            // is finalized by AppKit before the semantic commit is reported.
            if hasMarkedText() || inserted == nil {
                nativeDepth += 1
                super.insertText(value, replacementRange: replacementRange)
                nativeDepth -= 1
                lastText = string
            }
            observeComposition()
            inserted?(text, hasMarkedText())
        }
        override func setMarkedText(_ value: Any, selectedRange: NSRange, replacementRange: NSRange) {
            nativeDepth += 1
            super.setMarkedText(value, selectedRange: selectedRange, replacementRange: replacementRange)
            nativeDepth -= 1
            observeComposition()
        }
        override func unmarkText() {
            nativeDepth += 1
            super.unmarkText()
            nativeDepth -= 1
            if nativeDepth == 0 {
                observeComposition()
                if !hasMarkedText(), string != lastText {
                    lastText = string
                    changed?(string, false)
                }
            }
        }
        override func paste(_ sender: Any?) {
            guard isEditable, !hasMarkedText(), let value = readPasteboard() else { return }
            pasted?(value)
        }
        override func didChangeText() {
            super.didChangeText()
            guard nativeDepth == 0 else { return }
            observeComposition()
            if string != lastText {
                lastText = string
                changed?(string, hasMarkedText())
            }
        }
        private func observeComposition() {
            let marked = hasMarkedText()
            stepState.lock.withLock { stepState.enabled = stepEnabled && !marked }
            if marked != lastMarked {
                lastMarked = marked
                composition?(marked)
            }
        }
        private func semanticDeletion() -> Bool {
            guard nativeDepth == 0, isEditable, !hasMarkedText() else { return false }
            // Non-keyboard deletion uses source InputEvent's delete/back behavior;
            // the physical forward-delete key is handled separately in keyDown.
            return command?(51, [], false) ?? false
        }
        override func cut(_ sender: Any?) {
            if nativeDepth == 0, isEditable, !hasMarkedText(), command != nil {
                super.copy(sender)
                if semanticDeletion() { return }
            }
            super.cut(sender)
        }
        override func delete(_ sender: Any?) { if !semanticDeletion() { super.delete(sender) } }
        override func deleteBackward(_ sender: Any?) { if !semanticDeletion() { super.deleteBackward(sender) } }
        override func deleteForward(_ sender: Any?) { if !semanticDeletion() { super.deleteForward(sender) } }
        override func deleteWordBackward(_ sender: Any?) { if !semanticDeletion() { super.deleteWordBackward(sender) } }
        override func deleteWordForward(_ sender: Any?) { if !semanticDeletion() { super.deleteWordForward(sender) } }
        override func deleteToBeginningOfLine(_ sender: Any?) {
            if !semanticDeletion() { super.deleteToBeginningOfLine(sender) }
        }
        override func deleteToEndOfLine(_ sender: Any?) { if !semanticDeletion() { super.deleteToEndOfLine(sender) } }
        override func deleteToBeginningOfParagraph(_ sender: Any?) {
            if !semanticDeletion() { super.deleteToBeginningOfParagraph(sender) }
        }
        override func deleteToEndOfParagraph(_ sender: Any?) {
            if !semanticDeletion() { super.deleteToEndOfParagraph(sender) }
        }
        override func deleteBackwardByDecomposingPreviousCharacter(_ sender: Any?) {
            if !semanticDeletion() { super.deleteBackwardByDecomposingPreviousCharacter(sender) }
        }
        override func deleteToMark(_ sender: Any?) { if !semanticDeletion() { super.deleteToMark(sender) } }
        override func keyDown(with event: NSEvent) {
            if command?(event.keyCode, event.modifierFlags, hasMarkedText()) == true { return }
            super.keyDown(with: event)
        }
        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted {
                setSelectedRange(NSRange(location: 0, length: string.utf16.count))
                focused?(true)
            }
            return accepted
        }
        override func resignFirstResponder() -> Bool {
            let accepted = super.resignFirstResponder()
            if accepted {
                observeComposition()
                if !hasMarkedText(), string != lastText {
                    lastText = string
                    changed?(string, false)
                }
                focused?(false)
            }
            return accepted
        }
        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            setSelectedRange(NSRange(location: 0, length: string.utf16.count))
        }
        func updateAccessibilityFrame(_ frame: NSRect) { stepState.lock.withLock { stepState.frame = frame } }
        nonisolated override func accessibilityFrame() -> NSRect { stepState.lock.withLock { stepState.frame } }
        nonisolated private func accessibilityStep(_ positive: Bool) -> Bool {
            guard stepState.lock.withLock({ stepState.enabled }) else { return false }
            Task { @MainActor [weak self] in
                guard let self, self.stepEnabled, !self.hasMarkedText(), !self.isHidden else { return }
                _ = self.increment?(positive)
            }
            return true
        }
        nonisolated override func accessibilityPerformIncrement() -> Bool { accessibilityStep(true) }
        nonisolated override func accessibilityPerformDecrement() -> Bool { accessibilityStep(false) }
    }
#endif
