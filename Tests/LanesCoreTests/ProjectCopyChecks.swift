import Foundation
import Testing
@testable import LanesCore

/// How long copies take in a big project, and how they do on a disk of another kind. Opt-in, for a throwaway project:
/// `LANES_TEST_BIG_PROJECT=<folder> swift test --filter ProjectCopySpeedCheck`.
@Suite("Copies of a big project", .enabled(if: ProcessInfo.processInfo.environment["LANES_TEST_BIG_PROJECT"] != nil)) struct ProjectCopySpeedCheck {
    @Test func everyStep() async throws {
        let project = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LANES_TEST_BIG_PROJECT"]!, isDirectory: true)
        func timed<T>(_ what: String, _ body: () async throws -> T) async throws -> T {
            let start = Date(), value = try await body()
            print("⏱ \(what): \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
            return value
        }
        let copy = try await timed("make") { try await ProjectCopy.make(of: project, name: "speed") }
        print("notes: \(copy.notes)")
        _ = try await timed("result, nothing changed") { try await ProjectCopy.result(of: copy) }
        let files = try FileManager.default.subpathsOfDirectory(atPath: copy.root).filter { $0.hasSuffix(".ts") }.sorted().prefix(300)
        for file in files { try Data("changed\n".utf8).write(to: URL(fileURLWithPath: copy.root + "/" + file)) }
        for n in 0..<200 { try Data("new \(n)\n".utf8).write(to: URL(fileURLWithPath: copy.root + "/new \(n).txt")) }
        let out = try await timed("result, 500 files") { try await ProjectCopy.result(of: copy) }
        #expect(out.files.count == files.count + 200)
        let kept = try await timed("keep") { try await ProjectCopy.keep(copy) }
        #expect(kept.files.count == out.files.count)
        _ = try await timed("undo") { try await ProjectCopy.undo(kept) }
        _ = try await timed("remove") { try await ProjectCopy.remove(copy, losing: [.work, .commits]) }
    }
}

/// Opt-in, on a small disk image of its own, which it fills:
/// `LANES_TEST_SMALL_DISK=1 LANES_TEST_DISK=<folder on the image> swift test --filter ProjectCopyFullDiskCheck`.
@Suite("Copies on a full disk", .enabled(if: ProcessInfo.processInfo.environment["LANES_TEST_SMALL_DISK"] != nil)) struct ProjectCopyFullDiskCheck {
    private func fill(_ p: GitProject, leaving: Int) {
        let file = open(p.dir.url.path + "/filler", O_WRONLY | O_CREAT | O_APPEND, 0o600), block = [UInt8](repeating: 7, count: 64 << 10)
        while write(file, block, block.count) == block.count { fsync(file) }
        let size = lseek(file, 0, SEEK_END)
        ftruncate(file, max(0, size - off_t(leaving)))
        fsync(file)
        close(file)
    }

    @Test func nothingIsHalfDone() async throws {
        let p = try GitProject()
        for n in 0..<8 { p.put("big \(n).bin", Data((0..<(1 << 20)).map { _ in UInt8.random(in: 0...255) })) }
        p.git("add", "-A")
        p.git("commit", "-qm", "Big")
        let copy = try await p.make("before")
        for n in 0..<4 { p.put("big \(n).bin", Data((0..<(1 << 20)).map { _ in UInt8.random(in: 0...255) }), in: copy.root) }
        p.put("a.txt", "agent\n" + p.text("a.txt")!, in: copy.root)
        p.put("a.txt", p.text("a.txt")! + "person\n")
        let before = p.state(), git = p.gitState()
        for leaving in [3 << 20, 1 << 20, 300_000, 0] {
            fill(p, leaving: leaving)
            let made = await problem { try await p.make("full \(leaving)") }
            print("🈵 \(leaving) left, make: \(made?.localizedDescription ?? "made")")
            #expect(made != nil && Disk.contents(p.top + "/.claude/worktrees") == ["before"] && p.git("branch", "--list", "worktree-full*") == "")
            #expect(p.state() == before && p.gitState() == git)
            do {
                let kept = try await p.keep(copy)
                print("🈵 \(leaving) left, keep: kept")
                do { _ = try await p.undo(kept); #expect(p.state() == before) } catch {
                    print("🈵 \(leaving) left, undo: \(error.localizedDescription)")
                    p.git("checkout", "-q", "--", ".")
                    p.put("a.txt", p.text("a.txt")! + "person\n")
                }
            } catch { print("🈵 \(leaving) left, keep: \(error.localizedDescription)") }
            #expect(p.state() == before && p.gitState() == git)
        }
        // Room is often why a copy goes.
        fill(p, leaving: 0)
        #expect(try await p.remove(copy, losing: [.work, .commits]).branchLeft == nil)
        #expect(Disk.look(copy.root) == .nothing && p.state().filter { $0.key != ".claude/" } == before.filter { $0.key != ".claude/" })
    }
}

/// Opt-in: an agent and a person who do anything at all to the same few files, and results that are kept and undone in between.
/// `LANES_TEST_ROUNDS=40 [LANES_TEST_SEED=7] swift test --filter ProjectCopyAnythingCheck`.
@Suite("Copies, whatever happens", .enabled(if: ProcessInfo.processInfo.environment["LANES_TEST_ROUNDS"] != nil)) struct ProjectCopyAnythingCheck {
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    static let names = ["a.txt", "b", "b/c.txt", "b/d/e.txt", "Docs/One.md", "docs/one.md", "docs/two.md", "caf\u{00E9}.txt", "cafe\u{0301}.txt", "\u{0622}/x.txt", "\u{0627}\u{0653}/x.txt", "run.sh", "link", "صور/\u{064E}ملف.txt", "z z\tz.txt"]

    /// One thing done to one file, with a word in it that is nowhere else. Returns that word.
    static func act(_ p: GitProject, _ root: String, _ who: String, _ n: Int, _ dice: inout Dice) -> String? {
        let name = names.randomElement(using: &dice)!, path = root + "/" + name, word = "\(who)\(n);"
        if Disk.obstacle(to: name, in: root) != nil {
            // Now and then a file makes room for a folder, or a folder for a file.
            guard Int.random(in: 0..<3, using: &dice) == 0, let part = Disk.obstacle(to: name, in: root) else { return nil }
            try? FileManager.default.removeItem(atPath: root + "/" + part)
        }
        switch Int.random(in: 0..<10, using: &dice) {
        case 0: unlink(path); rmdir((path as NSString).deletingLastPathComponent); return nil
        case 1: chmod(path, Bool.random(using: &dice) ? 0o755 : 0o644); return nil
        case 2:
            unlink(path)
            try? Disk.makeWay(to: path)
            symlink(word, path)
            return nil
        case 3:
            let to = names.randomElement(using: &dice)!
            guard Disk.obstacle(to: to, in: root) == nil, Disk.look(path) != .nothing, (try? Disk.makeWay(to: root + "/" + to)) != nil else { return nil }
            if Disk.look(root + "/" + to) != .nothing, !KeepPlan.isSame(name, to, in: root) { return nil }
            rename(path, root + "/" + to)
            return nil
        default:
            if case .link = Disk.look(path) { unlink(path) }
            var lines = (p.text(name, in: root) ?? (1...12).map { "\(name) \($0)\n" }.joined()).split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            let at = Int.random(in: 0..<lines.count, using: &dice)
            if Bool.random(using: &dice) { lines[at] += " " + word } else { lines.insert(word, at: at) }
            p.put(name, lines.joined(separator: "\n"), in: root)
            return word
        }
    }

    /// Without capitals: git doesn't see when only those of a name change, unless it's told to.
    static func names(in state: [String: String]) -> Set<String> { Set(state.filter { !$0.key.hasSuffix("/") }.map { $0.key.lowercased() + " " + $0.value }) }

    static func words(_ p: GitProject, _ root: String) -> Set<String> {
        var found = Set<String>()
        for (path, what) in p.state(root, folders: false) where !what.hasPrefix("→") {
            for word in (p.text(path, in: root) ?? "").split(whereSeparator: { " \n".contains($0) }) where word.hasSuffix(";") { found.insert(String(word)) }
        }
        return found
    }

    @Test func nothingIsLostOrHalfDone() async throws {
        let environment = ProcessInfo.processInfo.environment, first = UInt64(environment["LANES_TEST_SEED"] ?? "") ?? 1
        var kept = 0, blocked = 0, undone = 0
        for seed in first..<(first + UInt64(environment["LANES_TEST_ROUNDS"]!)!) {
            var dice = Dice(state: seed &* 7919), log: [String] = []
            let p = try GitProject(), isAlone = seed % 2 == 0
            for n in 0..<12 { _ = Self.act(p, p.top, "start", n, &dice) }
            p.git("add", "-A")
            p.git("commit", "-qm", "Start")
            p.git("reset", "-q", "--hard")
            p.git("clean", "-qfd")
            let copy = try await p.make()
            var brought = Set<String>()
            for turn in 0..<8 {
                for n in 0..<Int.random(in: 1...6, using: &dice) { _ = Self.act(p, copy.root, "agent", turn * 10 + n, &dice) }
                if Int.random(in: 0..<4, using: &dice) == 0 { p.git(in: copy.root, "add", "-A"); p.git(in: copy.root, "commit", "-qm", "Agent's") }
                if !isAlone {
                    for n in 0..<Int.random(in: 0...2, using: &dice) { _ = Self.act(p, p.top, "mine", turn * 10 + n, &dice) }
                    if Int.random(in: 0..<4, using: &dice) == 0 { p.git("add", "-A"); p.git("commit", "-qm", "Mine") }
                }
                let before = p.state(), git = p.gitState(), mine = Self.words(p, p.top), theirs = Self.words(p, copy.root), copied = p.state(copy.root)
                if Int.random(in: 0..<3, using: &dice) == 0 {
                    let counter = Counter(Int.random(in: 0..<60, using: &dice))
                    do {
                        let whole = try await ProjectCopy.keep(copy, in: nil, environment: p.environment) { try counter.step() }
                        _ = try await p.undo(whole)
                    } catch is FileExchange.Unplugged { try await ProjectCopy.mend(p.url, environment: p.environment) } catch is ProjectCopy.Problem {}
                    #expect(p.state() == before, "seed \(seed), turn \(turn): it was stopped halfway\n\(log.joined(separator: "\n"))")
                }
                do {
                    let result = try await p.keep(copy)
                    log.append("\(turn) kept \(result.files) joined \(result.joined) left \(result.leftOut)")
                    kept += 1
                    let after = Self.words(p, p.top)
                    if isAlone {
                        let differs = Self.names(in: p.state(folders: false)).symmetricDifference(Self.names(in: copied))
                        #expect(differs.isEmpty, "seed \(seed), turn \(turn): the project isn't as the copy\n\(log.joined(separator: "\n"))")
                    } else {
                        #expect(mine.filter { $0.hasPrefix("mine") }.isSubset(of: after), "seed \(seed), turn \(turn): the person's words are gone\n\(log.joined(separator: "\n"))")
                        if result.leftOut.isEmpty {
                            let missing = theirs.filter { $0.hasPrefix("agent") }.subtracting(after).subtracting(brought)
                            #expect(missing.isEmpty, "seed \(seed), turn \(turn): the agent's \(missing) didn't come\n\(log.joined(separator: "\n"))")
                        }
                    }
                    brought.formUnion(after)
                    if Int.random(in: 0..<3, using: &dice) == 0 {
                        let there = p.state()
                        let back = try await p.undo(result)
                        #expect(p.state() == before, "seed \(seed), turn \(turn): undoing didn't put it back\n\(log.joined(separator: "\n"))")
                        undone += 1
                        log.append("\(turn) undone")
                        if Bool.random(using: &dice) {
                            _ = try await p.undo(back)
                            log.append("\(turn) redone")
                            #expect(p.state() == there, "seed \(seed), turn \(turn): doing it again gave something else\n\(log.joined(separator: "\n"))")
                        } else { brought = brought.intersection(Self.words(p, p.top)) }
                    }
                } catch let problem as ProjectCopy.Problem {
                    blocked += 1
                    log.append("\(turn) \(problem)")
                    #expect(p.state() == before, "seed \(seed), turn \(turn): it was refused, and something changed\n\(log.joined(separator: "\n"))")
                    if isAlone, problem != .cannot("Nothing was changed in this copy.") { Issue.record("seed \(seed), turn \(turn): nobody else was there\n\(log.joined(separator: "\n"))") }
                }
                #expect(p.gitState() == git && p.state(copy.root) == copied, "seed \(seed), turn \(turn)")
            }
        }
        print("🎲 kept \(kept), refused \(blocked), undone \(undone)")
    }

    /// The same with a project's chats: each begins with the project as it is then, or with another one's work, and what they
    /// did is brought in, taken out and thrown away in any order, as `AppModel.keep` does it.
    @Test func manyChatsAtOnce() async throws {
        struct Chat { var copy: ProjectCopy, from: Int?, kept: [ProjectCopy.Kept] = [], isIn = false }
        let environment = ProcessInfo.processInfo.environment, first = UInt64(environment["LANES_TEST_SEED"] ?? "") ?? 1
        var counts: [String: Int] = [:]
        for seed in first..<(first + UInt64(environment["LANES_TEST_ROUNDS"]!)!) {
            var dice = Dice(state: seed &* 104_729), log: [String] = [], chats: [Int: Chat] = [:], next = 0
            func fails(_ what: String) -> Comment { "seed \(seed): \(what)\n\(log.joined(separator: "\n"))" }
            func did(_ what: String, _ words: String) { counts[what, default: 0] += 1; log.append("\(what) \(words)") }
            let p = try GitProject()
            for n in 0..<8 { _ = Self.act(p, p.top, "start", n, &dice) }
            p.git("add", "-A")
            p.git("commit", "-qm", "Start")
            p.git("reset", "-q", "--hard")
            p.git("clean", "-qfd")
            /// Every word some commit of a branch has.
            func onBranches() -> Set<String> {
                Set(p.git("for-each-ref", "--format=%(refname)", "refs/heads").split(separator: "\n").flatMap { p.git("grep", "-hIE", ";", String($0), "--").split(whereSeparator: { " \n".contains($0) }).filter { $0.hasSuffix(";") }.map(String.init) })
            }
            func bringIn(_ n: Int) async throws {
                guard let chat = chats[n] else { return }
                if let from = chat.from, let origin = chats[from], !origin.isIn, try await !p.result(origin.copy).isEmpty { try await bringIn(from) }
                let before = p.state(), mine = Self.words(p, p.top).filter { $0.hasPrefix("mine") }, theirs = Self.words(p, chat.copy.root).filter { $0.hasPrefix("agent\(n)x") }
                let isIn = chat.from.map { chats[$0]?.isIn ?? wasIn.contains($0) } ?? true
                do {
                    let result = try await ProjectCopy.keep(chat.copy, since: isIn ? nil : chat.from.flatMap { starts[$0] }, environment: p.environment)
                    did("brought in", "\(n): \(result.files) joined \(result.joined) left \(result.leftOut)")
                    let now = Self.words(p, p.top), there = p.state()
                    #expect(mine.isSubset(of: now), fails("the person's words are gone"))
                    if result.leftOut.isEmpty, chat.kept.isEmpty { #expect(theirs.isSubset(of: now), fails("the agent's \(theirs.subtracting(now)) didn't come")) }
                    let seen = try await p.result(chat.copy)
                    #expect(seen.isKept || seen.isEmpty, fails("it isn't known to be in"))
                    let back = try await p.undo(result)
                    #expect(p.state() == before, fails("undoing didn't put it back"))
                    chats[n]?.kept.append(try await p.undo(back))
                    chats[n]?.isIn = true
                    #expect(p.state() == there, fails("doing it again gave something else"))
                } catch let problem as ProjectCopy.Problem {
                    did("refused", "\(n): \(problem)")
                    #expect(p.state() == before, fails("it was refused, and something changed"))
                }
            }
            var wasIn = Set<Int>()
            var starts: [Int: String] = [:]
            for turn in 0..<14 {
                let any = chats.keys.sorted().randomElement(using: &dice)
                switch Int.random(in: 0..<12, using: &dice) {
                case 0...2 where chats.count < 5:
                    let from = Bool.random(using: &dice) ? any : nil, before = p.state(), git = p.gitState()
                    let there = from.map { chats[$0]!.copy.root } ?? p.top
                    let copy = try await ProjectCopy.make(of: p.url, name: "chat", asItIs: true, from: from.map { chats[$0]!.copy }, environment: p.environment)
                    #expect(Self.names(in: p.state(copy.root, folders: false)) == Self.names(in: p.state(there, folders: false)), fails("the new copy isn't as what it began with"))
                    #expect(p.state().filter { $0.key != ".claude/" } == before.filter { $0.key != ".claude/" } && p.gitState() == git, fails("making a copy changed the project"))
                    let seen = try await p.result(copy), losses = try await ProjectCopy.losses(of: copy, environment: p.environment)
                    #expect(seen.isEmpty && losses.isEmpty, fails("a new copy has work in it"))
                    chats[next] = Chat(copy: copy, from: from)
                    starts[next] = copy.start
                    did("made", "\(next)\(from.map { " from \($0)" } ?? "")")
                    next += 1
                case 3...6:
                    guard let any, let chat = chats[any] else { continue }
                    for n in 0..<Int.random(in: 1...4, using: &dice) { _ = Self.act(p, chat.copy.root, "agent\(any)x", turn * 10 + n, &dice) }
                    if Int.random(in: 0..<3, using: &dice) == 0 { p.git(in: chat.copy.root, "add", "-A"); p.git(in: chat.copy.root, "commit", "-qm", "Agent's") }
                    if chat.isIn, try await !p.result(chat.copy).isKept { chats[any]?.isIn = false }
                case 7:
                    _ = Self.act(p, p.top, "mine", turn, &dice)
                    if Bool.random(using: &dice) { p.git("add", "-A"); p.git("commit", "-qm", "Mine") }
                case 8, 9:
                    guard let any else { continue }
                    let git = p.gitState()
                    try await bringIn(any)
                    #expect(p.gitState() == git, fails("the index or a branch changed"))
                case 10:
                    guard let any, let kept = chats[any]?.kept.last else { continue }
                    let before = p.state()
                    do {
                        _ = try await p.undo(kept)
                        chats[any]?.kept.removeLast()
                        chats[any]?.isIn = false
                        did("taken out", "\(any)")
                    } catch is ProjectCopy.Problem { #expect(p.state() == before, fails("it couldn't be taken out, and something changed")) }
                default:
                    guard let any, let chat = chats[any] else { continue }
                    let words = Self.words(p, chat.copy.root), losses = try await ProjectCopy.losses(of: chat.copy, environment: p.environment)
                    let before = p.state().filter { $0.key != ".claude/" }
                    if losses.isEmpty {
                        _ = try await p.remove(chat.copy)
                        // Nothing was said to be lost, and nothing is.
                        let lost = words.subtracting(Self.words(p, p.top)).subtracting(onBranches())
                        #expect(lost.isEmpty || chat.isIn, fails("\(lost) went without a word"))
                        did("removed", "\(any)")
                    } else {
                        #expect(await problem { try await p.remove(chat.copy) } == .wouldLose(losses), fails("what it says would be lost isn't what stops it"))
                        let saved = try await p.remove(chat.copy, losing: .work).saved
                        if let saved { #expect(p.git("cat-file", "-t", saved) == "commit") }
                        did("thrown away", "\(any): \(losses)")
                    }
                    #expect(Disk.look(chat.copy.root) == .nothing && p.state().filter { $0.key != ".claude/" } == before, fails("removing a copy changed the project"))
                    if chat.isIn { wasIn.insert(any) }
                    chats[any] = nil
                }
            }
        }
        print("🎲 \(counts.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", "))")
    }
}

/// Opt-in, because the programs it starts hold on to whatever the other tests have open: `LANES_TEST_ROUNDS=1 swift test --filter ProcessOutputCheck`.
@Suite("What a program says, while others start", .enabled(if: ProcessInfo.processInfo.environment["LANES_TEST_ROUNDS"] != nil)) struct ProcessOutputCheck {
    /// A session that starts in its terminal at the same moment has everything that's open then, for as long as it runs.
    @Test func anotherProgramStartedMeanwhileDoesntHoldOnToIt() async throws {
        let others = Task.detached {
            for _ in 0..<150 where !Task.isCancelled {
                var id = pid_t(), words: [UnsafeMutablePointer<CChar>?] = [strdup("sleep"), strdup("4"), nil]
                posix_spawn(&id, "/bin/sleep", nil, nil, &words, nil)
                words.forEach { free($0) }
                usleep(2_000)
            }
        }
        for n in 0..<60 {
            guard case .success(let done) = await ProcessRunner.run("/bin/echo", ["\(n)"], environment: [:]) else { Issue.record("It didn't run"); continue }
            #expect(done.stdoutText == "\(n)\n")
        }
        others.cancel()
    }
}
