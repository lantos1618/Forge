import AppKit
import CryptoKit
import OneShotUI
import UniformTypeIdentifiers

/// A tree is an index of real documents. Row IDs are relative to a single root.
/// Only read a document's contents on explicit open.
struct ProjectFiles {
    private static let previousStarters: [String:Set<String>] = [
        "QEV":[
            "c1e3e0d4d20cbfe252c0e72c78e50f2e88d1ad237456f26f185ac3fad45328db",
            "3a2cb09abb55703f68ffb327b72ab469bf2eef7bec4a4aaae64f52a5d6bb95a3",
            "158ffc47e9e003ebfb12a542d71fe08e72dfe8555d7836ff2e6eddcc269441b9"
        ],
        "Car":["1b3269fa8d601a7b455ae454235adf10fecff4479d88da41c676d7b16aba4be8"]
    ]
    let root: URL
    var urls: [String: URL] = [:]
    var nodes: [UIVirtualTree.Node] = []
    var limited = false
    private var remaining = 10000
    static func seed(in parent: URL) throws -> URL {
        let root = parent.appendingPathComponent("Designs", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let marker = root.appendingPathComponent(".initialized")
        if !fm.fileExists(atPath: marker.path) {
            for (name, source) in examples {
                let url = root.appendingPathComponent(name + ".ts")
                if !fm.fileExists(atPath: url.path) {
                    try Data((source + "\n").utf8).write(to: url, options: .withoutOverwriting)
                }
            }
            try Data().write(to: marker)
        }
        // Only migrate a known unmodified bundled starter. Never overwrite a user edit.
        for (name,updated) in examples where !updated.isEmpty {
            let old = root.appendingPathComponent(name + ".ts")
            guard let digest = previousStarters[name], let data = try? Data(contentsOf: old),
                digest.contains(SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined()) else { continue }
            try write(updated + "\n", to: old, expected: String(decoding: data, as: UTF8.self))
        }
        return root
    }
    init(root: URL) throws {
        self.root = root.standardizedFileURL
        nodes = try scan(self.root, "", 0)
    }
    private mutating func scan(_ dir: URL, _ prefix: String, _ depth: Int) throws -> [UIVirtualTree.Node] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey, .isPackageKey]
        let items = try FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        var folders = [UIVirtualTree.Node]()
        var files = [UIVirtualTree.Node]()
        for url in items.sorted(by: {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }) {
            guard remaining > 0, depth < 32 else {
                limited = true
                break
            }
            remaining -= 1
            let name = url.lastPathComponent
            let id = prefix + name
            guard let v = try? url.resourceValues(forKeys: keys), v.isSymbolicLink != true else { continue }
            if v.isDirectory == true {
                guard v.isPackage != true, !["node_modules", "DerivedData", "build", "dist"].contains(name)
                else { continue }
                do {
                    let children = try scan(url, id + "/", depth + 1)
                    folders.append(.init(id, name, children: children))
                } catch { limited = true }
            } else if v.isRegularFile == true, url.pathExtension.lowercased() == "ts",
                !name.lowercased().hasSuffix(".d.ts")
            {
                files.append(.init(id, name, icon: .code))
            } else {
                continue
            }
            urls[id] = url
        }
        return folders + files
    }
    func id(_ url: URL?) -> String? {
        guard let url else { return nil }
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(root.path + "/") else { return nil }
        return String(path.dropFirst(root.path.count + 1))
    }
    static func read(_ url: URL) throws -> String {
        try fileSource(url.path).replacingOccurrences(of: "\r\n", with: "\n")
    }
    static func write(_ text: String, to url: URL, expected: String? = nil) throws {
        guard text.utf8.count <= 131072 else {
            throw EngineFailure("Design exceeds 128 KB. Shorten it before saving.")
        }
        if let expected, (try? read(url)) != expected {
            throw EngineFailure("This file changed on disk. Use Save As to keep your edits or reopen the file.")
        }
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}
extension Workspace {
    func startProject() {
        do {
            let fm = FileManager.default
            let parent =
                preview
                ? fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                : try fm.url(
                    for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
                ).appendingPathComponent("ValveLab/Projects")
            if preview { scratch = parent }
            let root = try ProjectFiles.seed(in: parent)
            starter = root
            try index(root)
            let i = s.selected
            let id = examples[i].0 + ".ts"
            if let url = project?.urls[id], let t = try? ProjectFiles.read(url), t.trimmed == s.source.trimmed {
                s.file = url
                s.source = t
                s.committed = t
                s.baseline = t
                selectFile = id
                if files.rect(for: id) == nil { try index(root) }
            } else if let url = project?.urls[id] {
                openDocument(url)
            }
        } catch { s.message = error.localizedDescription }
    }
    func index(_ root: URL) throws {
        let next = try ProjectFiles(root: root)
        let same = project?.root.path == next.root.path
        project = next
        var expanded: Set<String> = same ? files.expanded : []
        if var id = next.id(s.file) {
            while let slash = id.lastIndex(of: "/") {
                id = String(id[..<slash])
                expanded.insert(id)
            }
        }
        files = UIVirtualTree(nodes: next.nodes, defaultExpanded: expanded, compact: true, lines: true)
        selectFile = next.id(s.file)
        if next.limited { s.message = "Some folders were skipped. Open a smaller folder to see more." }
        refresh()
    }
    func refreshFiles(_ root: URL? = nil) {
        guard let url = root ?? project?.root else { return }
        do { try index(url) } catch { s.message = error.localizedDescription }
    }
    func canReplace() -> Bool {
        s.playing = false
        return (NSApp.delegate as? Delegate)?.mayDiscard() ?? (s.source == s.baseline)
    }
    func openDocument(_ url: URL) {
        guard canReplace() else {
            refreshFiles()
            return
        }
        do {
            let text = try ProjectFiles.read(url)
            let valid = s.apply(text, remember: false)
            s.hasBuild = valid
            s.file = url
            s.selected = -1
            s.source = text
            s.baseline = text
            s.undo = []
            s.pick("")
            s.tool = .move
            if valid {
                s.z = (s.e.design.settings.z ?? 0) / s.e.design.scale
                s.refreshSection()
                s.fit()
            } else {
                code = true
            }
            s.chat.clearSession()
            actions.removeAll()
            conversation = UIConversation()
            if project?.id(url) == nil {
                refreshFiles(url.deletingLastPathComponent())
            } else if let id = project?.id(url), files.rect(for: id) == nil {
                refreshFiles()
            }
            selectFile = project?.id(url)
            refresh()
        } catch {
            s.message = error.localizedDescription
            refreshFiles()
        }
    }
    var currentDirectory: URL? {
        if let id = files.selectedID, let url = project?.urls[id] {
            return url.hasDirectoryPath ? url : url.deletingLastPathComponent()
        }
        return project?.root
    }
    func choose(_ folder: Bool) {
        s.playing = false
        let p = NSOpenPanel()
        p.canChooseDirectories = folder
        p.canChooseFiles = !folder
        if !folder { p.allowedContentTypes = ["ts"].compactMap { UTType(filenameExtension: $0) } }
        guard p.runModal() == .OK, let url = p.url else { return }
        s.sidebar = true
        if regions["files"] == nil { toggleFiles() }
        if folder { refreshFiles(url) } else { openDocument(url) }
    }
    func newFolder() {
        guard let dir = currentDirectory,
            let name = ask("New folder in " + dir.lastPathComponent, "Untitled", "Create"), !name.isEmpty,
            !name.contains("/"), !name.hasPrefix(".")
        else { return }
        do {
            try FileManager.default.createDirectory(
                at: dir.appendingPathComponent(name), withIntermediateDirectories: false)
            refreshFiles()
        } catch { s.message = error.localizedDescription }
    }
    func save(as copy: Bool = false, new: Bool = false) {
        s.playing = false
        if new && !canReplace() { return }
        let usePanel = copy || new || s.file == nil
        let text =
            new
            ? "const engine = createEngine()\nconst part = square(Materials.Steel, mm(10)).extrude(mm(5)).fixed()\nengine.scene([part])\n"
            : s.source
        let url: URL
        if usePanel {
            let p = NSSavePanel()
            let ext = "ts"
            if let type = UTType(filenameExtension: ext) { p.allowedContentTypes = [type] }
            p.directoryURL = currentDirectory
            p.nameFieldStringValue =
                new ? "Untitled.ts" : (s.file?.deletingPathExtension().lastPathComponent ?? s.title) + "." + ext
            guard p.runModal() == .OK, let target = p.url else { return }
            url = target
        } else {
            url = s.file!
        }
        do {
            try ProjectFiles.write(text, to: url, expected: usePanel ? nil : s.baseline)
            if new {
                s.baseline = s.source
                openDocument(url)
                code = true
            } else {
                s.file = url
                s.baseline = text
                s.message = ""
            }
            if usePanel {
                refreshFiles(project?.id(url) == nil ? url.deletingLastPathComponent() : nil)
            } else {
                refresh()
            }
        } catch { s.message = error.localizedDescription }
    }
}
