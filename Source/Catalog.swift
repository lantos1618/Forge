import Foundation

let initialAssembly = 0
let examples: [(String, String)] = ["QEV", "Car"].map { name in
    let path = Bundle.main.resourceURL!.appendingPathComponent("Examples/" + name + ".ts")
    return (name, (try? String(contentsOf: path, encoding: .utf8))?.trimmed ?? "")
}

func checkCatalog() throws {
    for (name, text) in examples {
        guard !text.isEmpty else {
            throw EngineFailure(
                "The app is missing Examples/\(name).ts. Rebuild the app from its source folder.")
        }
        do { _ = try Design(text) } catch { throw EngineFailure(name + " · " + error.localizedDescription) }
    }
}
