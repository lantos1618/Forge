import Foundation

extension UIModelComparison {
    public func draw<L: ControlDrawing>(
        id: String = "ai.comparison", focused: String? = nil, hovered: String? = nil, into list: inout L
    ) {
        guard visible, !disposed, let g = layout else { return }
        let start = list.hits.count
        let focus = focused ?? focusedID
        list.commands.append(.clip(g.bounds))
        list.commands.append(.rounded(g.prompt, 8, .raised))
        list.text("Prompt", g.promptLabel.x, g.promptLabel.y, g.promptLabel.width, size: 12, ink: .muted)
        for (i, line) in promptLines.enumerated() {
            list.commands.append(
                .styledText(
                    Rect(g.promptText.x, g.promptText.y + Double(i) * 20, g.promptText.width, 20),
                    [.init(line, .text, style: .init(bold: true))], 13, false))
        }
        UIControls.button(
            runLabel, in: g.run, variant: .primary,
            state: focus == id + ".run" ? .focused : (hovered == id + ".run" ? .hovered : .normal), action: .choose,
            value: id + ".run", into: &list)
        list.commands.append(.clipRounded(g.answers, 10))
        list.fill(g.answers, .panel)
        let paintOrder = g.columns.filter { $0.index != winner } + g.columns.filter { $0.index == winner }
        for column in paintOrder {
            let i = column.index
            let m = models[i]
            let s = streams[i]
            guard visibleColumns.contains(i), columnCommands.indices.contains(i) else { continue }
            let scale = winner == i && !reducedMotion ? winnerScale : 1
            let r = column.bounds
            func transform(_ f: Rect) -> Rect {
                Rect(
                    r.x + r.width / 2 + (f.x - r.x - r.width / 2) * scale,
                    r.y + r.height / 2 + (f.y - r.y - r.height / 2) * scale, f.width * scale, f.height * scale)
            }
            let destination = transform(r)
            if winner == i {
                list.fill(destination, .success.opacity(0.06))
                list.commands.append(.roundedStroke(destination.inset(0.75), 0, 1.5, .success))
                list.commands.append(.roundedStroke(destination.inset(-2), 0, 3, .success.opacity(0.12)))
            }
            if i > 0 {
                if g.stacked || i % 3 == 0 {
                    list.commands.append(.line(r.x, r.y, r.x + r.width, r.y, 1, .line))
                } else {
                    list.commands.append(.line(r.x, r.y, r.x, r.y + r.height, 1, .line))
                }
            }
            list.commands.append(
                .layer(
                    .init(
                        id: id + ".column.\(i)", revision: layerRevision, width: r.width, height: r.height,
                        in: destination, commands: columnCommands[i])))
            let voteID = id + ".vote.\(i)"
            let vote = transform(column.vote)
            if winner == i { list.commands.append(.rounded(vote, 6, .success.opacity(0.12))) }
            UIControls.button(
                "", in: vote, variant: .ghost,
                state: focus == voteID ? .focused : (hovered == voteID ? .hovered : .normal), action: .choose,
                value: voteID, accessibilityLabel: "Mark \(m.name) as best", into: &list)
            if let index = list.hits.indices.last {
                list.hits[index].accessibility.pressed = winner == i
                list.hits[index].keyboardID = voteID
            }
            Self.drawThumbsUp(
                in: Rect(
                    vote.x + (vote.width - 16 * scale) / 2, vote.y + (vote.height - 16 * scale) / 2, 16 * scale,
                    16 * scale), ink: winner == i ? .success : .muted, into: &list)
            if s.phase == .thinking {
                for dot in 0..<3 {
                    let phase = max(0, motionTime - Double(dot) * 0.12).truncatingRemainder(dividingBy: 0.7) / 0.7
                    let wave = (1 - cos(phase * 2 * Double.pi)) / 2
                    let rect = transform(
                        Rect(
                            column.answer.x + Double(dot) * 10, column.answer.y + 6 - (reducedMotion ? 0 : 4 * wave), 6,
                            6))
                    list.commands.append(.ellipse(rect, .muted.opacity(reducedMotion ? 0.6 : 0.4 + 0.6 * wave)))
                }
            } else if s.phase == .streaming, reducedMotion || motionTime.truncatingRemainder(dividingBy: 1) < 0.5 {
                let rows = shownLines[i]
                let x = column.answer.x + shownTailWidths[i] + 1
                let y = column.answer.y + Double(max(0, rows.count - 1)) * 21.125
                list.text(
                    "▍", transform(Rect(x, y, 9, 21.125)).x, transform(Rect(x, y, 9, 21.125)).y, 9 * scale,
                    size: 13 * scale, ink: .muted)
            }
            let semantic = ControlRegion<L.Action>(
                r, .choose, id + ".answer.\(i)",
                accessibility: .init(
                    label: "\(m.name), \(m.tier). "
                        + (s.phase == .thinking
                            ? "Assistant is typing" : (s.phase == .idle ? "Press Run to stream them all." : s.text)),
                    parentID: id,
                    help: s.phase == .done
                        ? "\(Self.number(m.firstToken)) seconds first token, \(Self.number(m.tps)) tokens per second, \(m.cost)"
                        : nil, role: .staticText, only: true, busy: s.phase == .thinking || s.phase == .streaming))
            list.hits.append(semantic)
        }
        list.commands.append(.unclip)
        list.commands.append(.roundedStroke(g.answers.inset(0.5), 10, 1, .line))
        list.commands.append(.unclip)
        for i in list.hits.indices.reversed() where i >= start {
            list.hits[i].rect = list.hits[i].rect.clipped(to: lastViewport).clipped(to: g.bounds)
            if list.hits[i].rect.width <= 0 || list.hits[i].rect.height <= 0 { list.hits.remove(at: i) }
        }
    }
}

extension UIModelComparison {
    var winnerScale: Double {
        guard let winnerAt else { return 1 }
        let t = max(0, min(1, (motionTime - winnerAt) / 0.35))
        let half = t < 0.5 ? t * 2 : (t - 0.5) * 2
        let eased = Self.easeOut(half)
        return t < 0.5 ? 1 + 0.02 * eased : 1.02 - 0.02 * eased
    }
    static func easeOut(_ x: Double) -> Double { UIFeedbackCurve.easeOut.value(x) }
    static func drawThumbsUp<L: ControlDrawing>(in r: Rect, ink: Ink, into list: inout L) {
        func p(_ x: Double, _ y: Double) -> (Double, Double) { (r.x + x * r.width / 24, r.y + y * r.height / 24) }
        let path: [(Double, Double)] = [
            (7, 21), (7, 10), (11, 3), (13, 3), (14, 5), (13, 10), (20, 10), (21, 12), (19, 20), (17, 21), (7, 21),
        ]
        for j in 1..<path.count {
            let a = p(path[j - 1].0, path[j - 1].1)
            let b = p(path[j].0, path[j].1)
            list.commands.append(.line(a.0, a.1, b.0, b.1, 1.4 * r.width / 16, ink))
        }
        let a = p(3, 10)
        let b = p(7, 21)
        list.commands.append(.roundedStroke(Rect(a.0, a.1, b.0 - a.0, b.1 - a.1), 1, 1.4 * r.width / 16, ink))
    }
}
