import AppKit
import Combine
import MetalKit
import OneShotUI
import OneShotUIAppKit
import OneShotUIMetal
import SwiftUI

typealias Sheet = DrawingList<ControlAction>
private final class Backplate: MTKView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
struct CodeSurface: View {
    @ObservedObject var s: Studio
    var body: some View {
        SourceEditor(
            source: Binding(
                get: { s.source },
                set: { value in
                    if !s.e.design.spatial { s.playing = false }
                    s.message = ""
                    s.source = value
                })
        ).id(s.file)
    }
}
extension Ink {
    static let rail = Ink(0.103, 0.111, 0.128)
    static let canvas = Ink(0.081, 0.089, 0.104)
    static let stroke = Ink(0.205, 0.221, 0.248)
    static let blue = Ink(0.52, 0.76, 1)
    static func studio(_ ink: Ink) -> Ink {
        switch ink.role {
        case .accent: return .blue
        case .line: return .stroke
        case .background: return .canvas
        case .raised: return Ink(0.164, 0.18, 0.207)
        case .panel, .opaquePanel: return .rail
        case .selected: return Ink(0.145, 0.235, 0.335)
        case .muted: return Ink(0.65, 0.684, 0.735)
        case .text: return Ink(0.915, 0.929, 0.958)
        default: return ink
        }
    }
}
@MainActor final class Workspace: NSView {
    let s: Studio
    var e: Engine { s.e }
    let renderer: MetalRenderer
    private let metal: Backplate
    var viewportInput: ViewportInput?
    let field: NSHostingView<FieldView>
    let editor: NSHostingView<CodeSurface>
    let prompt = UIAITextInput(id: "ask", label: "Describe a design change")
    let preview = CommandLine.arguments.contains("--preview") || CommandLine.arguments.contains("--ui-test")
    var scratch: URL?, starter: URL?, project: ProjectFiles?
    var files = UIVirtualTree(nodes: []), parts = UIVirtualTree(nodes: [])
    var selectFile: String?, partsSource = "", lastFocus = ""
    var focusTree = "files", hover = "", tracking: NSTrackingArea?
    var list = Sheet(width: 1, height: 1)
    var links = [String: () -> Void](), tips = [String: String]()
    var menuLinks = [String: () -> Void]()
    var selection: ((Int) -> Void)?
    var regions = [String: Rect](), splits = [String: PaneDivider.Handle](), widths = [String: Double]()
    var drags = [String: (Double, Bool) -> Void](), drag: ((Double, Bool) -> Void)?
    let toolStrip = NSSegmentedControl(frame: .zero)
    var toolItems = [Tool]()
    var psiInputs = false
    var filesRight = false, chatRight = true, filesOuter = true
    var codeRight = false, traceTop = false
    var docking: String?, dockPoint: NSPoint?
    let dropHint = NSView()
    var code = false, chatOpen = false, joints = false
    var jointScroll = 0.0, jointMax = 0.0, knobScroll = 0.0, knobMax = 0.0
    var pendingKnob: (String, Double)?
    var isolatedGas: String?
    var metric = CommandLine.arguments.contains("--density") ? 3 : 0 {
        didSet { if metric != oldValue { isolatedGas = nil } }
    }
    var scrubRange: ClosedRange<Int>?
    var zoomLevel = 0.0
    var cursor: Double?
    var conversation = UIConversation(), actions = [String: UIChatMessageActions]()
    var diff: UIDiff?, diffText = "", diffY = 0.0, diffMax = 0.0
    var checkedAccount = false
    var refreshPending = false
    var observers = Set<AnyCancellable>()
    var timer: Timer?
    var now: Double { ProcessInfo.processInfo.systemUptime }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    init(s: Studio) throws {
        self.s = s
        field = NSHostingView(rootView: FieldView(s: s))
        editor = NSHostingView(rootView: CodeSurface(s: s))
        renderer = try MetalRenderer(device: s.e.device, resolveInk: { Ink.studio($0) })
        metal = Backplate(frame: .zero, device: s.e.device)
        super.init(frame: NSRect(x: 0, y: 0, width: 1220, height: 870))
        renderer.onFramePresented = { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.s.metrics.didPresent() }
        }
        metal.delegate = renderer
        metal.isPaused = true
        metal.enableSetNeedsDisplay = true
        metal.colorPixelFormat = .bgra8Unorm
        metal.isHidden = preview
        addSubview(metal)
        addSubview(field)
        addSubview(editor)
        addSubview(prompt.view)
        toolStrip.trackingMode = .selectOne
        toolStrip.segmentStyle = .texturedRounded
        toolStrip.target = self
        toolStrip.action = #selector(selectTool(_:))
        addSubview(toolStrip)
        editor.isHidden = true
        prompt.view.isHidden = true
        code = s.tab == 1
        chatOpen = s.tab == 2
        joints = s.tab == 3
        if CommandLine.arguments.contains("--large-trace") { widths["trace"] = 325 }
        if CommandLine.arguments.contains("--wide-editor") { widths["editor"] = 505 }
        restoreLayout()
        startProject()
        setUpInput()
        if !preview { viewportInput = ViewportInput(self) }
        for pub in [s.objectWillChange, s.chat.objectWillChange] {
            pub.sink { [weak self] _ in self?.refresh() }.store(in: &observers)
        }
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.s.tick() }
        }
        timer = t
        if !preview { RunLoop.main.add(t, forMode: .common) }
    }
    required init?(coder: NSCoder) { fatalError() }
    func prepareSnapshot() {
        compose()
        do {
            let image = try renderer.image(size: bounds.size, scale: 2)
            let v = NSImageView(frame: bounds)
            v.image = NSImage(cgImage: image, size: bounds.size)
            addSubview(v, positioned: .below, relativeTo: field)
            layoutSubtreeIfNeeded()
        } catch {
            print(error)
            exit(2)
        }
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
    }
    func refresh() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.refreshPending = false
            self.compose()
        }
    }
    override func layout() {
        super.layout()
        compose()
    }
    func place(_ view: NSView, _ r: Rect) {
        let frame = NSRect(x: r.x, y: r.y, width: r.width, height: r.height)
        if view.frame != frame { view.frame = frame }
        if view.isHidden { view.isHidden = false }
    }
    func divider(
        _ id: String, _ name: String, _ r: Rect, _ size: Double, _ natural: Double,
        _ range: ClosedRange<Double>, reverse: Bool = false
    ) {
        let horizontal = r.width < r.height
        let d = PaneDivider(
            name: name, across: horizontal, extent: horizontal ? bounds.width : bounds.height,
            limits: CGFloat(range.lowerBound)...CGFloat(range.upperBound),
            initial: size, natural: natural
        ) { [weak self] next in
            self?.widths[id] = next.map { Double($0) }
            self?.saveLayout()
            self?.refresh()
        }
        let view = splits[id] ?? PaneDivider.Handle(d)
        if splits[id] == nil {
            splits[id] = view
            addSubview(view)
        }
        view.host = d
        view.reversed = reverse
        place(view, r)
        regions[id + "Divider"] = r
    }
    func compose() {
        let w = Double(bounds.width)
        let h = Double(bounds.height)
        guard w >= 900, h >= 650 else { return }
        if metal.frame != bounds { metal.frame = bounds }
        list = Sheet(width: w, height: h)
        links.removeAll(keepingCapacity: true)
        tips.removeAll(keepingCapacity: true)
        regions.removeAll(keepingCapacity: true)
        drags.removeAll(keepingCapacity: true)
        let right = chatOpen ? clamp(widths["chat"] ?? DockSize.chat, 300, min(490, w - 610)) : 0
        let maxLeft = min(385, w - right - 530)
        let side = s.sidebar && maxLeft >= 222 ? clamp(widths["side"] ?? DockSize.side, 222, maxLeft) : 0
        let together = filesRight == chatRight
        let fileInset = together && !filesOuter ? right : 0
        let chatInset = together && filesOuter ? side : 0
        let fileX = filesRight ? w - fileInset - side : fileInset
        let chatX = chatRight ? w - chatInset - right : chatInset
        let x = (filesRight ? 0 : side) + (chatRight ? 0 : right) + 1
        let end = w - (filesRight ? side : 0) - (chatRight ? right : 0)
        let mid = end - x
        let bottom = clamp(widths["trace"] ?? 270, 236, h - 347)
        let top = traceTop ? 45 : h - bottom
        let offset = traceTop ? bottom + 1 : 0.0
        let review = chatOpen && !s.chat.pending.isEmpty
        let canSplit = mid >= 824
        let ed = code && !review ? (canSplit ? clamp(widths["editor"] ?? DockSize.editor, 310, mid - 455) : mid) : 0
        let warning = !s.message.isEmpty || s.changed || !s.live
        let editorX = codeRight ? end - ed : x
        let viewportX = codeRight ? x : x + ed
        let bodyBottom = (traceTop ? h : top) - 1 - (warning ? 32 : 0)
        let fileEdited = s.source != s.baseline
        if window?.isDocumentEdited != fileEdited { window?.isDocumentEdited = fileEdited }
        if window?.representedURL != s.file { window?.representedURL = s.file }
        draw(.fill(Rect(0, 0, w, h), .canvas))
        if window?.title != s.title { window?.title = s.title }
        if side > 0 {
            explorer(side, h, at: fileX)
            divider(
                "side", "Project width", Rect(fileX + (filesRight ? 0 : side) - 3, 0, 7, h), side, 248,
                222...maxLeft, reverse: filesRight)
        }
        if right > 0 {
            chatPanel(chatX, right, h)
            divider(
                "chat", "Chat width", Rect(chatX + (chatRight ? 0 : right) - 3, 0, 7, h), right, 332,
                300...min(490, w - 610),
                reverse: chatRight)
        } else {
            prompt.view.isHidden = true
        }
        if review {
            let start = traceTop ? offset + 51 : 10
            reviewPanel(Rect(x + 10, start, mid - 20, bodyBottom - start - 10))
        } else {
            diff = nil
            diffText = ""
        }
        if ed > 0 {
            codeBar(editorX, ed)
            place(editor, Rect(editorX + 4, 44 + offset, ed - 9, bodyBottom - 49 - offset))
            if ed < mid {
                divider(
                    "editor", "Code width",
                    Rect(
                        (codeRight ? editorX : x + ed) - 3, traceTop ? 45 + offset : 0, 7,
                        bodyBottom - (traceTop ? 45 + offset : 0)), ed, 390, 310...(mid - 455),
                    reverse: codeRight
                )
            }
        } else {
            editor.isHidden = true
        }
        if !review && mid - ed > 0 {
            let reserve = side == 0 && ed == 0 && mid >= 680 ? 212.0 : 0
            toolBar(viewportX, mid - ed - reserve)
            if reserve > 0 { viewPicker(end - reserve, 7, reserve - 8) }
            place(field, Rect(viewportX + 16, 49 + offset, mid - ed - 32, bodyBottom - 54 - offset))
        } else {
            field.isHidden = true
        }
        if side == 0 && links["view2D"] == nil && !review {
            if ed > 0 && ed < 520 {
                viewPicker(editorX + 20, 7, 128, compact: true)
            } else if ed > 0 {
                viewPicker(editorX + ed - 378, 7, 206)
            } else {
                // Compact window with chat taking the place of the files pane.
                viewPicker(chatX + 26, 8, 174, compact: true)
            }
        }
        if regions["toolStrip"] == nil { toolStrip.isHidden = true }
        if warning {
            let msg =
                !s.message.isEmpty
                ? s.message
                : (s.changed
                    ? "Source changed. Build to update the simulation."
                    : "Geometry only. Return to the centre section to run.")
            button("notice", Rect(x + 9, bodyBottom, mid - 112, 29), msg, .warning, .ghost, tip: msg) {
                [weak self] in self?.showInfo(msg)
            }
            button(
                "resolve", Rect(end - 95, bodyBottom, 84, 28),
                s.changed ? "Build" : (!s.live ? "Centre" : "Dismiss")
            ) { [weak self] in
                guard let self else { return }
                if self.s.changed {
                    self.build()
                } else if !self.s.live {
                    self.centre()
                } else {
                    self.s.message = ""
                }
            }
        }
        timeline(Rect(x, top, mid, bottom))
        divider(
            "trace", "Trace height", Rect(x, top + offset - 3, mid, 7), bottom, 270, 236...(h - 347),
            reverse: !traceTop)
        for (id, v) in splits where regions[id + "Divider"] == nil { v.isHidden = true }
        renderer.commands = list.commands
        if !preview { metal.needsDisplay = true }
    }
    func draw(_ cmd: DrawCommand) { list.commands.append(cmd) }
    func label(
        _ text: String, _ x: Double, _ y: Double, _ w: Double, _ ink: Ink = .text, _ size: Double = 12,
        mono: Bool = false, right: Bool = false
    ) {
        let r = Rect(x, y, max(0, w), 18)
        draw(right ? .rightText(r, text, size, ink, mono) : .text(r, text, size, ink, mono))
    }
    func rule(_ x: Double, _ y: Double, _ w: Double) { draw(.fill(Rect(x, y, w, 1), .line)) }
    func button(
        _ id: String, _ r: Rect, _ text: String = "", _ icon: IconName? = nil,
        _ variant: UIControls.Variant = .ghost, on: Bool = false, enabled: Bool = true, tip: String = "",
        _ act: @escaping () -> Void
    ) {
        if on { draw(.rounded(r, 6, .selected)) }
        UIControls.button(
            text, in: r, variant: variant, state: !enabled ? .disabled : (hover == id ? .hovered : .normal),
            icon: icon == .chevronDown ? nil : icon, action: enabled ? .choose : nil, value: id,
            accessibilityLabel: tip.isEmpty ? text : tip, into: &list)
        // Keep the OneShot button's hit target and focus behaviour while
        // reclaiming padding in the compact toolbar.
        if !text.isEmpty, case .centerText(let old, _, let size, let ink, let mono) = list.commands.last {
            let menu = icon == .chevronDown
            let left = menu ? 6.0 : (icon == nil ? 4.0 : 30.0)
            let box = Rect(r.x + left, old.y, max(0, r.width - left - (menu ? 21 : 4)), old.height)
            list.commands[list.commands.count - 1] =
                id == "document" ? .text(box, text, 13, ink, mono) : .centerText(box, text, size, ink, mono)
        }
        if icon == .chevronDown {
            draw(.icon(Rect(r.x + r.width - 18, r.y + r.height / 2 - 5, 10, 10), .chevronDown, .muted))
        }
        if enabled {
            links[id] = act
            tips[id] = tip
        }
    }
    func tabs(_ names: [String], _ id: String, _ selected: Int, _ r: Rect, _ act: @escaping (Int) -> Void) {
        let values = names.enumerated().map { UITab(id + String($0.offset), $0.element, closable: false) }
        UITabs.draw(
            values, selectedID: values.indices.contains(selected) ? values[selected].id : "",
            layout: .init(in: r, count: names.count, preferredExtent: r.width / Double(names.count)),
            hoveredID: hover, into: &list)
        for i in names.indices { links[values[i].id] = { act(i) } }
    }
    func slider(_ id: String, _ label: String, _ r: Rect, _ f: Double, _ move: @escaping (Double, Bool) -> Void)
    {
        let layout = UISliderLayout(
            track: Rect(r.x + 6, r.y + 13, r.width - 12, 3), hitRect: r, thumbDiameter: 12)
        UISlider.draw(
            .init(f, range: 0...1, snapsToStep: false), label: label, id: id, layout: layout, action: .choose,
            into: &list)
        // OneShot stores the numeric reading as the hit value. Route it by stable control ID.
        if let j = list.hits.indices.last, list.hits[j].keyboardID == "slider:" + id {
            list.hits[j].value = id
        }
        drags[id] = { x, done in move(layout.fraction(at: x), done) }
    }
}
