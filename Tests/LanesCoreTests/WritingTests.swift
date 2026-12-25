import Foundation
import Testing
@testable import LanesCore

@Suite("Files that go with a message")
struct MessageFilesTests {
    @Test func joinsAndSplits() {
        let files = ["/a/b.png", "/a/with space/ملف.pdf"]
        let message = MessageFiles.join("What's this?\nAnd that?", files: files)
        #expect(message == "@/a/b.png @\"/a/with space/ملف.pdf\"\nWhat's this?\nAnd that?")
        #expect(MessageFiles.split(message).files == files)
        #expect(MessageFiles.split(message).text == "What's this?\nAnd that?")
    }

    @Test func filesAlone() {
        #expect(MessageFiles.join("", files: ["/a/b.png"]) == "@/a/b.png")
        #expect(MessageFiles.split("@/a/b.png").files == ["/a/b.png"])
        #expect(MessageFiles.split("@/a/b.png").text == "")
        #expect(MessageFiles.join("hi", files: []) == "hi")
    }

    /// Claude Code reads an unquoted name up to its last plain letter or digit.
    @Test func namesThatEndInOtherLettersAreQuoted() {
        for path in ["/a/ملف", "/a/ملفات/", "/a/copy(1)", "/a/عقد.", "/a/a\u{202F}b.png"] {
            #expect(MessageFiles.mention(path) == "@\"\(path)\"")
            #expect(MessageFiles.split(MessageFiles.join("x", files: [path])).files == [path])
        }
        for path in ["src/", "/a/ملف.pdf", "/a/[id]/page.tsx", "/a/b_"] { #expect(MessageFiles.mention(path) == "@" + path) }
    }

    @Test func aNameThatCantBeTypedGetsAPlainLink() throws {
        let dir = TempDir("odd names")
        let odd = dir.write("\u{200E}chat \"one\".txt", "hello"), plain = dir.write("ok.txt", "x")
        #expect(MessageFiles.writable(plain.path, links: dir.path("links")) == plain.path)
        let link = MessageFiles.writable(odd.path, links: dir.path("links"))
        #expect((link as NSString).lastPathComponent == "chat one.txt")
        #expect(try String(contentsOfFile: link, encoding: .utf8) == "hello")
        #expect(MessageFiles.split(MessageFiles.join("", files: [link])).files == [link])
    }

    @Test func whatsTypedKeepsItsLettersAndNothingElse() {
        #expect(PromptText.typed("a\r\nb\rc\td") == "a\nb\nc\td")
        #expect(PromptText.typed("👨‍👩‍👧 می‌خواهم") == "👨‍👩‍👧 می‌خواهم")
        #expect(PromptText.typed("a\u{1b}[201~\u{7}\u{200F}b\u{200B}") == "a[201~b")
    }

    @Test func namesInTheTextStay() {
        for text in ["@src/cart.ts what is this", "@/a/b.png is wrong", "look at @/a/b.png", "", "\nhi", "@\"/a/b", "@"] {
            #expect(MessageFiles.split(text).files.isEmpty)
            #expect(MessageFiles.split(text).text == text)
        }
    }
}

@Suite("Naming a project's files")
struct ProjectFilesTests {
    private func project() -> TempDir {
        let dir = TempDir("files")
        for path in ["README.md", "src/cart.ts", "src/cart.test.ts", "src/money/round.ts", "node_modules/x/cart.js", ".git/config", ".github/ci.yml", ".cache/cart", ".env"] { dir.write(path, "x") }
        return dir
    }

    @Test func leavesOutWhatToolsMake() {
        let dir = project()
        let files = ProjectFiles.read(dir.url, home: URL(fileURLWithPath: "/nowhere"))
        #expect(files.entries.map(\.path) == ["README.md", "src/", ".env", ".github/", "src/cart.test.ts", "src/cart.ts", "src/money/", ".github/ci.yml", "src/money/round.ts"])
    }

    @Test func bestMatchesFirst() {
        let dir = project()
        let files = ProjectFiles.read(dir.url, home: URL(fileURLWithPath: "/nowhere"))
        #expect(files.matching("cart.ts").first?.path == "src/cart.ts")
        #expect(files.matching("cart").map(\.name) == ["cart.ts", "cart.test.ts"])
        #expect(files.matching("ROUND").first?.path == "src/money/round.ts")
        #expect(files.matching("src/m").first?.path == "src/money/")
        #expect(files.matching("rme").first?.path == "README.md")
        #expect(files.matching("zzz").isEmpty)
        #expect(files.matching("", limit: 3).count == 3)
    }

    @Test func aHomeFolderIsReadOneLevelDeep() {
        let dir = project()
        #expect(!ProjectFiles.read(dir.url, home: dir.url).entries.contains { $0.path.hasPrefix("src/c") })
        #expect(ProjectFiles.read(dir.url, home: dir.url).entries.contains { $0.path == "src/" })
    }

    @Test func largeFoldersStopAtTheLimit() {
        let dir = project()
        #expect(ProjectFiles.read(dir.url, home: URL(fileURLWithPath: "/nowhere"), limit: 3).entries.count <= 9)
        #expect(ProjectFiles.read(dir.url, home: URL(fileURLWithPath: "/nowhere"), seconds: 0).entries.isEmpty)
    }

    @Test func theCacheAnswers() async {
        let dir = project()
        let cache = ProjectFilesCache()
        #expect(await cache.matching("cart.ts", in: dir.url, home: URL(fileURLWithPath: "/nowhere")).first?.path == "src/cart.ts")
        #expect(await cache.matching("read", in: dir.url, home: URL(fileURLWithPath: "/nowhere")).first?.path == "README.md")
    }
}

@Suite("The person's own commands")
struct OwnCommandTests {
    @Test func readsNamesAndDescriptions() {
        let dir = TempDir("commands")
        dir.write("project/.claude/commands/ship-it.md", "---\ndescription: \"Ship the branch. Then rest.\"\n---\nDo it")
        dir.write("project/.claude/skills/tidy/SKILL.md", "---\nname: tidy\ndescription: >\n  Tidies the code\n---\n")
        dir.write("config/skills/tidy/SKILL.md", "---\ndescription: The account's own\n---\n")
        dir.write("config/skills/hidden/SKILL.md", "---\ndescription: No\nuser-invocable: false\n---\n")
        dir.write("config/commands/plain.md", "# Look at the logs\nmore")
        dir.write("config/commands/bad name.md", "x")
        let list = OwnCommand.list(configFolder: dir.path("config"), project: dir.path("project"))
        #expect(list == [OwnCommand(name: "/plain", what: "Look at the logs"), OwnCommand(name: "/ship-it", what: "Ship the branch"), OwnCommand(name: "/tidy", what: "Tidies the code", isSkill: true)])
    }
}
