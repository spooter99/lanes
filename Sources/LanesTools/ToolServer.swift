import Foundation

/// The tools over MCP, the protocol every agent's program has for them: a line of JSON for each message.
/// It answers what it can by itself, and passes a tool's call on.
///
/// Programs up to 2025-11-25 begin with `initialize`. Newer ones (2026-07-28) say their version with each
/// request instead, and ask `server/discover` first; Claude Code tries that before the other.
public final class ToolServer: @unchecked Sendable {
    /// Newest first.
    static let handshakes = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"], newest = "2026-07-28"
    private static let versionKey = "io.modelcontextprotocol/protocolVersion"

    private let version: String
    private let write: @Sendable (Data) -> Void
    private let call: @Sendable (_ tool: String, _ arguments: Data, _ line: ToolCallLine) -> ToolReply
    private let lock = NSLock()
    /// Calls under way, by the id the program gave them.
    private var open: [String: ToolCallLine] = [:]

    /// - Parameters:
    ///   - write: gets each answer as one whole line. Called from several threads.
    ///   - call: runs a tool and waits for it, on a thread of its own.
    public init(version: String, write: @escaping @Sendable (Data) -> Void, call: @escaping @Sendable (String, Data, ToolCallLine) -> ToolReply) {
        (self.version, self.write, self.call) = (version, write, call)
    }

    public func take(_ line: Data) {
        guard !line.isEmpty else { return }
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { fail(NSNull(), -32700, "That isn't JSON."); return }
        guard let method = message["method"] as? String else { return }
        let given = message["params"] as? [String: Any] ?? [:]
        guard let id = message["id"], !(id is NSNull) else {
            if method == "notifications/cancelled", let given = given["requestId"] { lock.withLock { open.removeValue(forKey: Self.key(given)) }?.giveUp() }
            return
        }
        // Said with the request itself: the newer way.
        let said = (given["_meta"] as? [String: Any])?[Self.versionKey] as? String
        if let said, said != Self.newest, !Self.handshakes.contains(said) {
            fail(id, -32022, "Unsupported protocol version", ["supported": [Self.newest], "requested": said])
            return
        }
        let isNew = said == Self.newest
        switch method {
        case "initialize":
            let asked = given["protocolVersion"] as? String
            answer(id, ["protocolVersion": asked.flatMap { Self.handshakes.contains($0) ? $0 : nil } ?? Self.handshakes[0],
                        "capabilities": ["tools": [:]], "serverInfo": about, "instructions": ToolList.about], new: false)
        case "server/discover":
            answer(id, ["supportedVersions": [Self.newest], "capabilities": ["tools": [:]], "instructions": ToolList.about, "ttlMs": 3_600_000, "cacheScope": "public"], new: true)
        case "ping": answer(id, [:], new: isNew)
        case "tools/list":
            answer(id, isNew ? ["tools": ToolList.listed, "ttlMs": 3_600_000, "cacheScope": "public"] : ["tools": ToolList.listed], new: isNew)
        case "tools/call":
            guard let name = given["name"] as? String, ToolList.names.contains(name) else { fail(id, -32602, "There's no tool called \(given["name"] ?? "that")."); return }
            guard let arguments = try? JSONSerialization.data(withJSONObject: given["arguments"] as? [String: Any] ?? [:]) else { return }
            let key = Self.key(id), line = ToolCallLine()
            lock.withLock { open[key] = line }
            let box = Box(id)
            Thread.detachNewThread { [self] in
                let reply = call(name, arguments, line)
                // Given up meanwhile: then nothing more is said about it.
                guard lock.withLock({ open.removeValue(forKey: key) }) != nil else { return }
                answer(box.id, ["content": [["type": "text", "text": reply.text]], "isError": reply.isError], new: isNew)
            }
        default: fail(id, -32601, "Method not found")
        }
    }

    private var about: [String: Any] { ["name": ToolList.server, "title": "Lanes", "version": version] }

    private func answer(_ id: Any, _ result: [String: Any], new: Bool) {
        var result = result
        if new {
            result["resultType"] = "complete"
            result["_meta"] = ["io.modelcontextprotocol/serverInfo": about]
        }
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func fail(_ id: Any, _ code: Int, _ words: String, _ data: [String: Any]? = nil) {
        var error: [String: Any] = ["code": code, "message": words]
        error["data"] = data
        send(["jsonrpc": "2.0", "id": id, "error": error])
    }

    private func send(_ message: [String: Any]) { if let line = Wire.line(message) { write(line) } }

    /// 1 and "1" are two ids.
    private static func key(_ id: Any) -> String { id is String ? "s\(id)" : "n\(id)" }

    /// A JSON id, a string or a number, on its way to another thread.
    private struct Box: @unchecked Sendable {
        let id: Any
        init(_ id: Any) { self.id = id }
    }
}

/// The program itself: what it's told on its input it answers on its output, until the input closes.
public enum ToolProgram {
    public static let socketVariable = "LANES_TOOLS_SOCKET", secretVariable = "LANES_TOOLS_SECRET", versionVariable = "LANES_TOOLS_VERSION"

    public static func run(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> Never {
        signal(SIGPIPE, SIG_IGN)
        let socket = environment[socketVariable] ?? "", secret = environment[secretVariable] ?? "", writing = NSLock()
        let server = ToolServer(version: environment[versionVariable] ?? "1", write: { line in
            writing.withLock { if !Wire.write(line, to: STDOUT_FILENO) { exit(0) } }
        }, call: { tool, arguments, line in ask(tool, arguments, secret: secret, socket: socket, line) })
        var text: UnsafeMutablePointer<CChar>?, room = 0
        while true {
            let count = getline(&text, &room, stdin)
            guard count > 0, let text else { exit(0) }
            server.take(Data(bytes: text, count: count).trimmingNewline)
        }
    }

    public static func ask(_ tool: String, _ arguments: Data, secret: String, socket: String, _ line: ToolCallLine) -> ToolReply {
        guard !secret.isEmpty else { return ToolReply("These tools only work in a conversation that leads a project in Lanes.", isError: true) }
        switch line.ask(ToolRequest(secret: secret, tool: tool, arguments: arguments), at: socket) {
        case .success(let reply): return reply
        case .failure(.notThere): return ToolReply("Lanes isn't open, so the project's chats can't be reached. Tell the person; it works again once Lanes is open.", isError: true)
        case .failure(.wentAway): return ToolReply("Lanes closed before it answered. Tell the person; it works again once Lanes is open.", isError: true)
        }
    }
}

private extension Data {
    var trimmingNewline: Data {
        var end = endIndex
        while end > startIndex, [UInt8(ascii: "\n"), UInt8(ascii: "\r")].contains(self[end - 1]) { end -= 1 }
        return self[..<end]
    }
}
