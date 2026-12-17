import Foundation

public struct UIOneTimeCode: Sendable, Equatable {
    public private(set) var digits = Array(repeating: "", count: 6)
    public var value: String { digits.joined() }
    public var complete: Bool { digits.allSatisfy { !$0.isEmpty } }
    public init() {}
    public static func numbers(in text: String) -> [String] {
        text.compactMap { character in
            character.wholeNumberValue.flatMap { (0...9).contains($0) ? String($0) : nil }
        }
    }
    @discardableResult public mutating func insert(
        _ text: String, at index: Int, paste: Bool = false
    ) -> Int {
        guard digits.indices.contains(index) else { return min(5, max(0, index)) }
        if text.isEmpty && !paste {
            digits[index] = ""
            return index
        }
        let numbers = Self.numbers(in: text)
        guard !numbers.isEmpty else { return index }
        if paste || numbers.count >= 6 {
            digits = Array(repeating: "", count: 6)
            for (i, digit) in numbers.prefix(6).enumerated() { digits[i] = digit }
            return min(5, numbers.count)
        }
        digits[index] = numbers.last!
        return min(5, index + 1)
    }
    @discardableResult public mutating func backspace(at index: Int) -> Int {
        guard digits.indices.contains(index) else { return 0 }
        if digits[index].isEmpty { return max(0, index - 1) }
        digits[index] = ""
        return index
    }
}
public struct UIOneTimeCodeLayout: Sendable {
    public let cells: [Rect]
    public init(in rect: Rect, offsets: [Int: Double] = [:], horizontalOffset: Double = 0) {
        let gap = min(8, max(2, rect.width / 40))
        let width = min(44, max(1, (rect.width - 5 * gap) / 6))
        let dx = horizontalOffset.isFinite ? horizontalOffset : 0
        cells = (0..<6).map {
            Rect(
                rect.x + dx + Double($0) * (width + gap), rect.y + (offsets[$0] ?? 0), width,
                min(48, rect.height))
        }
    }
}
public enum UIOneTimeCodeField {
    public static let rejectionDuration = 0.35
    public static func rejectionOffset(at time: Double, began: Double?, reduceMotion: Bool = false)
        -> Double
    {
        guard time.isFinite, let began, began.isFinite else { return 0 }
        return 2 * UITaskList.errorOffset(at: time, began: began, reduceMotion: reduceMotion)
    }
    public static func errorEntrance(at time: Double, began: Double?, reduceMotion: Bool = false)
        -> Double
    {
        guard !reduceMotion, time.isFinite, let began, began.isFinite else { return 1 }
        let p = min(1, max(0, (time - began) / 0.18))
        return 1 - pow(1 - p, 3)
    }
    public static func celebration(
        at time: Double, completedAt: Double?, reduceMotion: Bool = false
    ) -> [Int: Double] {
        guard !reduceMotion, time.isFinite, let began = completedAt, began.isFinite else {
            return [:]
        }
        var offsets: [Int: Double] = [:]
        for index in 0..<6 {
            let progress = (time - began - Double(index) * 0.04) / 0.4
            if progress > 0 && progress < 1 { offsets[index] = -6 * sin(progress * Double.pi) }
        }
        return offsets
    }
    public static func draw<List: ControlDrawing>(
        _ state: UIOneTimeCode, in rect: Rect, focused: Int? = nil, nativeEditor: Bool = false,
        verified: Bool = false, invalid: Bool = false,
        offsets: [Int: Double] = [:], horizontalOffset: Double = 0, editAction: List.Action,
        into list: inout List
    ) {
        guard rect.width >= 200, rect.height >= 32 else { return }
        let layout = UIOneTimeCodeLayout(
            in: rect, offsets: offsets, horizontalOffset: horizontalOffset)
        for (index, cell) in layout.cells.enumerated() {
            UIControls.field(
                in: cell, state: focused == index ? .focused : .normal, invalid: invalid,
                into: &list)
            if verified { list.commands.append(.roundedStroke(cell, 8, 1.5, .success)) }
            if !nativeEditor {
                list.commands.append(.centerText(cell, state.digits[index], 20, .text, true))
            }
            var hit = ControlRegion<List.Action>(
                cell, editAction, String(index),
                accessibility: .init(
                    label: "Code digit \(index+1) of 6",
                    hidden: nativeEditor))
            hit.keyboardID = "otp.\(index)"
            list.hits.append(hit)
        }
    }
}
