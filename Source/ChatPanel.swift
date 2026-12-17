import AppKit
import OneShotUI

extension Workspace {
    var chat: EditThread { s.chat }
    func setUpInput() {
        prompt.focusChanged = { [weak self] _ in self?.refresh() }
        prompt.changed = { [weak self] in
            guard let self, self.prompt.text != self.chat.draft else { return }
            self.chat.draft = self.prompt.text
        }
        prompt.command = { [weak self] selector in
            guard selector == #selector(NSResponder.insertNewline(_:)), NSEvent.modifierFlags.contains(.command)
            else { return false }
            self?.sendRequest()
            return true
        }
    }
    func toggleChat() {
        chatOpen.toggle()
        if chatOpen && !checkedAccount && !preview {
            checkedAccount = true
            if FileManager.default.fileExists(atPath: DesignAccount.directory.path) { chat.account("status") }
        }
    }
    var canSend: Bool {
        !chat.busy && !chat.connecting && chat.pending.isEmpty && !chat.draft.trimmed.isEmpty
            && (chat.signedIn || (!chat.key.trimmed.isEmpty && !chat.model.trimmed.isEmpty)
                || ["set ", "rename "].contains(where: chat.draft.trimmed.lowercased().hasPrefix))
    }
    func sendRequest() {
        guard canSend else { return }
        chat.request(s) { [weak self] in
            self?.code = true
            self?.refresh()
        }
        conversation.jump()
    }
    func apiSetup() {
        let a = NSAlert()
        a.messageText = "Connect with an OpenAI API key"
        a.informativeText = "API usage may incur charges. The key stays in memory for this session."
        let input = NSSecureTextField(frame: NSRect(x: 0, y: 35, width: 300, height: 26))
        let model = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 26))
        input.stringValue = chat.key
        model.stringValue = chat.model
        input.placeholderString = "API key"
        model.placeholderString = "Model ID"
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 64))
        host.addSubview(input)
        host.addSubview(model)
        a.accessoryView = host
        a.window.initialFirstResponder = input
        a.addButton(withTitle: "Use key")
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Clear key")
        switch a.runModal() {
        case .alertFirstButtonReturn:
            chat.key = input.stringValue.trimmed
            chat.model = model.stringValue.trimmed
        case .alertThirdButtonReturn:
            chat.key = ""
            chat.model = ""
        default: break
        }
    }
    func chatPanel(_ x: Double, _ w: Double, _ h: Double) {
        draw(.fill(Rect(x, 0, w, h), .rail))
        let l = x + 16
        let inner = w - 32
        let edge = x + w
        let picker = regions["files"] == nil && !code && bounds.width - w - 1 < 680 && chat.pending.isEmpty
        dockGrip(.chat, Rect(x + 6, 5, picker ? 18 : w - 95, 35))
        if !picker { label("Design chat", l + 11, 15, w - 124, .text, 14) }
        button(
            "clear", Rect(edge - 84, 8, 34, 30), "", .add, enabled: !chat.busy && chat.pending.isEmpty,
            tip: "New conversation"
        ) {
            self.chat.clearSession()
            self.conversation = UIConversation()
            self.actions = [:]
        }
        button("closeChat", Rect(edge - 45, 8, 32, 30), "", .close, tip: "Close chat") { self.toggleChat() }
        rule(l, 45, inner)
        var y = 60.0
        let enabled = !chat.connecting && !chat.busy
        if chat.signedIn {
            draw(.ellipse(Rect(l, y + 11, 7, 7), .success))
            label("ChatGPT", l + 16, y + 5, 120)
            button("logout", Rect(edge - 98, y, 82, 30), "Sign out", enabled: enabled) {
                self.chat.account("logout")
            }
            y += 41
        } else {
            button(
                "login", Rect(l, y, inner, 34), chat.connecting ? "Connecting…" : "Sign in with ChatGPT", nil,
                .primary, enabled: enabled
            ) { self.chat.account("login") }
            button(
                "api", Rect(l, y + 39, inner, 28), chat.key.isEmpty ? "Use an API key" : "API · " + chat.model,
                .settings, enabled: enabled
            ) { self.apiSetup() }
            y += 79
        }
        if chat.pending.isEmpty {
            button(
                "reviewMode", Rect(l, y, inner, 27),
                chat.reviewFirst || chat.attachResults ? "Review before applying" : "Edit code directly",
                chat.reviewFirst || chat.attachResults ? .eye : .edit, enabled: enabled && !chat.attachResults,
                tip: "Toggle direct edit or review before applying"
            ) { self.chat.reviewFirst.toggle() }
            y += 33
            let half = (inner - 4) / 2
            button("chatResults", Rect(l, y, half, 27),
                   chat.attachResults ? SolverReport.attached : SolverReport.attach,
                   on: chat.attachResults, enabled: enabled, tip: SolverReport.help) {
                self.chat.attachResults.toggle()
            }
            button("chatCopy", Rect(l + half + 4, y, half, 27), SolverReport.copy,
                   enabled: !s.changed) {
                guard let text = SolverReport.summary(self.s) else { self.showInfo(SolverReport.noReport); return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            }
            y += 33
        }
        if !chat.error.isEmpty {
            let error = chat.error
            button("error", Rect(l, y, inner, 32), error, .warning, tip: error) { self.showInfo(error) }
            y += 35
        }
        let pending = !chat.pending.isEmpty
        let foot = h - (pending ? 105 : 183)
        let area = Rect(l, y, inner, foot - y - 8)
        regions["conversation"] = area
        if chat.state.messages.isEmpty {
            let mid = min(y + 66, foot - 160)
            draw(.icon(Rect(l + 2, mid, 25, 25), .conversation, .blue))
            label("What would you like to change?", l, mid + 40, inner, .text, 15)
            label(
                chat.reviewFirst
                    ? "Review the diff before applying an edit." : "Changes stay in the editor until you save.",
                l, mid + 67, inner, .muted, 12)
            for (i, str) in [
                s.e.design.knobs.first.map { "Set " + $0.name + " to " + String(($0.lo + $0.hi) / 2) }
                    ?? "Add a parameter for the plate depth",
                s.e.design.spatial
                    ? "Rename Tube to Coupler"
                    : s.e.design.parts.contains(where: { $0.id == "Flag" })
                        ? "Rename Flag to Vane" : "Rename a component",
            ].enumerated() {
                button(
                    "suggest" + String(i), Rect(l, mid + 100 + Double(i) * 36, inner, 30), str, nil, .secondary
                ) {
                    self.chat.draft = str
                    self.prompt.synchronize(str, placeholder: "Describe a change…")
                    _ = self.prompt.focus()
                }
            }
        } else {
            let messages = chat.state.messages
            conversation.synchronize(messages: messages, in: area)
            draw(.clip(area))
            let start = list.hits.count
            for item in conversation.layout(messages: messages, in: area).items {
                let msg = messages[item.index]
                UIChatMessageDrawing.draw(
                    msg, layout: item.message, actions: actions[msg.id] ?? .init(), busy: chat.busy,
                    allowRetry: false, into: &list)
            }
            for i in start..<list.hits.count { list.hits[i].rect = list.hits[i].rect.clipped(to: area) }
            draw(.unclip)
        }
        if pending {
            prompt.view.isHidden = true
            let safe = chat.before == s.source
            label(
                safe ? "Review changes to " + s.title : "Source changed. Request a fresh edit.", l, foot, inner,
                safe ? .text : .warning)
            button("discard", Rect(l, foot + 36, inner * 0.44, 34), "Discard", nil, .secondary) {
                self.chat.pending = ""
                self.chat.note("Changes discarded.")
            }
            button(
                "apply", Rect(l + inner * 0.47, foot + 36, inner * 0.53, 34), "Apply edit", .check, .primary,
                enabled: safe
            ) {
                if self.chat.before == self.s.source && self.s.editInPlace(self.chat.pending) {
                    self.chat.pending = ""
                    self.code = true
                    self.chat.note("Applied to the editor. Save to write the file.")
                }
            }
            return
        }
        draw(.rounded(Rect(l, foot, inner, 119), 10, .canvas))
        draw(.roundedStroke(Rect(l, foot, inner, 119), 10, 1, prompt.focused ? .accent : .line))
        let input = Rect(l + 9, foot + 9, inner - 18, 63)
        if prompt.text != chat.draft || prompt.view.isHidden {
            prompt.synchronize(chat.draft, placeholder: "Describe a change…")
        }
        prompt.place(in: input, viewport: input, ink: .text, placeholderInk: .muted, editable: !chat.busy)
        draw(.icon(Rect(l + 12, foot + 86, 14, 14), .code, .muted))
        label(chat.busy ? chat.status : s.title, l + 32, foot + 84, inner - 88, .muted, 11)
        if chat.busy {
            button("stop", Rect(edge - 61, foot + 77, 34, 32), "", .stop, .secondary, tip: "Cancel request") {
                self.chat.cancel()
            }
        } else {
            button(
                "send", Rect(edge - 61, foot + 77, 34, 32), "", .send, .primary, enabled: canSend,
                tip: "Send   ⌘Return"
            ) { self.sendRequest() }
        }
        label(chat.attachResults ? SolverReport.footer : "AI requests share this file and prompt with OpenAI.", l, foot + 130, inner, .muted, 11)
        if !chat.key.isEmpty { label("API charges may apply.", l, foot + 148, inner, .muted, 11) }
    }
    func reviewPanel(_ r: Rect) {
        if diff == nil || diffText != chat.pending {
            diffText = chat.pending
            diff = UIDiff(before: chat.before, after: chat.pending, filename: s.title)
            diffY = 0
        }
        guard let d = diff else { return }
        let height = d.preferredHeight(width: r.width)
        diffMax = max(0, height - r.height)
        diffY = min(diffMax, diffY)
        let content = Rect(r.x, r.y - diffY, r.width, height)
        regions["diff"] = r
        regions["diffContent"] = content
        let first = list.hits.count
        draw(.clip(r))
        d.draw(id: "diff", in: content, visible: r, at: now, reducedMotion: true, into: &list)
        draw(.unclip)
        for i in first..<list.hits.count { list.hits[i].rect = list.hits[i].rect.clipped(to: r) }
    }
    func copyText(_ str: String) -> Bool {
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(str, forType: .string)
    }
    func chatAction(_ id: String) {
        let p = id.components(separatedBy: ".")
        switch id {
        case "diff.copy": _ = diff?.copy(at: now, using: copyText)
        case "diff.mode.unified", "diff.mode.split":
            diff?.select(id.hasSuffix("split") ? .split : .unified, at: now)
            diffY = 0
        default:
            if p.count == 4, p[1] == "rate", let rating = Int(p[3]) {
                actions[p[2], default: .init()].rate(rating)
            }
            if p.count == 3, p[1] == "copy", let msg = chat.state.messages.first(where: { $0.id == p[2] }) {
                actions[p[2], default: .init()].copied = copyText(msg.text)
            }
        }
    }
}
