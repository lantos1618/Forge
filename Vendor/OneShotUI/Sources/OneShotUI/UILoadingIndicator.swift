import Foundation

/// Loading has its own symbol. Refresh arrows remain actions, never spinners.
public enum UILoadingIndicator {
    public static func angle(at time: Double, reduceMotion: Bool = false) -> Double {
        guard !reduceMotion, time.isFinite else { return 0 }
        return time.truncatingRemainder(dividingBy: 0.9) / 0.9 * 2 * Double.pi
    }
    public static func draw<List: ControlDrawing>(
        in rect: Rect, ink: Ink = .muted, at time: Double = 0, reduceMotion: Bool = false,
        into list: inout List
    ) {
        guard rect.width > 0, rect.height > 0 else { return }
        list.commands.append(
            .rotatedIcon(rect, .spinner, ink, angle(at: time, reduceMotion: reduceMotion)))
    }
    /// Only visible spinners request another frame.
    @discardableResult public static func animate(
        _ commands: inout [DrawCommand], in viewport: Rect, at time: Double,
        reduceMotion: Bool = false
    ) -> Bool {
        var clips = DisplayClipStack(viewport: viewport)
        var animating = false
        let angle = angle(at: time, reduceMotion: reduceMotion)
        for index in commands.indices {
            clips.consume(commands[index])
            guard case .rotatedIcon(let rect, .spinner, let ink, _) = commands[index] else {
                continue
            }
            let visible = rect.clipped(to: clips.current)
            let shown = visible.width > 0 && visible.height > 0 && ink.a > 0
            commands[index] = .rotatedIcon(rect, .spinner, ink, shown ? angle : 0)
            if shown, !reduceMotion, time.isFinite { animating = true }
        }
        return animating
    }
}
