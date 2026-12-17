struct UIPlotBands {
    let plot: Rect
    let count: Int

    func rect(at index: Int) -> Rect {
        let left = edge(index)
        return Rect(left, plot.y, max(0, edge(index + 1) - left), plot.height)
    }

    func index(x: Double, y: Double) -> Int? {
        guard count > 0, plot.width > 0, plot.height > 0, x.isFinite, y.isFinite, plot.contains(x, y) else {
            return nil
        }
        var low = 0
        var high = count - 1
        while low < high {
            let middle = low + (high - low) / 2
            if x < edge(middle + 1) { high = middle } else { low = middle + 1 }
        }
        return low
    }

    private func edge(_ index: Int) -> Double {
        if index == count { return plot.x + plot.width }
        let scaled = plot.width * Double(index)
        let offset = scaled.isFinite ? scaled / Double(count) : plot.width * (Double(index) / Double(count))
        return plot.x + offset
    }
}

extension ControlDrawing {
    mutating func drawLeadingGridLine(at y: Double, label: String, plot: Rect, bounds: Rect) {
        commands.append(.line(plot.x, y, plot.x + plot.width, y, 0.5, .line))
        commands.append(.rightText(Rect(bounds.x, y - 6, max(0, plot.x - bounds.x - 6), 14), label, 9, .muted, false))
    }
}
