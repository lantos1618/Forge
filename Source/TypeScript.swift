import Foundation
import JavaScriptCore

// The worker keeps the compiler warm. Each guest gets a new JavaScriptCore VM
// with no native objects, filesystem, imports or network bindings.
struct JSProgram: Codable {
    struct Row: Codable {
        var row: Int
        let kind, id: String
        let values: [Double]
    }
    struct Group: Codable {
        var row: Int
        var name: String
        var x: Double
        var y: Double
    }
    var settings: EngineSettings?
    var rows: [Row]
    var groups: [Group]
}

private struct TSReply: Codable {
    var program: JSProgram?
    var error: String?
}
private func checkJS(_ context: JSContext) throws {
    if let exception = context.exception {
        let error = String((exception.toString() ?? "JavaScript error").prefix(500))
        context.exception = nil
        throw EngineFailure(error)
    }
}
func workerMain() throws {
    let root = Bundle.main.resourceURL!.appendingPathComponent("TypeScript")
    func file(_ name: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
    }
    let compiler = JSContext()!
    compiler.evaluateScript(try file("vendor/typescript.js"))
    try checkJS(compiler)
    compiler.evaluateScript(try file("compiler.js"))
    try checkJS(compiler)
    var libs = ["physical.d.ts": try file("physical.d.ts")]
    for name in ["lib.es5.d.ts", "lib.decorators.d.ts", "lib.decorators.legacy.d.ts"] {
        libs[name] = try file("vendor/" + name)
    }
    let compile = compiler.objectForKeyedSubscript("createCompiler")!.call(withArguments: [libs])!
    try checkJS(compiler)
    let runtime = try file("runtime.js") + "\n" + file("physical.js")
    while let line = readLine() {
        // A stalled type check or infinite loop terminates only this worker.
        alarm(12)
        let reply: TSReply = autoreleasepool {
            do {
                let text = try JSONDecoder().decode(String.self, from: Data(line.utf8))
                let code = compile.call(withArguments: [text])
                try checkJS(compiler)
                guard let js = code?.toString() else { throw EngineFailure("TypeScript compilation failed") }
                alarm(2)
                let guest = JSContext()!
                guest.evaluateScript(runtime)
                try checkJS(guest)
                guest.evaluateScript("(()=>{\n" + js + "\n})()")
                try checkJS(guest)
                let result = guest.evaluateScript("__finishPhysical(); __finish()")?.toString()
                try checkJS(guest)
                guard let result, result.utf8.count <= 1_048_576 else {
                    throw EngineFailure("Invalid or excessive design output")
                }
                let program = try JSONDecoder().decode(JSProgram.self, from: Data(result.utf8))
                return TSReply(program: program)
            } catch { return TSReply(error: error.localizedDescription) }
        }
        alarm(0)
        var data = try JSONEncoder().encode(reply)
        data.append(10)
        try FileHandle.standardOutput.write(contentsOf: data)
    }
}

final class TSCompiler {
    static let shared = TSCompiler()
    private let lock = NSLock()
    private var process: Process?
    private var input = Pipe(), output = Pipe()
    private var cache = [String: JSProgram]()
    func build(_ source: String) throws -> JSProgram {
        lock.lock()
        defer { lock.unlock() }
        if let hit = cache[source] { return hit }
        if process?.isRunning != true {
            input = Pipe()
            output = Pipe()
            let worker = Process()
            worker.executableURL = Bundle.main.executableURL
            worker.arguments = ["--typescript-worker"]
            worker.environment = ["LANG": "en_US.UTF-8"]
            worker.standardInput = input
            worker.standardOutput = output
            try worker.run()
            process = worker
        }
        var request = try JSONEncoder().encode(source)
        request.append(10)
        try input.fileHandleForWriting.write(contentsOf: request)
        var bytes = Data()
        repeat {
            let chunk = output.fileHandleForReading.availableData
            guard !chunk.isEmpty else {
                process = nil
                throw EngineFailure(
                    "TypeScript worker stopped. Check for an infinite loop or excessive memory use.")
            }
            bytes.append(chunk)
        } while bytes.last != 10
        let reply = try JSONDecoder().decode(TSReply.self, from: bytes)
        guard let program = reply.program else { throw EngineFailure(reply.error ?? "Build failed") }
        guard program.rows.count <= 1024, program.groups.count <= 1024 else {
            throw EngineFailure("Assembly too large")
        }
        if cache.count >= 24 { cache.removeAll() }
        cache[source] = program
        return program
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var identifier: Bool {
        !isEmpty && first?.isNumber == false && allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
    var shortID: String { String(split(separator: ".").last ?? "") }
}
