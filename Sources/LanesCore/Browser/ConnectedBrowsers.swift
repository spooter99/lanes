import Foundation

/// A Chrome browser (one Claude extension) connected to an account, as Claude in Chrome lists it.
public struct ConnectedBrowser: Equatable, Identifiable, Sendable {
    /// The extension's own id for this browser, steady across checks.
    public let deviceId: String
    /// The extension's name for it, e.g. "Browser 1".
    public let name: String
    /// e.g. "macOS".
    public let osPlatform: String?
    public let connectedAt: Date?
    /// Its system is this computer's: a weak hint, since another Mac says so too.
    public let isLocal: Bool?
    /// On this computer (now or recently), when Claude Code knows.
    public let onThisComputer: Bool?
    /// The browser the account's sessions use when several are connected.
    public let inUse: Bool
    public var id: String { deviceId }

    public init(deviceId: String, name: String, osPlatform: String? = nil, connectedAt: Date? = nil,
                isLocal: Bool? = nil, onThisComputer: Bool? = nil, inUse: Bool = false) {
        self.deviceId = deviceId
        self.name = name
        self.osPlatform = osPlatform
        self.connectedAt = connectedAt
        self.isLocal = isLocal
        self.onThisComputer = onThisComputer
        self.inUse = inUse
    }

    /// On another computer: Claude Code says so, or its system isn't this computer's.
    public var elsewhere: Bool {
        if let onThisComputer { return !onThisComputer }
        return isLocal == false
    }

    /// On another computer, with what the person said first: Claude Code can't always tell
    /// another Mac from this one. A browser with a profile on this Mac is here.
    public func elsewhere(_ label: BrowserLabel?) -> Bool {
        if let said = label?.elsewhere { return said }
        if label?.profile != nil { return false }
        return elsewhere
    }
}

/// Which browsers are connected to an account. Only Claude Code knows (the list comes with the
/// account), so Lanes asks Claude in Chrome's own tool server, which `claude --claude-in-chrome-mcp`
/// runs on its own: one MCP request for the list tool, over stdin and stdout. No model request, so
/// it costs nothing and works when the account is out of usage. Both the flag and the tool are
/// undocumented (PLAN.md §4.9).
public enum ConnectedBrowsers {
    /// Claude in Chrome's tool that lists the account's browsers.
    public static let listTool = "list_connected_browsers"
    /// The id of the request that calls it.
    static let callId = 2

    /// What a check found.
    public enum Answer: Equatable, Sendable {
        /// The browsers connected now (none when the list is empty).
        case browsers([ConnectedBrowser])
        /// The tool answered without a list, e.g. no browser is connected.
        case noList(String)
        /// The tool or the server reported a problem.
        case failed(String)
    }

    /// What Lanes sends the server: the MCP greeting, then the call. Nothing else is allowed.
    public static let requests: Data = {
        let messages: [[String: Any]] = [
            ["jsonrpc": "2.0", "id": 1, "method": "initialize",
             "params": ["protocolVersion": "2025-06-18", "capabilities": [String: Any](),
                        "clientInfo": ["name": "Lanes", "version": "1"]]],
            ["jsonrpc": "2.0", "method": "notifications/initialized"],
            ["jsonrpc": "2.0", "id": callId, "method": "tools/call",
             "params": ["name": listTool, "arguments": [String: Any]()]],
        ]
        let lines = messages.map { try! JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        return Data(lines.map { $0 + Data("\n".utf8) }.joined())
    }()

    /// The server has answered the call (so Lanes can close it).
    @Sendable public static func answered(_ output: Data) -> Bool {
        reply(in: output) != nil
    }

    /// The answer in the server's output, or nil when it never answered the call.
    public static func parse(_ output: Data) -> Answer? {
        guard let reply = reply(in: output) else { return nil }
        if let error = reply["error"] as? [String: Any] {
            return .failed((error["message"] as? String) ?? "Claude in Chrome reported a problem.")
        }
        guard let result = reply["result"] as? [String: Any] else { return nil }
        let texts = resultTexts(result["content"])
        let text = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if result["isError"] as? Bool == true {
            return .failed(text.isEmpty ? "Claude in Chrome reported a problem." : text)
        }
        if let list = texts.lazy.compactMap(browsers).first { return .browsers(list) }
        return .noList(text)
    }

    /// The server's reply to the call, from its line-by-line JSON output.
    private static func reply(in output: Data) -> [String: Any]? {
        for line in output.split(separator: UInt8(ascii: "\n")) {
            guard let object = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  (object["id"] as? NSNumber)?.intValue == callId else { continue }
            return object
        }
        return nil
    }

    /// A tool result's text: a plain string, or text blocks.
    private static func resultTexts(_ content: Any?) -> [String] {
        if let text = content as? String { return [text] }
        guard let blocks = content as? [[String: Any]] else { return [] }
        return blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
    }

    /// The list, when the text is the tool's JSON array of browsers.
    static func browsers(_ text: String) -> [ConnectedBrowser]? {
        guard let array = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[String: Any]] else { return nil }
        let list = array.compactMap { item -> ConnectedBrowser? in
            guard let id = item["deviceId"] as? String, !id.isEmpty else { return nil }
            let name = (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Browser"
            let connected = (item["connectedAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
            return ConnectedBrowser(deviceId: id, name: name, osPlatform: item["osPlatform"] as? String,
                                    connectedAt: connected, isLocal: item["isLocal"] as? Bool,
                                    onThisComputer: item["onThisComputer"] as? Bool,
                                    inUse: item["inUse"] as? Bool ?? false)
        }
        // An array with none of the expected fields isn't the list.
        return list.isEmpty && !array.isEmpty ? nil : list
    }
}
