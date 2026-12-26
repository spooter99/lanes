import Foundation
import ImageIO
import Testing
@testable import LanesCore

@Suite struct FilesAndPicturesTests {
    /// A real picture of this size.
    private func png(_ width: Int, _ height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0.8, green: 0.4, blue: 0.3, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        let out = NSMutableData(), made = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(made, context.makeImage()!, nil)
        CGImageDestinationFinalize(made)
        return out as Data
    }

    private func size(_ data: Data) -> [Int] {
        let source = CGImageSourceCreateWithData(data as CFData, nil)!, p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
        return [p[kCGImagePropertyPixelWidth] as! Int, p[kCGImagePropertyPixelHeight] as! Int]
    }

    private func line(_ o: [String: Any]) -> String { String(decoding: try! JSONSerialization.data(withJSONObject: o), as: UTF8.self) + "\n" }
    private func use(_ id: String, _ name: String, _ input: [String: Any]) -> String {
        line(["type": "assistant", "uuid": "u" + id, "timestamp": "2026-12-25T17:14:00.000Z", "message": ["role": "assistant", "content": [["type": "tool_use", "id": id, "name": name, "input": input]]]])
    }
    private func result(_ id: String, _ content: Any, _ details: Any? = nil, failed: Bool = false) -> String {
        var o: [String: Any] = ["type": "user", "uuid": "r" + id, "message": ["role": "user", "content": [["type": "tool_result", "tool_use_id": id, "content": content, "is_error": failed]]]]
        o["toolUseResult"] = details
        return line(o)
    }

    private func entries(_ text: String) -> [ChatEntry] {
        let dir = TempDir("files")
        return ChatEntry.entries(ChatTranscript().updated(from: dir.write("c.jsonl", text)).items)
    }

    @Test func aFileClaudeSendsStandsWhereItWasSent() throws {
        let sent = entries(use("a", "Write", ["file_path": "/p/note.md", "content": "x"]) + result("a", "ok")
            + use("b", "SendUserFile", ["files": ["note.md"], "caption": "For Sam", "status": "normal"])
            + result("b", "1 file delivered", ["caption": "For Sam", "attachments": [["path": "/p/note.md", "size": 1204, "isImage": false]]]))
        // The step that wrote it, then the file: no second card for the same file at the end.
        #expect(sent.count == 2)
        guard case .message(let item)? = sent.last, case .tool(let call) = item.body else { Issue.record("no card"); return }
        #expect(call.kind == .sent && call.files == [SentFile(path: "/p/note.md", bytes: 1204)] && call.detail == "For Sam")
    }

    @Test func oneThatCouldntBeSentIsAStep() {
        let failed = entries(use("b", "SendUserFile", ["files": ["/p/gone.md"]]) + result("b", "No such file", failed: true))
        guard case .steps(_, let items)? = failed.last, case .tool(let call)? = items.first?.body else { Issue.record("no step"); return }
        #expect(call.state == .failed && call.words == "Sent you a file")
        #expect(ToolWords.call("SendUserFile", ["files": ["/a", "/b"]]).words == "Sent you 2 files")
    }

    @Test func anAgentsOwnNotesArentThePersons() {
        func write(_ path: String) -> ChatItem {
            var call = ToolCall(kind: .write, title: "Write", detail: path)
            (call.state, call.path, call.change) = (.done, path, FileChange(path: path, isNew: true, lines: [.init(.added, "a", 1)]))
            return ChatItem(id: path, body: .tool(call))
        }
        let items = [write("/L/projects/7E57AB1E-0000-4000-8000-000000000001/memory/MEMORY.md"), write("/Users/sam/.claude/projects/-shop/memory/style.md"), write("/shop/docs/memory/plan.md"),
                     // Someone's own work, in a folder with that name: its changes always show.
                     write("/Users/sam/projects/app/memory/cache.md")]
        let cards = ChatEntry.entries(items).compactMap { entry -> String? in if case .artifact(_, let link) = entry { return link.path } else { return nil } }
        #expect(cards == ["/shop/docs/memory/plan.md", "/Users/sam/projects/app/memory/cache.md"] && Set(items.changedFiles.map(\.path)) == Set(cards))
    }

    @Test func stepsThatSayTheSameTakeOneLine() {
        func step(_ id: String, _ name: String, _ input: [String: Any] = [:], picture: Bool = false, state: ToolCall.State = .done) -> ChatItem {
            var call = ToolWords.call(name, input)
            call.state = state
            call.picture = picture ? Data([1]) : nil
            return ChatItem(id: id, body: .tool(call))
        }
        let chrome = "mcp__claude-in-chrome__computer"
        let steps = [step("a", chrome, picture: true), step("b", "mcp__claude-in-chrome__navigate"), step("c", "Bash", ["command": "ls"]), step("d", chrome),
                     step("e", "Read", ["file_path": "/p/a.png"], picture: true), step("f", "Read", ["file_path": "/p/b.png"], picture: true), step("g", "Read", ["file_path": "/p/c.ts"]),
                     step("h", chrome, state: .failed), step("i", chrome, state: .running)]
        #expect(StepRun.together(steps).map { $0.map(\.id).joined() } == ["ab", "c", "d", "ef", "g", "h", "i"])
        #expect(ChatEntry.summary(Array(steps[0...1])) == "Used claude-in-chrome 2 times")
        #expect(ChatEntry.summary(Array(steps[4...5])) == "Looked at 2 pictures")
        #expect(ChatEntry.summary([steps[4]]) == "Looked at a picture")
        #expect(ChatEntry.summary(Array(steps[0...6])) == "Ran a command, read a file, looked at 2 pictures, used claude-in-chrome 3 times")
        #expect(ToolWords.call("mcp__claude_ai_Google_Drive__search", [:]).server == "Google Drive")
    }

    @Test func whatClaudeSawIsKeptSmall() throws {
        let data = png(3000, 1200), small = try #require(SeenPicture.small(data))
        #expect(size(small) == [1000, 400])
        #expect(size(try #require(SeenPicture.small(png(300, 200)))) == [300, 200])
        #expect(SeenPicture.small(Data("not a picture".utf8)) == nil)
        let seen = entries(use("p", "Read", ["file_path": "/p/shot.png"])
            + result("p", [["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": data.base64EncodedString()]]]))
        guard case .steps(_, let items)? = seen.last, case .tool(let call)? = items.first?.body else { Issue.record("no step"); return }
        #expect(call.kind == .read && call.path == "/p/shot.png" && call.picture.map(size) == [1000, 400])
        #expect(SeenPicture.read([["type": "text", "text": "x"]]) == nil && SeenPicture.read("words") == nil)
    }
}
