import Foundation
import Testing

/// One answer line of `dirigible mcp`, parsed.
typealias Answer = [String: Any]

/// The protocol version of Claude Code 2.1.292 (the U2 probe of run 2026-10-07-mcp-cli).
let modernVersion = "2026-07-28"

/// Runs `dirigible mcp` with `lines` on stdin, from a file, and gives the answer lines, parsed.
/// It checks the frame rule (C15) on each line: a JSON object with `jsonrpc` 2.0 and an `id`,
/// with a null `id` only on a -32700 or -32600 error. It also checks that the server exits 0 at
/// the end of stdin (C16). With `socket`, the server is the bridge to that app socket (0046).
/// A notification line is an issue: a call with no progress token gets none (decision 0049).
func mcp(_ lines: [String], socket: URL? = nil, favorites: URL? = nil) async throws -> [Answer] {
    let all = try await mcpLines(lines, socket: socket, favorites: favorites)
    #expect(notifications(all).isEmpty, "stdout has notifications: \(notifications(all))")
    return all.filter { !isNotification($0) }
}

/// `mcp` with the notification lines too (a `method` and no `id`, decision 0049), in stdout order.
func mcpLines(_ lines: [String], socket: URL? = nil, favorites: URL? = nil) async throws -> [Answer] {
    let folder = TestTemp.root.appending(path: "dirigible-mcp-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let input = folder.appending(path: "stdin")
    try Data(lines.map { $0 + "\n" }.joined().utf8).write(to: input)
    let result = try await dirigible(["mcp"], input: input, socket: socket, favorites: favorites)
    #expect(result.status == 0, "dirigible mcp exited \(result.status): \(result.stderr)")
    #expect(result.stdout.isEmpty || result.stdout.hasSuffix("\n"), "the last stdout line has no newline")
    var answers: [Answer] = []
    for line in result.stdout.split(separator: "\n", omittingEmptySubsequences: false).dropLast() {
        let answer = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? Answer
        if let answer, answer["jsonrpc"] as? String == "2.0", isNotification(answer) {
            answers.append(answer)
            continue
        }
        guard let answer, answer["jsonrpc"] as? String == "2.0", let id = answer["id"] else {
            Issue.record("stdout has a line that is not a JSON-RPC answer: \(line)")
            answers.append([:])
            continue
        }
        if id is NSNull, ![-32700, -32600].contains(errorCode(answer)) {
            Issue.record("an answer has a null id but is not a -32700 or -32600 error: \(line)")
        }
        answers.append(answer)
    }
    return answers
}

func isNotification(_ line: Answer) -> Bool { line["method"] is String && line["id"] == nil }
func notifications(_ lines: [Answer]) -> [Answer] { lines.filter(isNotification) }

/// One request line with compact JSON.
func request(_ id: Any, _ method: String, _ params: [String: Any]? = nil) -> String {
    var object: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
    if let params { object["params"] = params }
    return line(object)
}

/// A request with the modern `_meta` protocol version, as Claude Code sends it.
func modernRequest(_ id: Any, _ method: String, _ params: [String: Any] = [:], version: String = modernVersion)
    -> String
{
    var params = params
    params["_meta"] = ["io.modelcontextprotocol/protocolVersion": version]
    return request(id, method, params)
}

/// Compact JSON. An object that is not JSON gives an empty line, which the server ignores.
func line(_ object: Any) -> String {
    let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    return String(decoding: data ?? Data(), as: UTF8.self)
}

/// The answer with `id`, or an empty answer and an issue.
func answer(_ answers: [Answer], id: AnyHashable) -> Answer {
    guard let found = answers.first(where: { ($0["id"] as? AnyHashable) == id }) else {
        Issue.record("no answer with id \(id) in \(answers)")
        return [:]
    }
    return found
}

/// The `error.code` of an answer, or nil for a result.
func errorCode(_ answer: Answer) -> Int? { (answer["error"] as? [String: Any])?["code"] as? Int }

func result(_ answer: Answer) -> [String: Any] { answer["result"] as? [String: Any] ?? [:] }

/// The tools of one `tools/list`.
func listedTools() async throws -> [[String: Any]] {
    let answers = try await mcp([modernRequest(1, "tools/list")])
    return try #require(result(answer(answers, id: 1))["tools"] as? [[String: Any]])
}

/// One call of `tool` with `arguments` on `package`, in its own server, and its result.
func callTool(_ tool: String, _ arguments: [String: Any], on package: TemporaryPackage) async throws -> (
    text: String, isError: Bool
) {
    let answers = try await mcp([toolCall(1, tool, arguments.merging(["package": package.path]) { $1 })])
    return toolResult(answer(answers, id: 1))
}

/// A new folder under /tmp, short enough for a socket path.
func shortFolder() -> URL? {
    var template = Array("/tmp/dmcp-\(getpid())-XXXXXX".utf8CString)
    return mkdtemp(&template).map { URL(filePath: String(cString: $0)) }
}

/// Starts `dirigible mcp` with a pipe on stdin and its stdout in the file `output`, writes `line`,
/// and runs `body`. It ends a server that still runs after `body`.
func withPipedMCP<T>(
    _ line: String, _ body: (_ output: URL, _ stdin: FileHandle, _ process: Process) async throws -> T
) async throws -> T {
    let folder = TestTemp.root.appending(path: "dirigible-mcp-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let output = folder.appending(path: "stdout")
    FileManager.default.createFile(atPath: output.path, contents: nil)
    let stdin = Pipe()
    let process = childProcess(dirigibleBinary, ["mcp"], in: folder)
    process.standardInput = stdin
    process.standardOutput = try FileHandle(forWritingTo: output)
    await Slots.shared.started()
    defer { Slots.shared.ended() }
    try process.run()
    defer { if process.isRunning { process.terminate() } }
    stdin.fileHandleForWriting.write(Data((line + "\n").utf8))
    return try await body(output, stdin.fileHandleForWriting, process)
}

/// Starts `dirigible mcp` with a pipe on stdin, writes `line`, and waits for the first stdout
/// line while stdin stays open. Then it closes stdin and waits for the exit. Each wait fails at the
/// hang bound, so a server that holds its answer until EOF fails the test and does not hang it (C16).
func mcpOverPipe(_ line: String) async throws -> (first: String?, status: Int32?) {
    try await withPipedMCP(line) { output, stdin, process in
        var first: String?
        await untilHolds("the server writes its first line") {
            let text = String(decoding: (try? Data(contentsOf: output)) ?? Data(), as: UTF8.self)
            first = text.firstIndex(of: "\n").map { String(text[..<$0]) }
            return first != nil
        }
        try stdin.close()
        await untilHolds("the server exits after stdin closes") { !process.isRunning }
        return (first, process.isRunning ? nil : process.terminationStatus)
    }
}

/// A modern `tools/call` request line. A `token` goes in `_meta.progressToken` (decision 0049).
func toolCall(_ id: Int, _ name: String, _ arguments: [String: Any], token: Any? = nil) -> String {
    guard let token else { return modernRequest(id, "tools/call", ["name": name, "arguments": arguments]) }
    let meta: [String: Any] = ["io.modelcontextprotocol/protocolVersion": modernVersion, "progressToken": token]
    return request(id, "tools/call", ["name": name, "arguments": arguments, "_meta": meta])
}

/// A `notifications/cancelled` line for the request `id`.
func cancelLine(_ id: Any) -> String {
    line(["jsonrpc": "2.0", "method": "notifications/cancelled", "params": ["requestId": id, "reason": "user"]])
}

/// The one text item of a tool result and its `isError`. It records an issue when the result has
/// another shape (C9: one text item, no `structuredContent`).
func toolResult(_ answer: Answer) -> (text: String, isError: Bool) {
    let result = result(answer)
    let content = result["content"] as? [[String: Any]] ?? []
    if content.count != 1 || content.first?["type"] as? String != "text" || result["structuredContent"] != nil {
        Issue.record("the tool result is not one text item: \(answer)")
    }
    return (content.first?["text"] as? String ?? "", result["isError"] as? Bool ?? true)
}

/// The text of a CLI error line, without "Error: " and the newline.
func errorText(_ result: CLIResult) -> String {
    String(result.stderr.dropFirst("Error: ".count).dropLast())
}

/// Starts `dirigible mcp` with the read end of its stdout closed (and of its stderr, with
/// `closesStderr`), sends one `ping`, and waits for the exit. Gives whether a signal ended it, the
/// exit status, and the stderr text.
func mcpWithClosedOutput(closesStderr: Bool) async throws -> (
    signaled: Bool, status: Int32?, stderr: String
) {
    let folder = TestTemp.root.appending(path: "dirigible-mcp-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let errors = folder.appending(path: "stderr")
    FileManager.default.createFile(atPath: errors.path, contents: nil)
    let (stdin, stdout, stderr) = (Pipe(), Pipe(), Pipe())
    let process = childProcess(dirigibleBinary, ["mcp"], in: folder)
    process.standardInput = stdin
    process.standardOutput = stdout
    process.standardError = closesStderr ? stderr : try FileHandle(forWritingTo: errors)
    await Slots.shared.started()
    defer { Slots.shared.ended() }
    try process.run()
    defer { if process.isRunning { process.terminate() } }
    try stdout.fileHandleForReading.close()
    if closesStderr { try stderr.fileHandleForReading.close() }
    stdin.fileHandleForWriting.write(Data((request(1, "ping") + "\n").utf8))
    try stdin.fileHandleForWriting.close()
    guard await untilHolds("the server exits", { !process.isRunning }) else { return (false, nil, "no exit") }
    let text = String(decoding: try Data(contentsOf: errors), as: UTF8.self)
    return (process.terminationReason == .uncaughtSignal, process.terminationStatus, text)
}
