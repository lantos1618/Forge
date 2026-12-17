import Foundation

/// Viewport-bounded cached tiles retain group opacity for every command kind,
/// including images, while keeping arbitrary panels within native raster limits.
/// Translation happens during prepare; warm draw only replays prepared layers.
enum UIComposableAccordionCommands {
    static func tiles(
        _ commands: [DrawCommand], id: String, revision: UInt64, in bounds: Rect, visible: Rect, opacity: Double
    ) -> [DrawCommand] {
        let clip = bounds.clipped(to: visible)
        guard clip.width > 0, clip.height > 0, opacity > 0 else { return [] }
        // 512pt tiles fit the renderer's 4096px axis limit at up to 8x scale.
        let side = 512.0
        let firstColumn = max(0, Int(floor((clip.x - bounds.x) / side)))
        let lastColumn = max(0, Int(ceil((clip.x + clip.width - bounds.x) / side)) - 1)
        let firstRow = max(0, Int(floor((clip.y - bounds.y) / side)))
        let lastRow = max(0, Int(ceil((clip.y + clip.height - bounds.y) / side)) - 1)
        var result: [DrawCommand] = []
        for row in firstRow...lastRow {
            for column in firstColumn...lastColumn {
                let x = Double(column) * side
                let y = Double(row) * side
                let w = min(side, bounds.width - x)
                let h = min(side, bounds.height - y)
                guard w > 0, h > 0 else { continue }
                let tile = Rect(bounds.x + x, bounds.y + y, w, h)
                let local: [DrawCommand] =
                    [.clip(Rect(0, 0, w, h))] + commands.map { translated($0, x: -x, y: -y) } + [.unclip]
                result.append(
                    .layer(
                        .init(
                            id: id + ".tile.\(column).\(row)", revision: revision, width: w, height: h, in: tile,
                            opacity: opacity, commands: local)))
            }
        }
        return result
    }

    static func translated(_ command: DrawCommand, x: Double, y: Double) -> DrawCommand {
        command.mapRects(
            { Rect($0.x + x, $0.y + y, $0.width, $0.height) }, point: { .init($0.x + x, $0.y + y) }, length: { $0 })
    }
}
