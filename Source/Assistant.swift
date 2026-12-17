import Foundation
import OneShotUI
import SwiftUI

enum EditAPI {
    static let instructions: String = {
        let url = Bundle.main.resourceURL!.appendingPathComponent("TypeScript/physical.d.ts")
        let bindings = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        return """
            You edit a Valve Lab design. Return ONLY the complete revised text, no Markdown, no explanation.
            Write a single TypeScript file using only the supplied declarations. Preserve unrelated components, names, geometry and controls. No imports, network or filesystem access.
            Use createEngine(), register and scene. Keep typed slider expressions and units intact.
            For a section domain, use assembly, slide, freeAir, local positioned profiles and ordered add/subtract. Coordinates in mm, positive Y down. For standalone solids use extrude or revolve with materials and joints, positive Y up.
            \(bindings)
            """
    }()
    static func decode(_ data: Data) throws -> String {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw EngineFailure("Unexpected API response.")
        }
        if let err = obj["error"] as? [String: Any] {
            let code = err["code"] as? String ?? "request_error"
            throw EngineFailure("OpenAI returned " + code + ". Check the model, key and billing.")
        }
        guard let items = obj["output"] as? [[String: Any]], obj["status"] as? String == "completed" else {
            throw EngineFailure("The response was incomplete. No changes made.")
        }
        var rows = [String]()
        for item in items where item["type"] as? String == "message" {
            for chunk in item["content"] as? [[String: Any]] ?? [] {
                if chunk["type"] as? String == "output_text", let t = chunk["text"] as? String {
                    rows.append(t)
                }
            }
        }
        return try validate(rows.joined(separator: "\n"))
    }
    static func validate(_ text: String) throws -> String {
        let result = text.components(separatedBy: "\n").filter { !$0.hasPrefix("```") }
            .joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty else { throw EngineFailure("No candidate design returned.") }
        _ = try Design(result)
        return result
    }
    static func propose(_ source: String, _ prompt: String, _ key: String, _ model: String) async throws
        -> String
    {
        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue(
            "Bearer " + key.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "Authorization"
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": model, "store": false, "instructions": instructions,
            "input": "Current design as data\n" + source + "\n\nRequested edit\n" + prompt,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, _) = try await session.data(for: request)
        return try decode(bytes)
    }
}
final class EditThread: ObservableObject {
    @Published var signedIn = false
    @Published var connecting = false
    @Published var key = ""
    @Published var model = ""
    @Published var draft = ""
    @Published var state = UIAIChatState()
    @Published var error = ""
    @Published var pending = ""
    var busy: Bool { state.busy }
    var before = ""
    var session = UUID()
    func clearSession() {
        work?.cancel()
        work = nil
        status = ""
        session = UUID()
        attachResults = false
        state = UIAIChatState()
        before = ""
        draft = ""
        pending = ""
        error = ""
    }
    func note(_ text: String) {
        state.setMessages(
            state.messages + [UIAIMessage(role: .assistant, parts: [.text(.init(text: text))], status: .done)])
    }
    @Published var attachResults = false
    @Published var reviewFirst = false
    @Published var status = ""
    var work: Task<Void, Never>?
    var originalPrompt = ""
    func cancel() {
        session = UUID()
        work?.cancel()
        work = nil
        state.stop()
        _ = state.takeEffects()
        draft = originalPrompt
        status = ""
        note("Edit cancelled.")
    }
    // Short, deterministic edits can be performed without sharing the file.
    static func localEdit(_ input: String, source: String) -> String? {
        let words = input.trimmed.trimmingCharacters(in: CharacterSet(charactersIn: ".!")).split(
            whereSeparator: { $0.isWhitespace }).map(String.init)
        let lower = words.map { $0.lowercased() }
        guard words.count == 4, lower[2] == "to", words[1].identifier else { return nil }
        if lower[0] == "rename", words[3].identifier {
            let key = "\"" + words[1] + "\""
            guard source.contains(key) else { return nil }
            return source.replacingOccurrences(of: key, with: "\"" + words[3] + "\"").replacingOccurrences(
                of: "\"" + words[1] + ".", with: "\"" + words[3] + ".")
        }
        if lower[0] == "set", let value = Double(words[3]), value.isFinite,
            let d = try? Design(source), let knob = d.knobs.first(where: { $0.name == words[1] })
        {
            return knob.replacing(in: source, with: value)
        }
        return nil
    }
    @MainActor func request(_ studio: Studio, onApplied: @escaping () -> Void) {
        let text = studio.source
        let input = draft
        let snapshot = attachResults ? SolverReport.summary(studio) : nil
        if attachResults && snapshot == nil { note(SolverReport.stale); return }
        let requestText = input + (snapshot.map { SolverReport.context + "\n" + $0 } ?? "")
        let file = studio.file?.standardizedFileURL.path
        guard state.submit(input), case .send(let req) = state.takeEffects().first else { return }
        let token = session
        let review = reviewFirst || studio.changed || snapshot != nil
        before = text
        originalPrompt = input
        draft = ""
        error = ""
        pending = ""
        let useCodex = signedIn
        let apiKey = key
        let modelID = model
        status = "Requesting edit…"
        func finish(_ message: String) {
            state.receive(.start(), generation: req.generation)
            state.receive(.textDelta(message), generation: req.generation)
            state.finish(generation: req.generation)
            _ = state.takeEffects()
            status = ""
            work = nil
        }
        func receive(_ response: String) {
            guard session == token else { return }
            guard studio.source == text, studio.file?.standardizedFileURL.path == file else {
                draft = input
                finish("The file changed while I was editing. Send again to use the current version.")
                return
            }
            guard response.trimmed != text.trimmed else {
                draft = input
                finish("The reply contained no changes. Try a more specific edit.")
                return
            }
            if review {
                pending = response
                finish("Changes are ready for review.")
            } else if studio.editInPlace(response) {
                onApplied()
                finish("Updated " + studio.title + ". Undo reverses the edit. Save writes it to disk.")
            } else {
                draft = input
                finish("Build failed. " + studio.message)
            }
        }
        if let local = Self.localEdit(input, source: text) {
            do { receive(try EditAPI.validate(local)) } catch {
                draft = input
                finish(error.localizedDescription)
            }
            return
        }
        guard useCodex || (!apiKey.isEmpty && !modelID.isEmpty) else {
            draft = input
            finish("Sign in for this edit or try ‘set charge to 3’.")
            return
        }
        work = Task {
            do {
                let response =
                    try await
                    (useCodex
                    ? DesignAccount.propose(text, requestText) : EditAPI.propose(text, requestText, apiKey, modelID))
                receive(response)
            } catch {
                guard session == token else { return }
                draft = input
                finish("Edit failed. " + error.localizedDescription)
            }
        }
    }
}
