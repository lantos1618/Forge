import Foundation

/// AttachmentChip's portable presentation. Preview keys reference images already
/// prepared by the host; filenames and URLs never trigger image or file I/O.
public struct UIAttachmentChip: Sendable, Equatable {
    public struct Pose: Sendable, Equatable {
        public var opacity: Double, scale: Double, interactive: Bool
        public init(opacity: Double = 1, scale: Double = 1, interactive: Bool = true) {
            self.opacity = opacity
            self.scale = scale
            self.interactive = interactive
        }
    }
    public var file: UIAIFilePart, previewKey: String?, uploading: Double?, uploadOpacity: Double?
    public init(_ file: UIAIFilePart, previewKey: String? = nil, uploading: Double? = nil, uploadOpacity: Double? = nil)
    {
        self.file = file
        self.previewKey = previewKey
        self.uploading = uploading
        self.uploadOpacity = uploadOpacity
    }
}

/// One implementation shared by draft and sent-message tiles. All geometry,
/// including accessibility and remove targets, uses the same center transform.
public enum UIAttachmentChipDrawing {
    public static let height = 48.0, maximumWidth = 220.0
    public static func width(_ file: UIAIFilePart, availableWidth: Double) -> Double {
        guard availableWidth.isFinite else { return 0 }
        let label = max(
            UIProfileChecklistMetrics.width(file.name, size: 12, bold: true),
            file.size.map { UIToolbarDrawing.width(fileSize($0), size: 12) } ?? 0)
        return max(0, min(availableWidth, min(maximumWidth, 64 + label)))
    }
    public static func fileSize(_ bytes: Int) -> String {
        let count = max(0, bytes)
        let value = Double(max(0, bytes))
        if count < 1000 { return "\(count) B" }
        if count < 1_000_000 { return String(format: "%.0f", (value / 1000).rounded()) + " KB" }
        return String(format: "%.1f", value / (count < 1_000_000_000 ? 1_000_000 : 1_000_000_000))
            + (count < 1_000_000_000 ? " MB" : " GB")
    }
    public static func transformed(_ rect: Rect, pose: UIAttachmentChip.Pose) -> Rect {
        let scale = pose.scale.isFinite ? min(2, max(0, pose.scale)) : 1
        return Rect(
            rect.x + rect.width * (1 - scale) / 2, rect.y + rect.height * (1 - scale) / 2, rect.width * scale,
            rect.height * scale)
    }
    public static func draw<List: ControlDrawing>(
        _ chip: UIAttachmentChip, in rect: Rect, id: String, pose: UIAttachmentChip.Pose = .init(),
        removeValue: String? = nil, removeVisible: Bool = true, disabled: Bool = false, available: Bool = true,
        into list: inout List
    ) {
        guard rect.isFiniteAndNonEmpty
        else { return }
        let opacity = pose.opacity.isFinite ? min(1, max(0, pose.opacity)) : 1
        let destination = transformed(rect, pose: pose)
        guard opacity > 0, destination.isFiniteAndNonEmpty
        else { return }
        let local = Rect(0, 0, rect.width, rect.height)
        let thumbnail = Rect(4, 4, 40, 40)
        let file = chip.file
        var commands: [DrawCommand] = [
            .clipRounded(local, 12), .rounded(local, 12, .background), .roundedStroke(local.inset(0.5), 12, 1, .line),
            .rounded(thumbnail, 8, .raised),
        ]
        if file.mediaType.hasPrefix("image/"), let key = chip.previewKey, !key.isEmpty {
            commands += [.clipRounded(thumbnail, 8), .preparedImage(thumbnail, key, 1), .unclip]
        } else {
            let suffix = file.name.components(separatedBy: ".").last ?? ""
            let label = String((suffix.isEmpty ? "file" : suffix).prefix(4)).uppercased()
            commands.append(.centerText(thumbnail, label, 11, .muted, true))
        }
        let labelWidth = max(0, rect.width - 64)
        let name = truncated(file.name, width: labelWidth)
        commands.append(
            .styledText(
                Rect(52, file.size == nil ? 16 : 8, labelWidth, 16), [.init(name, .text, style: .init(bold: true))], 12,
                false))
        if let bytes = file.size {
            commands.append(.text(Rect(52, 24, labelWidth, 19.2), fileSize(bytes), 12, .muted, false))
        }
        if let uploading = chip.uploading {
            let progress = normalized(uploading)
            let alpha = normalized(chip.uploadOpacity ?? (progress >= 1 ? 0 : 1))
            commands.append(.fill(Rect(0, max(0, rect.height - 2), rect.width * progress, 2), .accent.opacity(alpha)))
        }
        let remove = Rect(max(0, rect.width - 22), 4, min(18, rect.width), 18)
        if removeValue != nil, removeVisible {
            commands.append(.ellipse(remove, .text.opacity(disabled ? 0.5 : 1)))
            commands.append(.centerText(remove, "×", 12, .onPrimary, false))
        }
        commands.append(.unclip)
        if opacity == 1, destination == rect {
            list.commands += commands.map { command -> DrawCommand in
                UIComposableAccordionCommands.translated(command, x: rect.x, y: rect.y)
            }
        } else {
            var revision: UInt64 = 14_695_981_039_346_656_037
            func hash(_ string: String) {
                for byte in string.utf8 { revision = (revision ^ UInt64(byte)) &* 1_099_511_628_211 }
            }
            for value in [
                file.name, file.size.map { value -> String in String(value) } ?? "", chip.previewKey ?? "",
                String(rect.width), String(rect.height), chip.uploading.map { value -> String in String(value) } ?? "",
                chip.uploadOpacity.map { value -> String in String(value) } ?? "",
                String(removeValue != nil && removeVisible), String(disabled),
            ] {
                hash(value)
                hash("\u{0}")
            }
            list.commands.append(
                .layer(
                    .init(
                        id: id + ".attachment", revision: revision, width: rect.width, height: rect.height,
                        in: destination, opacity: opacity, commands: commands)))
        }
        guard pose.interactive else { return }
        func target(_ local: Rect) -> Rect {
            Rect(
                destination.x + local.x * destination.width / rect.width,
                destination.y + local.y * destination.height / rect.height,
                local.width * destination.width / rect.width, local.height * destination.height / rect.height
            ).clipped(to: destination)
        }
        let label = ControlRegion<List.Action>(
            destination, .choose, id,
            accessibility: .init(
                label: file.name + (file.size.map { ", " + fileSize($0) } ?? ""), role: .staticText, only: true))
        list.hits.append(label)
        if let uploading = chip.uploading {
            let progress = ControlRegion<List.Action>(
                destination, .choose, id + ".upload",
                accessibility: .init(
                    label: "Uploading " + file.name, role: .progressbar, value: (normalized(uploading) * 100).rounded(),
                    minimum: 0, maximum: 100, only: true))
            list.hits.append(progress)
        }
        if let removeValue, available {
            let hit = ControlRegion<List.Action>(
                target(remove), .choose, removeValue,
                accessibility: .init(
                    label: UIStrings.Accessibility.remove(file.name), role: .button, enabled: !disabled))
            list.hits.append(hit)
        }
    }
    static func normalized(_ value: Double) -> Double { value.isFinite ? min(1, max(0, value)) : 0 }
    private static func truncated(_ value: String, width: Double) -> String {
        guard width > 0 else { return "" }
        if UIProfileChecklistMetrics.width(value, size: 12, bold: true) <= width { return value }
        let characters = Array(value)
        var low = 0
        var high = characters.count
        while low < high {
            let middle = (low + high + 1) / 2
            if UIProfileChecklistMetrics.width(String(characters.prefix(middle)) + "…", size: 12, bold: true) <= width {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return UIProfileChecklistMetrics.width("…", size: 12, bold: true) <= width
            ? String(characters.prefix(low)) + "…" : ""
    }
}
