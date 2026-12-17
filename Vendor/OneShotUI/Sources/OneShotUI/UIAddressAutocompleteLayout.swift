import CoreText
import Foundation

/// Source form geometry, separate from actual native text responders. Preparing
/// a warm form or scrolling does not remeasure labels or filter the address book.
public struct UIAddressAutocompleteLayout: Sendable {
    public struct FieldDescriptor: Sendable, Equatable {
        public let field: UIAddressAutocomplete.Field, id, label, value, placeholder: String
        public let frame, contentFrame: Rect
        public let fontSize: Double, generation: UInt64, enabled: Bool, expanded: Bool
        public let controlsID, activeDescendantID: String?
        public var mono: Bool { false }
    }
    public struct Popup: Sendable, Equatable {
        public let panel, content: Rect
        public let rowHeight, requiredPageReveal: Double
        public func row(_ index: Int, scroll: Double) -> Rect {
            Rect(content.x, content.y + Double(index) * rowHeight - scroll, content.width, rowHeight)
        }
    }
    public private(set) var body = Rect(0, 0, 0, 0), fields: [FieldDescriptor] = [], popup: Popup?
    private(set) var coarse = false, revision = 0, metricRevision = 0, inlineTitleWidths: [Double] = []
    public static let height = 206.0
    private var metricKey: [[UInt16]] = []
    public init() {}
    public static func valid(_ rect: Rect) -> Bool {
        rect.isFinite && rect.width >= 0 && rect.height >= 0
    }
    public func labelFrame(_ field: UIAddressAutocomplete.Field) -> Rect {
        guard let descriptor = fields.first(where: { $0.field == field }) else { return Rect(0, 0, 0, 0) }
        return Rect(descriptor.frame.x, descriptor.frame.y - 26, descriptor.frame.width, 20)
    }
    public mutating func prepare(
        _ model: inout UIAddressAutocomplete, in body: Rect, viewport: Rect, coarse: Bool = false
    ) {
        guard Self.valid(body), Self.valid(viewport) else { return }
        self.body = body
        self.coarse = coarse
        let gap = min(10, body.width)
        let half = max(0, body.width - gap)
        let font = coarse ? 16.0 : 13.0
        let frames: [UIAddressAutocomplete.Field: Rect] = [
            .street: Rect(body.x, body.y + 26, body.width, 36),
            .city: Rect(body.x, body.y + 98, half * 2 / 3, 36),
            .postcode: Rect(body.x + half * 2 / 3 + gap, body.y + 98, half / 3, 36),
            .country: Rect(body.x, body.y + 170, body.width, 36),
        ]
        let nextFields = UIAddressAutocomplete.Field.allCases.map { field in
            let frame = frames[field]!
            let content = Rect(
                frame.x + min(12, frame.width / 2), frame.y + (36 - font * 1.6) / 2, max(0, frame.width - 24),
                font * 1.6)
            let label =
                field == .street ? model.label : field == .city ? "City" : field == .postcode ? "Postcode" : "Country"
            return FieldDescriptor(
                field: field, id: model.id + "." + field.rawValue, label: label, value: model.values[field],
                placeholder: field == .street ? model.placeholder : "", frame: frame, contentFrame: content,
                fontSize: font, generation: model.generation, enabled: model.available && !model.disposed,
                expanded: field == .street && model.shown, controlsID: field == .street ? model.id + ".list" : nil,
                activeDescendantID: field == .street && model.shown && model.matches.indices.contains(model.active)
                    ? model.id + ".option.\(model.active)" : nil)
        }
        if fields != nextFields { revision += 1 }
        // Preserve the exact edited encoding even when Swift String equality
        // considers two distinct UTF16 sequences canonically equivalent.
        fields = nextFields
        if model.mounted, let anchor = frames[.street] {
            let rowHeight = coarse ? 40.0 : 36.8
            let desired = model.presentedMatches.isEmpty ? 44.8 : Double(model.presentedMatches.count) * rowHeight + 8
            let width = min(max(0, viewport.width - 16), max(min(180, max(0, viewport.width - 16)), anchor.width))
            let height = min(max(0, viewport.height - 16), min(256, desired))
            let x = min(max(viewport.x + 8, anchor.x), max(viewport.x + 8, viewport.x + viewport.width - 8 - width))
            let y = anchor.y + anchor.height + 6
            let panel = Rect(x, y, width, height)
            let content = Rect(x + 4, y + 4, max(0, width - 8), max(0, height - 8))
            let required = max(0, y + height - (viewport.y + viewport.height - 8))
            popup = .init(panel: panel, content: content, rowHeight: rowHeight, requiredPageReveal: required)
            model.prepareList(viewportHeight: content.height, coarse: coarse)
            model.requestPopupReveal(panel, required: required)
        } else {
            popup = nil
        }
        // Include exact UTF16 labels in the key; canonically equivalent but
        // differently encoded strings have distinct source highlight positions.
        let nextKey = [Array(model.presentedTerm.utf16)] + model.presentedMatches.map { Array($0.street.utf16) }
        if metricKey != nextKey {
            metricKey = nextKey
            inlineTitleWidths = model.presentedMatches.map { record in
                let line = CTLineCreateWithAttributedString(
                    TextTypography.attributed(
                        UIAddressAutocompleteDrawing.titleRuns(record.street, query: model.presentedTerm), size: 13))
                return ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
            }
            metricRevision += 1
        }
    }
}
