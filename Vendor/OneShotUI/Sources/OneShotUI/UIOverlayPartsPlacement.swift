import Foundation

extension UIOverlayParts {
    /// Source fitPanel flip decision and cross-axis clamp. FloatingPanel locks
    /// the chosen side for one open lifetime; Tooltip may remeasure each frame.
    public struct Placement: Sendable {
        public let rect: Rect, side: UIFloatingSide, fits: Bool
        public init(
            anchor: Rect, width: Double, height: Double, viewport: Rect, side: UIFloatingSide, align: Align = .center,
            gap: Double? = nil, lock: Bool = false
        ) {
            let v = viewport.inset(8)
            let w = min(max(0, width), v.width)
            let h = min(max(0, height), v.height)
            let vertical = side == .top || side == .bottom
            let opposite: UIFloatingSide =
                switch side {
                case .top: .bottom
                case .bottom: .top
                case .left: .right
                case .right: .left
                }
            func room(_ edge: UIFloatingSide) -> Double {
                switch edge {
                case .top: anchor.y - v.y
                case .bottom: v.y + v.height - anchor.y - anchor.height
                case .left: anchor.x - v.x
                case .right: v.x + v.width - anchor.x - anchor.width
                }
            }
            let distance = gap.flatMap { $0.isFinite ? max(0, $0) : nil } ?? (side == .bottom ? 6 : 8)
            let need = (vertical ? h : w) + distance
            let here = need <= room(side)
            let there = need <= room(opposite)
            let edge = lock || here ? side : (there || room(opposite) > room(side) ? opposite : side)
            func along(_ lo: Double, _ hi: Double, _ length: Double) -> Double {
                align == .start ? lo : (align == .end ? hi - length : (lo + hi - length) / 2)
            }
            let x: Double
            let y: Double
            if vertical {
                x = max(v.x, min(v.x + v.width - w, along(anchor.x, anchor.x + anchor.width, w)))
                y = edge == .bottom ? anchor.y + anchor.height + distance : anchor.y - distance - h
            } else {
                x = edge == .right ? anchor.x + anchor.width + distance : anchor.x - distance - w
                y = max(v.y, min(v.y + v.height - h, along(anchor.y, anchor.y + anchor.height, h)))
            }
            // Native floating surfaces cannot scroll their page into view. Keep
            // the resolved surface within the viewport when neither side fits.
            rect = Rect(max(v.x, min(v.x + v.width - w, x)), max(v.y, min(v.y + v.height - h, y)), w, h)
            self.side = edge
            fits = here || there
        }
    }
}
