import AppKit
import SwiftUI

private enum TurnPreview {
    static let option = "--turn-preview", model = "--model"
    static let supply = 12_288, discharge = 8_192
    static let failure = "Turn preview failed to build"
}

final class Delegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    var studio: Studio!
    var pendingDesign: URL?
    func application(_ sender: NSApplication, open urls: [URL]) {
        guard
            let url = urls.first(where: {
                $0.isFileURL && $0.pathExtension.lowercased() == "ts"
            })
        else {
            return
        }
        guard studio != nil, window != nil else {
            pendingDesign = url
            return
        }
        studio.playing = false
        (window.contentView as? Workspace)?.openDocument(url)
        window.makeKeyAndOrderFront(nil)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            let engine = try Engine()
            studio = try Studio(engine)
            if CommandLine.arguments.contains("--pressure") { studio.field = .pressure }
            if CommandLine.arguments.contains("--thermal") { studio.palette = .thermal }
            if CommandLine.arguments.contains("--density") { studio.field = .density }
            if CommandLine.arguments.contains("--curl") { studio.field = .curl }
            if CommandLine.arguments.contains("--origin") { studio.field = .origin }
            if let index = CommandLine.arguments.firstIndex(of: "--example"),
                index + 1 < CommandLine.arguments.count,
                let k = examples.firstIndex(where: { $0.0 == CommandLine.arguments[index + 1] })
            {
                studio.load(k)
            }
            if CommandLine.arguments.contains("--vent-preview") {
                studio.reset()
                studio.setTarget(1)
                studio.run(22016)
                studio.setTarget(0)
                studio.run(9216)
                studio.toggleGenerator()
                studio.run(2048)
            }
            if CommandLine.arguments.contains("--exhaust") {
                studio.e.setManual(1)
                studio.run(1456)
            }
            if CommandLine.arguments.contains("--flex") {
                studio.reset()
                studio.run(1344)
                studio.tab = 3
            }
            if CommandLine.arguments.contains("--editor") { studio.tab = 1 }
            if CommandLine.arguments.contains("--ai") { studio.tab = 2 }
            if CommandLine.arguments.contains("--timeline") {
                studio.reset()
                studio.run(3328)
                studio.seek(1399)
            }
            if CommandLine.arguments.contains("--material-preview") {
                studio.reset()
                studio.run(4096)
                studio.seek(2480)
            }
            if let i = CommandLine.arguments.firstIndex(of: "--record-cycle"),
                i + 1 < CommandLine.arguments.count
            {
                try recordCycle(studio, to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
                exit(0)
            }
            let view = try Workspace(s: studio)
            // Apply preview controls after the temporary project has loaded its starter.
            if CommandLine.arguments.contains("--preview"), CommandLine.arguments.contains("--seat-preview") {
                if let i = CommandLine.arguments.firstIndex(of: "--charge"),
                    i + 1 < CommandLine.arguments.count,
                    let value = Double(CommandLine.arguments[i + 1]),
                    let knob = studio.e.design.knobs.first(where: { $0.name == "charge" })
                {
                    studio.adjust(knob, value)
                }
                studio.reset()
                studio.setTarget(1)
                studio.run(8192)
            }
            if CommandLine.arguments.contains("--vent-preview") { view.metric = 2 }
            if CommandLine.arguments.contains("--product") { view.metric = 5 }
            let available = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1300, height: 900)
            let size = CGSize(width: min(1220, available.width - 24), height: min(870, available.height - 54))
            window = NSWindow(
                contentRect: .init(origin: .zero, size: size),
                styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Valve Lab"
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(red: 0.10, green: 0.102, blue: 0.114, alpha: 1)
            window.titleVisibility = .visible
            window.titlebarAppearsTransparent = true
            window.contentView = view
            window.contentMinSize = NSSize(width: 940, height: 680)
            window.setContentSize(size)
            window.center()
            window.delegate = self
            let menu = NSMenu()
            NSApp.mainMenu = menu
            let appmenu = NSMenu()
            menu.addItem(withTitle: "Valve Lab", action: nil, keyEquivalent: "").submenu = appmenu
            appmenu.addItem(
                withTitle: "Quit Valve Lab", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
            view.installMenus(menu)
            let edit = NSMenu(title: "Edit")
            menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
            for (label, key, action) in [
                ("Undo", "z", "undo:"), ("Redo", "Z", "redo:"), ("Cut", "x", "cut:"), ("Copy", "c", "copy:"),
                ("Paste", "v", "paste:"), ("Select All", "a", "selectAll:"),
            ] {
                edit.addItem(withTitle: label, action: Selector(action), keyEquivalent: key)
            }
            if CommandLine.arguments.contains("--ui-test") {
                try view.exerciseWorkspace()
                exit(0)
            }
            if let i = CommandLine.arguments.firstIndex(of: "--preview"), i + 1 < CommandLine.arguments.count {
                let url = URL(fileURLWithPath: CommandLine.arguments[i + 1])
                let small = CommandLine.arguments.contains("--compact")
                window.setContentSize(
                    small ? CGSize(width: 1120, height: 750) : CGSize(width: 1220, height: 870))
                if CommandLine.arguments.contains(TurnPreview.option) {
                    let input = try QEVFixture.source(bar: QEVFixture.previewBar)
                    guard studio.apply(input, remember: false) else { throw EngineFailure(TurnPreview.failure) }
                    studio.e.cadence.automatic = true
                    studio.setTarget(1)
                    studio.run(TurnPreview.supply)
                    studio.setTarget(0)
                    studio.run(TurnPreview.discharge)
                    if let failure = studio.e.failure { throw EngineFailure(failure) }
                    studio.setView(CommandLine.arguments.contains(TurnPreview.model))
                    studio.field = .pressure
                    studio.labels = false
                    studio.streamlines = true
                }
                if CommandLine.arguments.contains("--cells") { studio.showCells = true }
                if let j = CommandLine.arguments.firstIndex(of: "--focus"), j + 1 < CommandLine.arguments.count
                {
                    let id = CommandLine.arguments[j + 1]
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        self.studio.framePart(id)
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    view.layoutSubtreeIfNeeded()
                    if CommandLine.arguments.contains("--review") { view.previewChanges() }
                    if CommandLine.arguments.contains("--detail") {
                        self.studio.frameValve(view.field.bounds.size)
                    }
                    view.prepareSnapshot()
                    guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
                    view.cacheDisplay(in: view.bounds, to: rep)
                    guard let png = rep.representation(using: .png, properties: [:]) else { exit(2) }
                    do { try png.write(to: url, options: .atomic) } catch {
                        print(error.localizedDescription)
                        exit(2)
                    }
                    exit(0)
                }
            } else {
                if let url = pendingDesign {
                    (window.contentView as? Workspace)?.openDocument(url)
                    pendingDesign = nil
                }
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
        } catch {
            if CommandLine.arguments.contains("--record-cycle") || CommandLine.arguments.contains("--preview")
                || CommandLine.arguments.contains("--ui-test")
            {
                print(error.localizedDescription)
                exit(1)
            }
            NSAlert(error: error).runModal()
            NSApp.terminate(nil)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        mayDiscard() ? .terminateNow : .terminateCancel
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard mayDiscard() else { return false }
        if let studio { studio.baseline = studio.source }
        return true
    }
    func mayDiscard() -> Bool {
        guard let s = studio, s.source != s.baseline else { return true }
        s.playing = false
        let alert = NSAlert()
        alert.messageText = "Discard unsaved design changes?"
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard")
        return alert.runModal() == .alertSecondButtonReturn
    }
}
if CommandLine.arguments.dropFirst().first == "--typescript-worker" {
    try workerMain()
    exit(0)
}
if let first = CommandLine.arguments.dropFirst().first,
    [
        "--spatial", "--check-components", "--profile-cycle", "--profile", "--test", "--compile", "--run",
        "--reference", SolverReport.command,
    ].contains(first)
{
    do {
        try runCLI(Array(CommandLine.arguments.dropFirst()))
        exit(0)
    } catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
}
let app = NSApplication.shared
let delegate = Delegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
