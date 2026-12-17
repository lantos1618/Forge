import Foundation

/// Two-column Sankey ported from OneShot UI 0.13.0, src/lib/network.tsx,
/// commit 83a885a0c3893547752ca8f33aea8c3add2ede92. The host supplies
/// reveal progress, selection, pointer coordinates and frame scheduling.
public struct UISankeyChart: Sendable {
    public struct Node: Sendable {
        public let id, label: String
        public let color: Ink

        public init(_ id: String, _ label: String, color: Ink = .accent) {
            self.id = id
            self.label = label
            self.color = color
        }
    }

    public struct Link: Sendable {
        public let id, source, target: String
        public let value: Double

        public init(_ id: String, source: String, target: String, value: Double) {
            self.id = id
            self.source = source
            self.target = target
            self.value = value
        }
    }

    public enum Selection: Equatable, Sendable {
        case source(Int)
        case target(Int)
        case link(Int)
    }

    public enum InvalidData: Error, Equatable {
        case duplicateNode(String)
        case duplicateLink(String)
        case unknownNode(String)
        case invalidValue(String)
        case invalidTotal
    }

    public struct NodeLayout: Sendable {
        public let rect, labelRect: Rect
        public let value: Double
    }

    public struct Ribbon: Sendable {
        public let index: Int
        public let start, end: UIChartVertex
        public let thickness: Double

        /// Cubic edges share their midpoint control x and horizontal tangents.
        public func top(at fraction: Double) -> UIChartVertex {
            let t = min(1, max(0, fraction))
            let u = 1 - t
            let middle = (start.x + end.x) / 2
            return UIChartVertex(
                u * u * u * start.x + 3 * u * t * middle + t * t * t * end.x,
                start.y + (end.y - start.y) * t * t * (3 - 2 * t)
            )
        }

        public var vertices: [UIChartVertex] {
            (0...32).flatMap { step in
                let point = top(at: Double(step) / 32)
                return [point, UIChartVertex(point.x, point.y + thickness)]
            }
        }

        public func contains(x: Double, y: Double) -> Bool {
            guard x >= start.x, x <= end.x, thickness > 0,
                y >= min(start.y, end.y), y <= max(start.y, end.y) + thickness
            else { return false }
            var lower = 0.0
            var upper = 1.0
            for _ in 0..<20 {
                let middle = (lower + upper) / 2
                if top(at: middle).x < x { lower = middle } else { upper = middle }
            }
            let topY = top(at: (lower + upper) / 2).y
            return y >= topY && y <= topY + thickness
        }
    }

    public struct Layout: Sendable {
        public let bounds: Rect
        public let sources, targets: [NodeLayout]
        public let ribbons: [Ribbon]

        public func selection(x: Double, y: Double) -> Selection? {
            guard x.isFinite, y.isFinite, bounds.contains(x, y) else { return nil }
            for (index, node) in sources.enumerated() where node.rect.height > 0 {
                let box = Rect(bounds.x, node.rect.y, node.rect.x + node.rect.width - bounds.x, node.rect.height)
                if box.contains(x, y) { return .source(index) }
            }
            for (index, node) in targets.enumerated() where node.rect.height > 0 {
                let box = Rect(node.rect.x, node.rect.y, bounds.x + bounds.width - node.rect.x, node.rect.height)
                if box.contains(x, y) { return .target(index) }
            }
            return ribbons.reversed().first { $0.contains(x: x, y: y) }.map { .link($0.index) }
        }
    }

    public let sources, targets: [Node]
    public let links: [Link]
    public let total: Double
    private let sourceIndices, targetIndices: [Int]
    private let sourceValues, targetValues: [Double]

    public init(sources: [Node], targets: [Node], links: [Link]) throws {
        func lookup(_ nodes: [Node]) throws -> [String: Int] {
            var result: [String: Int] = [:]
            for (index, node) in nodes.enumerated() {
                guard !node.id.isEmpty, result[node.id] == nil else { throw InvalidData.duplicateNode(node.id) }
                result[node.id] = index
            }
            return result
        }
        let left = try lookup(sources)
        let right = try lookup(targets)
        var ids = Set<String>()
        var sourceIndices: [Int] = []
        var targetIndices: [Int] = []
        var sourceValues = Array(repeating: 0.0, count: sources.count)
        var targetValues = Array(repeating: 0.0, count: targets.count)
        var total = 0.0
        for link in links {
            guard !link.id.isEmpty, ids.insert(link.id).inserted else { throw InvalidData.duplicateLink(link.id) }
            guard let source = left[link.source] else { throw InvalidData.unknownNode(link.source) }
            guard let target = right[link.target] else { throw InvalidData.unknownNode(link.target) }
            guard link.value.isFinite, link.value >= 0 else { throw InvalidData.invalidValue(link.id) }
            total += link.value
            guard total.isFinite else { throw InvalidData.invalidTotal }
            sourceIndices.append(source)
            targetIndices.append(target)
            sourceValues[source] += link.value
            targetValues[target] += link.value
        }
        self.sources = sources
        self.targets = targets
        self.links = links
        self.sourceIndices = sourceIndices
        self.targetIndices = targetIndices
        self.sourceValues = sourceValues
        self.targetValues = targetValues
        self.total = total
    }

    public var selections: [Selection] {
        sources.indices.map { .source($0) } + targets.indices.map { .target($0) } + links.indices.map { .link($0) }
    }

    private func share(_ value: Double) -> String {
        (total > 0 ? value / total : 0).formatted(.percent.precision(.fractionLength(0)))
    }

    public func summary(_ selection: Selection? = nil) -> String {
        switch selection {
        case .source(let index) where sources.indices.contains(index):
            return sources[index].label + ", source, " + share(sourceValues[index])
        case .target(let index) where targets.indices.contains(index):
            return targets[index].label + ", destination, " + share(targetValues[index])
        case .link(let index) where links.indices.contains(index):
            return sources[sourceIndices[index]].label + " → " + targets[targetIndices[index]].label + " · "
                + share(links[index].value)
        default:
            return "Sankey diagram. \(sources.count) sources, \(targets.count) destinations, \(links.count) flows."
        }
    }

    public func opacity(of link: Int, selection: Selection?) -> Double {
        guard links.indices.contains(link) else { return 0 }
        switch selection {
        case nil: return 0.3
        case .source(let index): return sourceIndices[link] == index ? 0.62 : 0.1
        case .target(let index): return targetIndices[link] == index ? 0.62 : 0.1
        case .link(let index): return link == index ? 0.62 : 0.12
        }
    }

    public func layout(in rect: Rect, nodeWidth: Double = 9, gap: Double = 10) -> Layout {
        guard [rect.x, rect.y, rect.width, rect.height, nodeWidth, gap].allSatisfy(\.isFinite),
            rect.width > 0, rect.height > 0
        else {
            return Layout(bounds: Rect(0, 0, 0, 0), sources: [], targets: [], ribbons: [])
        }
        let labelWidth = min(90, rect.width * 70 / 300)
        let barWidth = min(max(0, nodeWidth), max(0, (rect.width - 2 * labelWidth) / 2))
        let leftX = rect.x + labelWidth
        let rightX = rect.x + rect.width - labelWidth - barWidth
        let padding = min(4, rect.height / 2)
        let available = max(0, rect.height - 2 * padding)
        let spaces = max(0, max(sources.count, targets.count) - 1)
        let spacing = spaces > 0 ? min(max(0, gap), available / Double(spaces)) : 0
        let flowHeight = max(0, available - spacing * Double(spaces))
        func height(_ value: Double) -> Double { total > 0 ? value / total * flowHeight : 0 }
        func place(_ values: [Double], x: Double, left: Bool) -> [NodeLayout] {
            let used = values.reduce(0) { $0 + height($1) } + spacing * Double(max(0, values.count - 1))
            var y = rect.y + (rect.height - used) / 2
            return values.map { value in
                let h = height(value)
                let node = Rect(x, y, barWidth, h)
                let label = Rect(left ? rect.x : x + barWidth + 7, y + h / 2 - 16, max(0, labelWidth - 7), 32)
                y += h + spacing
                return NodeLayout(rect: node, labelRect: label, value: value)
            }
        }
        let left = place(sourceValues, x: leftX, left: true)
        let right = place(targetValues, x: rightX, left: false)
        var leftOffset = left.map(\.rect.y)
        var rightOffset = right.map(\.rect.y)
        var rightStarts = Array(repeating: 0.0, count: links.count)
        let destinationOrder = links.indices.sorted {
            if targetIndices[$0] != targetIndices[$1] { return targetIndices[$0] < targetIndices[$1] }
            if sourceIndices[$0] != sourceIndices[$1] { return sourceIndices[$0] < sourceIndices[$1] }
            return $0 < $1
        }
        for index in destinationOrder {
            let target = targetIndices[index]
            rightStarts[index] = rightOffset[target]
            rightOffset[target] += height(links[index].value)
        }
        let sourceOrder = links.indices.sorted {
            if sourceIndices[$0] != sourceIndices[$1] { return sourceIndices[$0] < sourceIndices[$1] }
            if targetIndices[$0] != targetIndices[$1] { return targetIndices[$0] < targetIndices[$1] }
            return $0 < $1
        }
        let ribbons = sourceOrder.map { index in
            let source = sourceIndices[index]
            let h = height(links[index].value)
            let ribbon = Ribbon(
                index: index, start: UIChartVertex(leftX + barWidth, leftOffset[source]),
                end: UIChartVertex(rightX, rightStarts[index]), thickness: h)
            leftOffset[source] += h
            return ribbon
        }
        return Layout(bounds: rect, sources: left, targets: right, ribbons: ribbons)
    }

    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, selection: Selection? = nil,
        focused: Bool = false, reveal: Double = 1,
        linkOpacities: [Double]? = nil, into list: inout L
    ) {
        let geometry = layout(in: rect)
        guard geometry.bounds.width > 0, geometry.bounds.height > 0 else { return }
        let progress = reveal.isFinite ? min(1, max(0, reveal)) : 1
        let group = ControlRegion<L.Action>(
            rect, .choose, id,
            accessibility: .init(
                label: summary(selection),
                help:
                    "Arrow keys inspect sources, destinations and flows. Home and End jump. Escape clears the selection.",
                role: .group))
        list.hits.append(group)
        list.commands.append(.clip(rect))
        if total == 0 {
            list.commands.append(.centerText(rect, "No flows", 12, .muted, false))
            if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
            list.commands.append(.unclip)
            return
        }
        list.commands.append(.clip(Rect(rect.x, rect.y, rect.width * progress, rect.height)))
        for ribbon in geometry.ribbons where ribbon.thickness > 0 {
            let alpha =
                linkOpacities.flatMap { $0.indices.contains(ribbon.index) ? $0[ribbon.index] : nil }
                ?? opacity(of: ribbon.index, selection: selection)
            list.commands.append(
                .triangleStrip(ribbon.vertices, sources[sourceIndices[ribbon.index]].color.opacity(alpha)))
        }
        list.commands.append(.unclip)
        func nodes(_ nodes: [Node], layouts: [NodeLayout], left: Bool) {
            for (index, node) in nodes.enumerated() {
                let layout = layouts[index]
                let chosen = left ? Selection.source(index) : Selection.target(index)
                list.commands.append(.rounded(layout.rect, 2, node.color.opacity(progress)))
                if selection == chosen { list.commands.append(.roundedStroke(layout.rect.inset(-2), 3, 1.5, .text)) }
                let label = layout.labelRect
                if left {
                    list.commands.append(
                        .rightText(
                            Rect(label.x, label.y, label.width, 16), node.label, 11, .text.opacity(progress), false))
                    list.commands.append(
                        .rightText(
                            Rect(label.x, label.y + 16, label.width, 16), share(layout.value), 10,
                            .muted.opacity(progress), false))
                } else {
                    list.text(node.label, label.x, label.y, label.width, size: 11, ink: .text.opacity(progress))
                    list.text(
                        share(layout.value), label.x, label.y + 16, label.width, size: 10, ink: .muted.opacity(progress)
                    )
                }
            }
        }
        nodes(sources, layouts: geometry.sources, left: true)
        nodes(targets, layouts: geometry.targets, left: false)
        if focused { list.commands.append(.roundedStroke(rect.inset(1), 6, 1.5, .accent)) }
        list.commands.append(.unclip)
    }
}
