import Foundation

extension UIAICanvas {
    /// Scroll the requested real code line into its prepared pane. The host
    /// still has to accept a canvas responder before calling focus(_:at:).
    @discardableResult public mutating func prepareFocus(id value: String, at time: Double) -> Bool {
        guard accepts(time), visible, view == .code, edit == nil, value.hasPrefix(prefix + ".line."),
            let line = Int(value.dropFirst((prefix + ".line.").count)), shownLines.indices.contains(line),
            let body = layout?.documentBody
        else { return false }
        lastTime = time
        let top = 12 + Double(line) * lineHeight
        let bottom = top + lineHeight
        if top < codeVertical {
            codeVertical = top
        } else if bottom > codeVertical + body.height {
            codeVertical = max(0, bottom - body.height)
        }
        codeVertical = min(maximumCodeVertical(in: body), max(0, codeVertical))
        effects.append(.reveal(Rect(body.x, body.y + top - codeVertical, body.width, lineHeight)))
        effects.append(.focus(id: value, selectAll: false))
        changed()
        return true
    }
}
