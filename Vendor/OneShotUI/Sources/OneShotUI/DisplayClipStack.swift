/// Logical display-list clipping shared by visibility and accessibility passes.
/// Rounded clips use their bounding rectangle; rasterization owns corner masks.
public struct DisplayClipStack: Sendable {
    private var rectangles: [Rect]

    public init(viewport: Rect) {
        rectangles = [viewport]
    }

    public var current: Rect { rectangles[rectangles.count - 1] }

    public mutating func consume(_ command: DrawCommand) {
        switch command {
        case .clip(let rect), .clipRounded(let rect, _):
            rectangles.append(rect.clipped(to: current))
        case .unclip:
            if rectangles.count > 1 { rectangles.removeLast() }
        default:
            break
        }
    }
}
