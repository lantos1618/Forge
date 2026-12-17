import Foundation

extension UIMegaMenu {
    /// Exact source megaStep scoring, preserving its overlap/4pt/2pt tolerances.
    public static func spatialStep(rects: [Rect], from index: Int, key: UICompositeKey) -> Int? {
        guard rects.indices.contains(index), [UICompositeKey.up, .down, .left, .right].contains(key) else { return nil }
        let r = rects[index]
        let cx = r.x + r.width / 2
        let cy = r.y + r.height / 2
        var best: Int?
        var score = Double.infinity
        for (i, b) in rects.enumerated() where i != index {
            let x = b.x + b.width / 2
            let y = b.y + b.height / 2
            let sameRow = b.y < r.y + r.height - 2 && b.y + b.height > r.y + 2
            let ok: Bool
            switch key {
            case .down: ok = b.y >= r.y + r.height - 2
            case .up: ok = b.y + b.height <= r.y + 2
            case .right: ok = x > cx + 1 && b.x >= r.x + 4 && (sameRow || b.x >= r.x + r.width - 2)
            case .left: ok = x < cx - 1 && b.x + b.width <= r.x + r.width - 4 && (sameRow || b.x + b.width <= r.x + 2)
            default: ok = false
            }
            guard ok else { continue }
            let vertical = key == .up || key == .down
            let s = vertical ? abs(y - cy) + 2 * abs(b.x - r.x) : abs(x - cx) + 2 * abs(y - cy)
            if s < score {
                score = s
                best = i
            }
        }
        return best
    }
    @discardableResult public mutating func key(
        _ key: UICompositeKey, focused: String?, at time: Double, modifiers: UICompositeModifiers = [],
        editing: Bool = false
    ) -> Bool {
        guard accepts(time), visible, !editing, !modifiers.reservesNavigation, let focused,
            let control = control(for: focused)
        else { return false }
        lastTime = time
        if key == .escape, current != nil {
            outside(at: time, escape: true, focusInside: true)
            refresh()
            return true
        }
        if key == .enter || key == .space {
            return activate(focused, at: time, activation: key == .space ? .space : .enter, modifiers: modifiers)
        }
        switch control {
        case .top(let index):
            guard !items.isEmpty else { return false }
            let destination: Int?
            switch key {
            case .left: destination = (index + items.count - 1) % items.count
            case .right: destination = (index + 1) % items.count
            case .home: destination = 0
            case .end: destination = items.count - 1
            default: destination = nil
            }
            if let destination {
                requestFocus(.top(destination))
                refresh()
                return true
            }
            if key == .down || key == .up, items[index].panel != nil {
                pendingEntry = (index, key == .up)
                open(index, at: time)
                refresh()
                return true
            }
        case .link(let index, let value):
            guard current == index, let links = content[index]?.links,
                let from = links.firstIndex(where: { $0.id == value }), !links.isEmpty
            else { return false }
            switch key {
            case .home: requestFocus(.link(index, links[0].id))
            case .end: requestFocus(.link(index, links[links.count - 1].id))
            case .left, .right, .up, .down:
                if let next = Self.spatialStep(rects: links.map(\.rect), from: from, key: key) {
                    requestFocus(.link(index, links[next].id))
                } else if key == .up {
                    requestFocus(.top(index))
                } else if key == .left || key == .right {
                    requestFocus(.top((index + (key == .right ? 1 : items.count - 1)) % items.count))
                }
            default: return false
            }
            refresh()
            return true
        case .action: break
        }
        return false
    }
}
