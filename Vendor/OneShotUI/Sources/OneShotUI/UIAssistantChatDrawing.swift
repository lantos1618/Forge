import Foundation

public enum UIAssistantChatDrawing {
    /// Group opacity preserves all primitive types, including code syntax and
    /// chart area triangles. Visible 512pt tiles keep native rasters bounded.
    public static func append<L: ControlDrawing>(
        _ source: DrawingList<L.Action>, id: String, revision: UInt64, bounds: Rect, viewport: Rect,
        opacity: Double = 1, y: Double = 0, into list: inout L
    ) {
        guard bounds.width > 0, bounds.height > 0, opacity > 0 else { return }
        if opacity == 1, y == 0 {
            list.commands += source.commands
            list.hits += source.hits
            return
        }
        let local = source.commands.map { UIComposableAccordionCommands.translated($0, x: -bounds.x, y: -bounds.y) }
        let moved = Rect(bounds.x, bounds.y + y, bounds.width, bounds.height)
        list.commands += UIComposableAccordionCommands.tiles(
            local, id: id, revision: revision, in: moved, visible: viewport, opacity: opacity)
        for var hit in source.hits {
            hit.rect = Rect(hit.rect.x, hit.rect.y + y, hit.rect.width, hit.rect.height).clipped(to: viewport)
            if hit.rect.width > 0, hit.rect.height > 0 { list.hits.append(hit) }
        }
    }
}
