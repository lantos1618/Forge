import AppKit
import OneShotUI
import SwiftUI

/// A horizontal code editor keeps a single component on one line. Standard
/// macOS text editing commands remain available inside the editor.
struct SourceEditor: NSViewRepresentable {
    @Binding var source: String
    func makeCoordinator() -> Delegate { Delegate(self) }
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        let v = NSTextView(frame: scroll.bounds)
        v.isRichText = false
        v.isEditable = true
        v.isSelectable = true
        v.allowsUndo = true
        v.isAutomaticQuoteSubstitutionEnabled = false
        v.isAutomaticDashSubstitutionEnabled = false
        v.isAutomaticTextReplacementEnabled = false
        v.isAutomaticSpellingCorrectionEnabled = false
        v.isContinuousSpellCheckingEnabled = false
        v.isGrammarCheckingEnabled = false
        v.drawsBackground = false
        v.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        v.defaultParagraphStyle = paragraph
        v.insertionPointColor = .white
        v.textContainerInset = .init(width: 6, height: 10)
        v.minSize = NSSize(width: 0, height: 0)
        v.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        v.isVerticallyResizable = true
        v.isHorizontallyResizable = true
        v.textContainer?.containerSize = v.maxSize
        v.textContainer?.widthTracksTextView = false
        v.autoresizingMask = [.width]
        scroll.documentView = v
        v.string = source
        v.delegate = context.coordinator
        context.coordinator.color(v)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let v = scroll.documentView as? NSTextView, v.string != source else { return }
        let old = v.selectedRange().location
        v.string = source
        context.coordinator.color(v)
        v.setSelectedRange(NSRange(location: min(old, (source as NSString).length), length: 0))
    }
    final class Delegate: NSObject, NSTextViewDelegate {
        var parent: SourceEditor
        init(_ p: SourceEditor) { parent = p }
        func textDidChange(_ notification: Notification) {
            guard let v = notification.object as? NSTextView else { return }
            parent.source = v.string
            color(v)
        }
        func color(_ v: NSTextView) {
            guard let lm = v.layoutManager else { return }
            let text = v.string
            let range = NSRange(text.startIndex..., in: text)
            lm.addTemporaryAttribute(.foregroundColor, value: NSColor.white, forCharacterRange: range)
            var offset = 0
            for line in text.components(separatedBy: "\n") {
                for token in UICodeTabs.highlight(line, language: .ts) {
                    let span = NSRange(location: offset, length: token.text.utf16.count)
                    offset += span.length
                    let colour: NSColor
                    switch token.ink.role {
                    case .danger, .keyword: colour = NSColor(red: 0.83, green: 0.72, blue: 1, alpha: 1)
                    case .success, .syntaxString, .string:
                        colour = NSColor(red: 0.55, green: 0.83, blue: 0.73, alpha: 1)
                    case .accent, .function: colour = NSColor(red: 0.56, green: 0.79, blue: 1, alpha: 1)
                    case .syntaxNumber, .number: colour = NSColor(red: 1, green: 0.74, blue: 0.48, alpha: 1)
                    case .muted, .comment: colour = NSColor(red: 0.59, green: 0.66, blue: 0.72, alpha: 1)
                    default: continue
                    }
                    lm.addTemporaryAttribute(.foregroundColor, value: colour, forCharacterRange: span)
                }
                offset += 1
            }
        }
    }
}
