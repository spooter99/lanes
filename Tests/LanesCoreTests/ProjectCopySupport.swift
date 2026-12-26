import CryptoKit
import Foundation
import Testing
@testable import LanesCore

/// A git project in a throwaway folder, with a git that knows nothing of this Mac's own settings.
/// `LANES_TEST_DISK=<folder>` puts it on another disk: an image of another kind, or a small one.
final class GitProject {
    let dir = TempDir("lanes-copy", in: ProcessInfo.processInfo.environment["LANES_TEST_DISK"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory)
    let environment: [String: String]
    var top: String { dir.url.path + "/project" }
    var url: URL { URL(fileURLWithPath: top, isDirectory: true) }

    init(commit: Bool = true) throws {
        _ = dir.mkdir("project")
        _ = dir.mkdir("home")
        try "[init]\n\tdefaultBranch = main\n[protocol \"file\"]\n\tallow = always\n".write(to: dir.path("home/gitconfig"), atomically: true, encoding: .utf8)
        environment = ["PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin", "HOME": dir.url.path + "/home", "GIT_CONFIG_GLOBAL": dir.url.path + "/home/gitconfig",
                       "GIT_CONFIG_NOSYSTEM": "1", "DEVELOPER_DIR": ProcessInfo.processInfo.environment["DEVELOPER_DIR"] ?? "", "TMPDIR": NSTemporaryDirectory()].filter { !$0.value.isEmpty }
        try start(top)
        if commit {
            put("a.txt", (1...30).map { "line \($0)" }.joined(separator: "\n") + "\n")
            put("web/cart.ts", "export const total = 1\n")
            put("web/old name.ts", "one\ntwo\nthree\nfour\nfive\n")
            put("run.sh", "#!/bin/sh\necho hi\n")
            put("صور/ملف قديم.txt", "مرحبا\n")
            try Data((0..<2_000).map { UInt8(truncatingIfNeeded: $0 &* 7) }).write(to: url.appendingPathComponent("logo.png"))
            put(".gitignore", "node_modules/\n.env*\n*.log\n")
            symlink("a.txt", top + "/link")
            git("add", "-A")
            git("commit", "-qm", "First")
        }
    }

    func start(_ folder: String) throws {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        run(["init", "-q"], in: folder)
        run(["config", "user.name", "Someone"], in: folder)
        run(["config", "user.email", "someone@example.com"], in: folder)
    }

    @discardableResult
    func git(_ arguments: String...) -> String { run(arguments, in: top).out }

    @discardableResult
    func git(in folder: String, _ arguments: String...) -> String { run(arguments, in: folder).out }

    @discardableResult
    func run(_ arguments: [String], in folder: String, input: String? = nil) -> (out: String, code: Int32) {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try! process.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitForEnd()
        return (String(decoding: data, as: UTF8.self).trimmingCharacters(in: .newlines), process.terminationStatus)
    }

    func put(_ path: String, _ text: String, in folder: String? = nil) { put(path, Data(text.utf8), in: folder) }

    func put(_ path: String, _ data: Data, in folder: String? = nil) {
        let file = (folder ?? top) + "/" + path
        try! Disk.makeWay(to: file)
        let handle = open(file, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        precondition(handle >= 0, "\(file): \(String(cString: strerror(errno)))")
        data.withUnsafeBytes { _ = write(handle, $0.baseAddress, $0.count) }
        close(handle)
    }

    func text(_ path: String, in folder: String? = nil) -> String? { FileManager.default.contents(atPath: (folder ?? top) + "/" + path).map { String(decoding: $0, as: UTF8.self) } }

    func make(_ name: String = "task", base: Worktree.Base = .head, of folder: String? = nil) async throws -> ProjectCopy {
        try await ProjectCopy.make(of: folder.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? url, name: name, base: base, environment: environment)
    }
    func result(_ copy: ProjectCopy) async throws -> ProjectCopy.Outcome { try await ProjectCopy.result(of: copy, environment: environment) }
    func keep(_ copy: ProjectCopy, in folder: String? = nil) async throws -> ProjectCopy.Kept {
        try await ProjectCopy.keep(copy, in: folder.map { URL(fileURLWithPath: $0, isDirectory: true) }, environment: environment)
    }
    func undo(_ kept: ProjectCopy.Kept) async throws -> ProjectCopy.Kept { try await ProjectCopy.undo(kept, environment: environment) }
    func remove(_ copy: ProjectCopy, losing: ProjectCopy.Losing = []) async throws -> ProjectCopy.Removed { try await ProjectCopy.remove(copy, losing: losing, environment: environment) }

    /// Every file and folder with its kind, permissions and content, and everything git holds of its own about the
    /// checkout: two equal states are the same project.
    func state(_ folder: String? = nil, folders: Bool = true) -> [String: String] {
        let top = folder ?? self.top
        var found: [String: String] = [:]
        func walk(_ at: String) {
            for name in Disk.contents(top + "/" + at) {
                let path = at.isEmpty ? name : at + "/" + name
                if path == ".git" || path == ".claude/worktrees" { continue }
                var s = stat()
                lstat(top + "/" + path, &s)
                switch s.st_mode & S_IFMT {
                case S_IFDIR: if folders { found[path + "/"] = String(s.st_mode & 0o777, radix: 8) }; walk(path)
                case S_IFLNK: found[path] = "→ " + ((try? FileManager.default.destinationOfSymbolicLink(atPath: top + "/" + path)) ?? "?")
                default: found[path] = String(s.st_mode & 0o777, radix: 8) + " " + ((try? Disk.digest(top + "/" + path, isLink: false)) ?? "?")
                }
            }
        }
        walk("")
        return found
    }

    /// The checkout's branch, commit, index and stash.
    func gitState(_ folder: String? = nil) -> [String] {
        let top = folder ?? self.top
        return [["rev-parse", "HEAD"], ["symbolic-ref", "-q", "HEAD"], ["ls-files", "-s"], ["stash", "list"], ["reflog"]].map { run($0, in: top).out }
    }
}

/// What a call that has to fail says.
func problem(_ body: () async throws -> some Any) async -> ProjectCopy.Problem? {
    do { _ = try await body(); return nil } catch { return error as? ProjectCopy.Problem }
}

func words(_ body: () async throws -> some Any) async -> String { await problem(body)?.localizedDescription ?? "(it worked)" }
