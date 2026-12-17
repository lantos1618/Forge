import Foundation

extension UIMegaMenu {
    /// Reveal a logical native Tab destination without claiming responder
    /// acceptance. Hidden content is never promoted to a live focus target.
    @discardableResult public mutating func prepareFocus(id value: String, at time: Double) -> Bool {
        guard accepts(time), visible, available, let control = control(for: value) else { return false }
        if case .link(let index, _) = control, index != current { return false }
        if case .action = control, viewport.width < 640 { return false }
        lastTime = time
        requestFocus(control)
        refresh()
        return true
    }
}
