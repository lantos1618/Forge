import Foundation

extension UIDataGridView {
    struct Ghost: Sendable {
        var node: String, rect: Rect, commands: [DrawCommand], revision: UInt64, grabX, grabY: Double
    }
    mutating func captureGhost(node: String, x: Double, y: Double) {
        guard let rect = blockRects[node], rect.width > 0, rect.height > 0 else { return }
        var buffer = DrawingList<ControlAction>(width: rect.width, height: rect.height)
        buffer.commands.append(.rounded(rect, 6, .panel))
        for surface in surfaces where rect.contains(surface.rect) {
            buffer.commands.append(.rounded(surface.rect, surface.radius, surface.ink))
        }
        for button in buttons where rect.contains(button.rect) {
            UIDataGridDrawing.buttonDraw(button, view: self, focused: nil, hovered: nil, into: &buffer)
        }
        for field in fields where rect.contains(field.rect) {
            UIDataGridDrawing.fieldDraw(field, view: self, focused: nil, nativeInputs: [], into: &buffer)
        }
        var local = DrawingList<ControlAction>(width: rect.width, height: rect.height)
        UIFeedbackDrawing.append(
            buffer, dx: -rect.x, dy: -rect.y, interactive: false, clip: Rect(0, 0, rect.width, rect.height),
            into: &local)
        ghost = .init(
            node: node, rect: rect, commands: local.commands, revision: UIDataGridDrawing.fingerprint(local.commands),
            grabX: x - rect.x, grabY: y - rect.y)
    }
    var ghostDestination: Rect? {
        guard let ghost else { return nil }
        if let landing {
            let t = reducedMotion ? 1 : UIFeedbackCurve.easeOut.value(min(1, max(0, (lastTime - landing.at) / 0.2)))
            return Rect.mix(landing.from, landing.to, t)
        }
        guard let point = dragPoint else { return ghost.rect }
        let scale = reducedMotion ? 1.0 : 1.03
        return Rect(
            point.0 - ghost.grabX - (scale - 1) * ghost.rect.width / 2,
            point.1 - ghost.grabY - (scale - 1) * ghost.rect.height / 2, ghost.rect.width * scale,
            ghost.rect.height * scale)
    }
    mutating func advanceEdge(at time: Double) {
        guard visible, blockDragging, let point = dragPoint, let deadline = edgeDeadline, time >= deadline else {
            return
        }
        edgeDeadline = time + 1.0 / 60
        func step(_ distance: Double) -> Double { max(1, (min(1, (44 - distance) / 44) * 14).rounded()) }
        if point.1 < viewport.y + 56 {
            pending.append(.reveal(Rect(point.0, viewport.y - step(point.1 - viewport.y - 12), 1, 1)))
        } else if point.1 > viewport.y + viewport.height - 56 {
            pending.append(
                .reveal(
                    Rect(
                        point.0, viewport.y + viewport.height + step(viewport.y + viewport.height - 12 - point.1), 1, 1)
                ))
        } else {
            edgeDeadline = nil
        }
    }
    mutating func rebuildGroupCache() {
        guard groupGeometryRevision != model.geometryRevision || groupSelectionRevision != model.selectionRevision
        else { return }
        groupSelected = [:]
        groupSummaries = [:]
        for row in model.projection.displayRows {
            if case .group(let group) = row {
                groupSelected[group.value] = group.rows.allSatisfy { model.isSelected($0.key) }
                groupSummaries[group.value] =
                    group.summary
                    ?? model.columns.filter { $0.kind == .number }.map {
                        $0.label + " " + UIDataGrid.groupedNumber(group.sums[$0.key] ?? 0)
                    }.joined(separator: " · ")
            }
        }
        groupGeometryRevision = model.geometryRevision
        groupSelectionRevision = model.selectionRevision
    }
    mutating func buildSkeletons() {
        skeletons = []
        guard let layout, model.loading else { return }
        shimmerProgress =
            reducedMotion ? 0 : UIFeedbackCurve.ease.value(lastTime.truncatingRemainder(dividingBy: 1.3) / 1.3)
        let empty = model.projection.displayRows.isEmpty
        let count =
            empty
            ? max(3, min(10, Int(min(11, max(0, floor(model.maxHeight / actualRowHeight)))) - 1))
            : (model.infinite && model.hasMore ? 3 : 0)
        guard count > 0 else { return }
        let start =
            empty ? layout.rowsViewport.y : layout.grid.y + actualRowHeight + (prefix.starts.last ?? 0) - verticalScroll
        for row in 0..<count {
            let y = start + Double(row) * actualRowHeight
            for (index, column) in layout.columns.enumerated() {
                let portion = index % 3 == 0 ? 0.75 : index % 3 == 1 ? 0.5 : 2.0 / 3
                let width = max(0, column.width - 20) * portion
                let numeric = model.column(column.key)?.kind == .number
                let x = numeric ? column.rect.x + column.width - 10 - width : column.rect.x + 10
                let clip = Rect(column.clip.x, layout.rowsViewport.y, column.clip.width, layout.rowsViewport.height)
                let bone = Rect(x, y + (actualRowHeight - 12) / 2, width, 12).clipped(to: clip)
                if bone.width > 0, bone.height > 0 { skeletons.append(bone) }
            }
        }
    }
    public var headerDropIndicator: Rect? {
        guard let target = headerDrop, let column = layout?.columns.first(where: { $0.key == target.0 }) else {
            return nil
        }
        return Rect(column.rect.x + (target.1 ? column.rect.width - 2 : 0), column.rect.y, 2, column.rect.height)
    }
    public mutating func undoDelete(generation: UInt64, at time: Double) -> Bool {
        guard accepts(time), available else { return false }
        lastTime = time
        let before = model.revision
        model.undoDelete(generation: generation)
        let result = model.revision != before
        collect()
        refresh()
        return result
    }
}
