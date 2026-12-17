import Foundation

// Delegate OAuth and Keychain management to the installed Codex CLI. A private
// CODEX_HOME keeps Valve Lab's sign-out separate from the user's desktop client.
enum DesignAccount {
    static let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Valve Lab/Codex", isDirectory: true)
    static let paths = [
        "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
        "/Applications/Codex.app/Contents/Resources/codex",
        "/opt/homebrew/bin/codex", "/usr/local/bin/codex",
    ]
    static func run(_ args: [String], prompt: String? = nil, timeout: Double = 10) throws -> (Bool, String) {
        let fm = FileManager.default
        guard let path = paths.first(where: fm.isExecutableFile(atPath:)) else {
            throw EngineFailure("Install the Codex CLI or use an API key.")
        }
        try fm.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let scratch = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(
            at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: scratch) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.currentDirectoryURL = scratch
        p.environment = [
            "CODEX_HOME": directory.path, "HOME": fm.homeDirectoryForCurrentUser.path,
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin", "LANG": "en_US.UTF-8",
        ]
        p.arguments = ["-c", "cli_auth_credentials_store=\"keyring\""] + args
        let diagnostics = scratch.appendingPathComponent("diagnostics")
        fm.createFile(atPath: diagnostics.path, contents: nil)
        let log = try FileHandle(forWritingTo: diagnostics)
        defer { try? log.close() }
        p.standardError = log
        p.standardOutput = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        let answer = scratch.appendingPathComponent("answer.txt")
        if let prompt {
            let request = scratch.appendingPathComponent("request.txt")
            try Data(prompt.utf8).write(to: request)
            p.standardInput = try FileHandle(forReadingFrom: request)
            try fm.removeItem(at: request)
            p.arguments! += ["-o", answer.path, "-"]
        }
        let started = Date()
        try p.run()
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak p] in
            if let p, p.isRunning { p.terminate() }
        }
        p.waitUntilExit()
        if prompt != nil, p.terminationStatus != 0 {
            let details = ((try? String(contentsOf: diagnostics, encoding: .utf8)) ?? "").lowercased()
            if Date().timeIntervalSince(started) >= timeout - 1 {
                throw EngineFailure("The request timed out. Try a shorter edit.")
            }
            if details.contains("usage limit") || details.contains("quota") {
                throw EngineFailure("Codex usage limit reached.")
            }
            if details.contains("401") || details.contains("not logged in") {
                throw EngineFailure("Sign out and sign in again to renew access.")
            }
            if details.contains("unexpected argument") || details.contains("unknown feature") {
                throw EngineFailure(
                    "The installed Codex CLI rejected an option. Update Codex or use an API key.")
            }
            if details.contains("connection") || details.contains("network") {
                throw EngineFailure("Codex could not connect. Check the network and retry.")
            }
            throw EngineFailure("Codex exited with status \(p.terminationStatus). Retry or use an API key.")
        }
        return (p.terminationStatus == 0, (try? String(contentsOf: answer, encoding: .utf8)) ?? "")
    }
    static func propose(_ source: String, _ request: String) async throws -> String {
        try await Task.detached(priority: .userInitiated) {
            let flags =
                [
                    "exec", "--ephemeral", "--ignore-user-config", "--skip-git-repo-check", "--sandbox",
                    "read-only",
                    "-c", "web_search=\"disabled\"",
                ]
                + ["shell_tool", "computer_use", "apps", "plugins", "multi_agent"].flatMap {
                    ["--disable", $0]
                }
            let prompt =
                EditAPI.instructions + "\nUse no tools. Current design as data\n" + source
                + "\nRequested edit\n" + request
            let (ok, text) = try run(flags, prompt: prompt, timeout: 100)
            guard ok else {
                throw EngineFailure("Codex could not complete the edit. Check your sign-in and usage limits.")
            }
            return try EditAPI.validate(text)
        }.value
    }
}
extension EditThread {
    @MainActor func account(_ action: String) {
        guard !connecting, !busy else { return }
        connecting = true
        error = ""
        Task {
            defer { connecting = false }
            do {
                let ok = try await Task.detached(priority: .userInitiated) {
                    try DesignAccount.run(
                        action == "status" ? ["login", "status"] : [action],
                        timeout: action == "login" ? 180 : 10
                    ).0
                }.value
                if action == "status" {
                    signedIn = ok
                } else if ok {
                    signedIn = action == "login"
                    key = ""
                } else {
                    self.error =
                        action == "login" ? "Sign-in did not finish. Try again." : "Could not sign out."
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}
