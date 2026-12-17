import Foundation

/// Native ConfidenceField from OneShot UI 0.13.0, src/lib/ai.tsx at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. Hosts present the choice menu
/// and receive the chosen value through resolve(_:).
public struct UIConfidenceField: Sendable {
    public let label, value, prompt: String
    public let confidence, threshold: Double
    public let options: [String]
    public private(set) var chosen: String?
    public var needsReview: Bool { chosen == nil && confidence < threshold }
    public var resolvedValue: String { chosen ?? value }
    public var confidenceLabel: String {
        confidence.formatted(.percent.precision(.fractionLength(0))) + " sure. Please check."
    }

    public init(
        _ label: String, value: String, confidence: Double, threshold: Double = 0.8,
        prompt: String = "Check", options: [String]? = nil
    ) {
        self.label = label
        self.value = value
        self.confidence = confidence.isFinite ? min(1, max(0, confidence)) : 0
        self.threshold = threshold.isFinite ? min(1, max(0, threshold)) : 0.8
        self.prompt = prompt
        self.options = options.flatMap { $0.isEmpty ? nil : $0 } ?? [value]
    }

    @discardableResult public mutating func resolve(_ index: Int) -> String? {
        guard needsReview, options.indices.contains(index) else { return nil }
        chosen = options[index]
        return chosen
    }

    public mutating func reset() { chosen = nil }

    public func controlRect(in rect: Rect) -> Rect {
        let text = needsReview ? prompt : resolvedValue
        let desired = Double(text.count) * 7 + (needsReview ? 36 : 24)
        let width = min(max(0, rect.width * 0.7), max(80, desired))
        return Rect(rect.x + rect.width - width, rect.y + 6, width, max(0, min(28, rect.height - 12)))
    }

    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, focused: Bool = false,
        expanded: Bool = false, resolutionProgress: Double = 1,
        into list: inout L
    ) {
        guard rect.isFiniteAndNonEmpty else {
            return
        }
        let control = controlRect(in: rect)
        list.commands.append(.clip(rect))
        list.text(label, rect.x, rect.y + 11, max(0, control.x - rect.x - 8), size: 12, ink: .muted)
        if needsReview {
            list.commands.append(.rounded(control, 5, .warning.opacity(0.12)))
            list.commands.append(.icon(Rect(control.x + 8, control.y + 7, 13, 13), .warning, .warning))
            list.text(prompt, control.x + 27, control.y + 7, max(0, control.width - 34), size: 11, ink: .warning)
            UIControls.focus(control, state: focused ? .focused : .normal, into: &list)
            let hit = ControlRegion<L.Action>(
                control, .choose, id,
                accessibility: .init(
                    label: label + ", " + prompt, help: confidenceLabel, role: .popup, expanded: expanded))
            list.hits.append(hit)
        } else {
            let progress = resolutionProgress.isFinite ? min(1, max(0, resolutionProgress)) : 1
            let alpha = chosen == nil ? 1 : progress
            let shift = chosen == nil ? 0 : 6 * (1 - progress)
            let text = Rect(
                control.x + shift, control.y + 5, max(0, control.width - (chosen == nil ? 0 : 20) - shift), 20)
            list.commands.append(.rightText(text, resolvedValue, 12, .text.opacity(alpha), false))
            if chosen != nil {
                list.commands.append(
                    .icon(Rect(control.x + control.width - 13, control.y + 8, 12, 12), .check, .success.opacity(alpha)))
            }
            list.hits.append(
                ControlRegion(
                    rect, .choose, id + ".value",
                    accessibility: .init(
                        label: label + ", " + resolvedValue + (chosen == nil ? "" : ", confirmed"), role: .staticText)))
        }
        list.commands.append(.line(rect.x, rect.y + rect.height, rect.x + rect.width, rect.y + rect.height, 0.5, .line))
        list.commands.append(.unclip)
    }
}
