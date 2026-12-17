import CoreText
import Foundation

/// Native InlineEdit from OneShot UI 0.13.0, src/lib/overlay.tsx at
/// 83a885a0c3893547752ca8f33aea8c3add2ede92. The host owns its native
/// text editor and synchronously accepts changed values from finish(...).
public struct UIInlineEdit: Sendable {
    public static let maximumUTF16Length = 80
    public private(set) var value, draft: String
    public let label, helper, savedHelper: String?
    public private(set) var isEditing = false
    public private(set) var isComposing = false
    public private(set) var saveCount = 0
    private(set) var savedAt: Double?
    private var triggerRefocus = false

    public init(value: String, label: String? = nil, helper: String? = nil, savedHelper: String? = nil) {
        self.value = value
        draft = value
        self.label = label
        self.helper = helper
        self.savedHelper = savedHelper
    }

    public var inputLabel: String { label ?? "Title" }
    public var triggerLabel: String { value + ", edit" + (label.map { " " + $0 } ?? "") }
    public var helperText: String? {
        guard let helper else { return nil }
        return saveCount > 0 ? savedHelper ?? "Saved just now" : helper
    }

    public mutating func synchronize(value: String) {
        self.value = value
        if !isEditing { draft = value }
    }

    /// The native editor should select all after this returns true.
    @discardableResult public mutating func beginEditing() -> Bool {
        guard !isEditing else { return false }
        isEditing = true
        isComposing = false
        triggerRefocus = false
        draft = value
        return true
    }

    /// Marked text remains intact until composition finishes. The settled
    /// value uses the source's 80 UTF-16-unit limit at grapheme boundaries.
    public mutating func updateDraft(_ text: String, isComposing: Bool = false) {
        guard isEditing else { return }
        self.isComposing = isComposing
        draft = isComposing ? text : Self.limited(text)
    }

    private static func limited(_ text: String) -> String {
        guard text.utf16.count > maximumUTF16Length else { return text }
        var result = ""
        var units = 0
        for character in text {
            let width = String(character).utf16.count
            guard units + width <= maximumUTF16Length else { break }
            result.append(character)
            units += width
        }
        return result
    }

    /// Returns the changed value for the host's synchronous onSave callback.
    /// Call synchronize(value:) with the accepted controlled value afterward.
    /// Blur passes viaKey=false. Enter and Escape pass viaKey=true.
    @discardableResult public mutating func finish(save: Bool, viaKey: Bool = false, at time: Double) -> String? {
        guard isEditing, !isComposing else { return nil }
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        isEditing = false
        triggerRefocus = viaKey
        guard save, !trimmed.isEmpty, trimmed != value else {
            draft = value
            return nil
        }
        saveCount &+= 1
        savedAt = time.isFinite ? time : nil
        return trimmed
    }

    /// Consume on the next run-loop turn, after the key event has finished.
    public mutating func consumeTriggerRefocus() -> Bool {
        let requested = triggerRefocus && !isEditing
        triggerRefocus = false
        return requested
    }

    public func isAnimating(at time: Double, reducedMotion: Bool = false) -> Bool {
        guard !reducedMotion, let savedAt, time.isFinite, time >= savedAt else { return false }
        return time - savedAt < 0.9
    }

    public struct Presentation: Sendable {
        public let flashOpacity, textOpacity, textOffset, helperOpacity, helperOffset: Double
    }

    public func presentation(at time: Double, reducedMotion: Bool = false) -> Presentation {
        guard !reducedMotion, let savedAt, time.isFinite, time >= savedAt else {
            return Presentation(flashOpacity: 0, textOpacity: 1, textOffset: 0, helperOpacity: 1, helperOffset: 0)
        }
        let delta = time - savedAt
        let flash = max(0, 1 - delta / 0.9)
        let text = min(1, delta / 0.3)
        let helper = min(1, delta / 0.15)
        let textEase = 1 - pow(1 - text, 3)
        let helperEase = 1 - pow(1 - helper, 3)
        return Presentation(
            flashOpacity: pow(flash, 3), textOpacity: 0.3 + 0.7 * textEase, textOffset: -3 * (1 - textEase),
            helperOpacity: helperEase, helperOffset: 3 * (1 - helperEase))
    }

    public struct Layout: Sendable {
        public let bounds, trigger, editor, editorText, helper: Rect
    }

    public func height(fontSize: Double = 16) -> Double {
        let size = fontSize.isFinite && fontSize > 0 ? fontSize : 16
        return size + 16 + (helper == nil ? 0 : 20)
    }

    public func layout(in rect: Rect, fontSize: Double = 16) -> Layout {
        guard [rect.x, rect.y, rect.width, rect.height, fontSize].allSatisfy(\.isFinite),
            rect.width > 0, rect.height > 0, fontSize > 0
        else {
            let zero = Rect(0, 0, 0, 0)
            return Layout(bounds: zero, trigger: zero, editor: zero, editorText: zero, helper: zero)
        }
        func width(_ text: String) -> Double {
            let runs = [StyledTextRun(text, .text, style: TextStyle(bold: true))]
            let line = CTLineCreateWithAttributedString(TextTypography.attributed(runs, size: fontSize))
            return ceil(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        let fieldHeight = min(rect.height, fontSize + 16)
        let triggerWidth = min(rect.width, width(value) + 46)
        let editorWidth = min(rect.width, max(min(200, rect.width), width(draft) + 16))
        let helperTop = rect.y + fieldHeight + 2
        let remaining = max(0, rect.y + rect.height - helperTop)
        let helperRect = Rect(rect.x, helperTop, rect.width, helper == nil ? 0 : min(18, remaining))
        let editor = Rect(rect.x, rect.y, editorWidth, fieldHeight)
        let editorText = Rect(editor.x + 8, editor.y + 6, max(0, editor.width - 16), max(0, editor.height - 12))
        return Layout(
            bounds: rect, trigger: Rect(rect.x, rect.y, triggerWidth, fieldHeight),
            editor: editor, editorText: editorText, helper: helperRect)
    }

    /// Native editors own editing text and accessibility when nativeEditor is
    /// true. This component supplies the shared focus chrome.
    public func draw<L: ControlDrawing>(
        id: String, in rect: Rect, fontSize: Double = 16, focused: Bool = false,
        hovered: Bool = false, at time: Double = 0, reducedMotion: Bool = false,
        nativeEditor: Bool = false, into list: inout L
    ) {
        let geometry = layout(in: rect, fontSize: fontSize)
        guard geometry.trigger.width > 0, geometry.trigger.height > 0 else { return }
        let style = presentation(at: time, reducedMotion: reducedMotion)
        list.commands.append(.clip(rect))
        if isEditing {
            list.commands.append(.rounded(geometry.editor, 6, .panel))
            list.commands.append(.roundedStroke(geometry.editor.inset(0.5), 6, 1, .muted))
            list.commands.append(.roundedStroke(geometry.editor.inset(-2), 8, 3, .raised))
            if !nativeEditor {
                list.commands.append(
                    .styledText(
                        geometry.editorText, [StyledTextRun(draft, .text, style: TextStyle(bold: true))], fontSize,
                        false))
                list.hits.append(
                    ControlRegion(
                        geometry.editor, .choose, id + ".draft",
                        accessibility: .init(label: "Editing " + inputLabel + ", " + draft, role: .staticText)))
            }
        } else {
            if hovered { list.commands.append(.rounded(geometry.trigger, 6, .raised)) }
            if style.flashOpacity > 0 {
                list.commands.append(.rounded(geometry.trigger, 6, .success.opacity(0.18 * style.flashOpacity)))
            }
            let text = Rect(
                geometry.trigger.x + 8 + style.textOffset, geometry.trigger.y + 6,
                max(0, geometry.trigger.width - 46), fontSize * 1.6)
            list.commands.append(
                .styledText(
                    text, [StyledTextRun(value, .text.opacity(style.textOpacity), style: TextStyle(bold: true))],
                    fontSize, false))
            if hovered || focused {
                list.commands.append(
                    .icon(
                        Rect(geometry.trigger.x + geometry.trigger.width - 22, geometry.trigger.y + 9, 14, 14), .note,
                        .muted))
            }
            UIControls.focus(geometry.trigger, state: focused ? .focused : .normal, into: &list)
            let hit = ControlRegion<L.Action>(
                geometry.trigger, .choose, id + ".edit",
                accessibility: .init(
                    label: triggerLabel, help: "Enter edits. Enter or leaving the field saves. Escape cancels."))
            list.hits.append(hit)
        }
        if let helperText, geometry.helper.height > 0 {
            let helper = geometry.helper
            list.text(
                helperText, helper.x, helper.y + style.helperOffset, helper.width, size: 11,
                ink: (saveCount > 0 ? Ink.success : .muted).opacity(style.helperOpacity))
            list.hits.append(
                ControlRegion(
                    helper, .choose, id + ".helper", accessibility: .init(label: helperText, role: .staticText)))
        }
        list.commands.append(.unclip)
    }
}
