import Foundation
import Testing
@testable import LanesCore

@Suite("The browsers connected to an account")
struct ConnectedBrowsersTests {
    /// The shape of the tool server's output in Claude Code 2.1.333, cut down, with made-up ids.
    static func output(reply: String) -> Data {
        let lines = [
            #"{"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"Claude in Chrome","version":"1.0.0"}},"jsonrpc":"2.0","id":1}"#,
            reply,
        ]
        return Data(lines.joined(separator: "\n").utf8)
    }

    static func result(_ content: String, isError: Bool? = nil) -> String {
        let flag = isError.map { #","isError":\#($0)"# } ?? ""
        return #"{"result":{"content":\#(content)\#(flag)},"jsonrpc":"2.0","id":2}"#
    }

    static let twoBrowsers = result(#"""
    [{"type":"text","text":"[{\"deviceId\":\"aaaa-1\",\"name\":\"Browser 1\",\"osPlatform\":\"macOS\",\"connectedAt\":1796122651339,\"isLocal\":true},{\"deviceId\":\"bbbb-2\",\"name\":\"Browser 2\",\"osPlatform\":\"Windows\",\"connectedAt\":1796118020245,\"isLocal\":false,\"inUse\":true}]"},{"type":"text","text":"2 browsers are connected."}]
    """#)

    @Test func readsTheListFromTheToolsAnswer() throws {
        let output = Self.output(reply: Self.twoBrowsers)
        #expect(ConnectedBrowsers.answered(output))
        let answer = try #require(ConnectedBrowsers.parse(output))
        guard case .browsers(let list) = answer else { Issue.record("no list"); return }
        #expect(list.map(\.deviceId) == ["aaaa-1", "bbbb-2"])
        #expect(list.map(\.name) == ["Browser 1", "Browser 2"])
        #expect(list.map(\.inUse) == [false, true])
        #expect(list.map(\.elsewhere) == [false, true])
        #expect(list.first?.connectedAt == Date(timeIntervalSince1970: 1796122651.339))
    }

    @Test func anAnswerWithoutAListMeansNoneConnected() {
        let answer = ConnectedBrowsers.parse(Self.output(reply: Self.result(#"[{"type":"text","text":"No browsers are connected."}]"#)))
        #expect(answer == .noList("No browsers are connected."))
        let empty = ConnectedBrowsers.parse(Self.output(reply: Self.result(#"[{"type":"text","text":"[]"}]"#)))
        #expect(empty == .browsers([]))
    }

    @Test func problemsAreFailures() {
        let toolError = ConnectedBrowsers.parse(Self.output(reply: Self.result(#"[{"type":"text","text":"Not signed in."}]"#, isError: true)))
        #expect(toolError == .failed("Not signed in."))
        let rpcError = ConnectedBrowsers.parse(Self.output(reply: #"{"jsonrpc":"2.0","id":2,"error":{"code":-32601,"message":"Unknown tool"}}"#))
        #expect(rpcError == .failed("Unknown tool"))
    }

    @Test func noAnswerUntilTheCallIsAnswered() {
        // Only the greeting's reply so far, or something that isn't JSON.
        let greeting = Self.output(reply: "")
        #expect(!ConnectedBrowsers.answered(greeting))
        #expect(ConnectedBrowsers.parse(greeting) == nil)
        #expect(ConnectedBrowsers.parse(Data("not json\n".utf8)) == nil)
        // A reply to another request isn't the list.
        let other = Self.twoBrowsers.replacingOccurrences(of: #""id":2"#, with: #""id":7"#)
        #expect(ConnectedBrowsers.parse(Self.output(reply: other)) == nil)
    }

    @Test func lanesSendsOnlyTheGreetingAndTheListCall() throws {
        let lines = ConnectedBrowsers.requests.split(separator: UInt8(ascii: "\n"))
        let messages = try lines.map { try #require(try JSONSerialization.jsonObject(with: Data($0)) as? [String: Any]) }
        #expect(messages.map { $0["method"] as? String } == ["initialize", "notifications/initialized", "tools/call"])
        let params = try #require(messages[2]["params"] as? [String: Any])
        #expect(params["name"] as? String == "list_connected_browsers")
        #expect(ClaudeCommands.chromeToolServer == ["--claude-in-chrome-mcp"])
    }

    @Test func whatThePersonSaidComesFirst() {
        let here = ConnectedBrowser(deviceId: "a", name: "Browser 1", isLocal: true)
        let away = ConnectedBrowser(deviceId: "b", name: "Browser 2", isLocal: false)
        let known = ConnectedBrowser(deviceId: "c", name: "Browser 3", isLocal: false, onThisComputer: true)
        #expect(!here.elsewhere(nil))
        #expect(away.elsewhere(nil))
        #expect(!known.elsewhere(nil))
        // Another Mac looks local to Claude Code: the person says where it is.
        #expect(here.elsewhere(BrowserLabel(elsewhere: true)))
        #expect(!away.elsewhere(BrowserLabel(elsewhere: false)))
        // A browser with a profile on this Mac is here.
        let profile = BrowserChoice(bundleIdentifier: "com.google.Chrome", profileDirectory: "Profile 1", displayName: "Chrome (Work)")
        #expect(!away.elsewhere(BrowserLabel(profile: profile)))
    }

    @Test func browserLabelsAreSavedWithTheAccountAndOptional() throws {
        var account = Account(name: "Work", color: .teal, folder: .standard)
        let profile = BrowserChoice(bundleIdentifier: "com.google.Chrome", profileDirectory: "Profile 1", displayName: "Chrome (Work)")
        account.browserLabels["aaaa-1"] = BrowserLabel(name: "Work laptop", profile: profile)
        account.browserLabels["bbbb-2"] = BrowserLabel(elsewhere: true)
        let data = try JSONEncoder().encode(account)
        let read = try JSONDecoder().decode(Account.self, from: data)
        #expect(read.browserLabels == account.browserLabels)

        // An accounts file from before has no labels.
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object.removeValue(forKey: "browserLabels")
        let older = try JSONDecoder().decode(Account.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(older.browserLabels.isEmpty)
        #expect(older.name == "Work")
    }
}
