import CryptoKit
import Darwin
import Foundation

/// Files as the disk has them, by their exact names. Foundation's own calls rewrite a name's accents.
enum Disk {
    enum Found: Equatable { case nothing, file(Print), link(Print), folder, other }

    /// What tells one version of a file from another without reading it.
    struct Print: Codable, Equatable {
        var node: UInt64, size: Int64, changed: Int64, mode: UInt16
        var isExecutable: Bool { mode & 0o100 != 0 }

        init(_ s: stat) {
            (node, size, mode) = (s.st_ino, s.st_size, UInt16(s.st_mode) & 0o7777)
            changed = Int64(s.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(s.st_mtimespec.tv_nsec)
        }
    }

    /// What's there, without following a link.
    static func look(_ path: String) -> Found {
        var s = stat()
        guard lstat(path, &s) == 0 else { return errno == ENOENT || errno == ENOTDIR ? .nothing : .other }
        switch s.st_mode & S_IFMT {
        case S_IFREG: return .file(Print(s))
        case S_IFLNK: return .link(Print(s))
        case S_IFDIR: return .folder
        default: return .other
        }
    }

    static func error(_ code: Int32 = errno) -> NSError { NSError(domain: NSPOSIXErrorDomain, code: Int(code)) }

    static func check(_ result: Int32) throws { if result != 0 { throw error() } }

    /// A copy of a file or a link, which takes no room where the disk can share it.
    static func copy(_ from: String, to: String) throws { try check(copyfile(from, to, nil, copyfile_flags_t(COPYFILE_CLONE | COPYFILE_NOFOLLOW))) }

    /// Moves within a disk, never through a link on the way there. `swap` changes places with what's there;
    /// without it, nothing may be there.
    static func move(_ from: String, to: String, swap: Bool = false) throws {
        let folder = open((to as NSString).deletingLastPathComponent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard folder >= 0 else { throw error() }
        defer { close(folder) }
        let source = open((from as NSString).deletingLastPathComponent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard source >= 0 else { throw error() }
        defer { close(source) }
        try check(renameatx_np(source, (from as NSString).lastPathComponent, folder, (to as NSString).lastPathComponent, UInt32(swap ? RENAME_SWAP : RENAME_EXCL)))
    }

    /// Makes the folders on the way to a file, never through a link.
    static func makeWay(to path: String) throws {
        let folder = (path as NSString).deletingLastPathComponent
        if case .folder = look(folder) { return }
        try makeWay(to: folder)
        guard with(folder, { mkdirat($0, $1, 0o777) }) == 0 || errno == EEXIST else { throw error() }
    }

    /// Does something to a folder by its name in the one around it. -1 when a link is on the way there.
    @discardableResult
    private static func with(_ folder: String, _ body: (_ around: Int32, _ name: String) -> Int32) -> Int32 {
        let around = open((folder as NSString).deletingLastPathComponent, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
        guard around >= 0 else { return -1 }
        let result = body(around, (folder as NSString).lastPathComponent), code = errno
        close(around)
        errno = code
        return result
    }

    /// Removes a folder when there's nothing in it.
    static func removeEmpty(_ folder: String) { with(folder) { unlinkat($0, $1, AT_REMOVEDIR) } }
    static func permit(_ folder: String, _ mode: UInt16) { with(folder) { fchmodat($0, $1, mode_t(mode), AT_SYMLINK_NOFOLLOW) } }

    static func contents(_ path: String) -> [String] {
        guard let folder = opendir(path) else { return [] }
        defer { closedir(folder) }
        var names: [String] = []
        while let entry = readdir(folder) {
            let name = withUnsafePointer(to: &entry.pointee.d_name) { $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) { String(cString: $0) } }
            if name != ".", name != ".." { names.append(name) }
        }
        return names
    }

    /// A path under a project's top that stays there, and out of git's own folder.
    static func isInside(_ path: String) -> Bool {
        !path.isEmpty && !path.hasPrefix("/") && !path.split(separator: "/").contains { $0 == ".." || $0.lowercased() == ".git" }
    }

    static func digest(_ path: String, isLink: Bool) throws -> String {
        var hash = SHA256()
        if isLink {
            hash.update(data: Data(try FileManager.default.destinationOfSymbolicLink(atPath: path).utf8))
        } else {
            let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
            defer { try? file.close() }
            while let part = try autoreleasepool(invoking: { try file.read(upToCount: 1 << 20) }), !part.isEmpty { hash.update(data: part) }
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// Paths by their bytes: in Swift a slash and an accent after it (a name can begin with one, in Arabic too) are one character.
extension String {
    var pathParts: [String] { utf8.split(separator: 47).map { String(Substring($0)) } }

    func isInside(_ folder: String) -> Bool { utf8.count > folder.utf8.count && utf8.starts(with: (folder + "/").utf8) }

    func without(first bytes: Int) -> String { String(decoding: utf8.dropFirst(bytes), as: UTF8.self) }

    /// The name by its bytes, as git tells names apart: a letter with its mark and the two apart are one text in Swift.
    var bytes: Data { Data(utf8) }
}

/// Changes a set of files all together, or none of them, and never destroys one: what was there is moved into
/// `store`, not written over. A file someone changes at the same moment is noticed after the move, and put back.
///
/// What it's about to do is on the disk first, so if Lanes or the Mac stops halfway, `mend` puts everything back.
struct FileExchange {
    /// One version of a file.
    struct Sight: Codable, Equatable {
        var print: Disk.Print, isLink: Bool, digest: String

        /// nil when it's not a file or a link.
        static func of(_ path: String) throws -> Sight? {
            switch Disk.look(path) {
            case .file(let print): Sight(print: print, isLink: false, digest: try Disk.digest(path, isLink: false))
            case .link(let print): Sight(print: print, isLink: true, digest: try Disk.digest(path, isLink: true))
            default: nil
            }
        }

        func isAlike(_ other: Sight) -> Bool { digest == other.digest && isLink == other.isLink && print.isExecutable == other.print.isExecutable }

        /// Whether the very same file, unchanged, is at a path; or, with `orAlike`, another with the same in it.
        func isAt(_ path: String, orAlike: Bool = false) -> Bool {
            switch (Disk.look(path), isLink) {
            case (.file(let now), false), (.link(let now), true):
                if now == print { return true }
                return orAlike && now.size == print.size && now.isExecutable == print.isExecutable && (try? Disk.digest(path, isLink: isLink)) == digest
            default: return false
            }
        }
    }

    /// A file that changes from one version to another. nil: it isn't there.
    struct Step: Codable, Equatable { var path: String, before: Sight?, after: Sight? }

    struct Record: Codable {
        enum Phase: String, Codable { case doing, done, stuck }
        var root: String, steps: [Step], phase = Phase.doing, date = Date()
        /// Folders that weren't there, outermost first.
        var made: [String] = []
        /// The folders files are taken out of, and their permissions: an empty one goes too, as it does with git.
        var emptied: [String: UInt16] = [:]
        /// The permissions of folders that are made again.
        var permissions: [String: UInt16] = [:]
        /// Folders that were there with nothing in them: the person's own, so undoing leaves them.
        var empty: [String] = []
    }

    /// Someone changed this file while it was being replaced.
    struct Changed: Error { let path: String }
    /// The tests' way of pulling the plug: nothing is put back.
    struct Unplugged: Error {}

    let store: String
    private(set) var record: Record
    /// Called before anything changes on the disk.
    var before: () throws -> Void = {}

    init(store: String, root: String, steps: [Step], permissions: [String: UInt16] = [:], leaving: [String] = []) {
        (self.store, record) = (store, Record(root: root, steps: steps, permissions: permissions))
        var made: [String] = []
        for step in steps {
            let folders = Self.folders(of: step.path)
            if step.after != nil {
                for folder in folders where !made.contains(folder) { if case .folder = Disk.look(root + "/" + folder) {} else { made.append(folder) } }
                if let last = folders.last(where: { !made.contains($0) }), !record.empty.contains(last), Disk.contents(root + "/" + last).isEmpty { record.empty.append(last) }
            } else {
                for folder in folders where !leaving.contains(folder) {
                    var s = stat()
                    if lstat(root + "/" + folder, &s) == 0 { record.emptied[folder] = UInt16(s.st_mode) & 0o7777 }
                }
            }
        }
        record.made = made
    }

    private init(store: String, record: Record) { (self.store, self.record) = (store, record) }

    static func load(_ store: String) -> FileExchange? {
        FileManager.default.contents(atPath: store + "/record.json").flatMap { try? JSONDecoder().decode(Record.self, from: $0) }.map { FileExchange(store: store, record: $0) }
    }

    /// Where step `n`'s new version waits, and where the old one goes.
    func new(_ n: Int) -> String { "\(store)/new-\(n)" }
    func old(_ n: Int) -> String { "\(store)/old-\(n)" }
    private func place(_ n: Int) -> String { record.root + "/" + record.steps[n].path }

    /// Every new version is in the store by now, where `new` says.
    mutating func run() throws {
        try before()
        try save(.doing)
        do {
            try exchange()
            try before()
            try save(.done)
        } catch let error as Unplugged {
            throw error
        } catch {
            let stuck = try putBack()
            guard stuck.isEmpty else { try? save(.stuck); throw stuckProblem(stuck) }
            throw error
        }
    }

    private func exchange() throws {
        let steps = record.steps
        for (n, step) in steps.enumerated() where step.after == nil {
            try before()
            try Disk.move(place(n), to: old(n))
            guard let was = step.before, was.isAt(old(n)) else { throw Changed(path: step.path) }
        }
        for folder in record.emptied.keys.sorted(by: { $0.utf8.count > $1.utf8.count }) {
            try before()
            Disk.removeEmpty(record.root + "/" + folder)
        }
        for (n, step) in steps.enumerated() where step.after != nil {
            if let was = step.before {
                try before()
                do {
                    try Disk.move(new(n), to: place(n), swap: true)
                } catch let error as NSError where error.code == Int(ENOTSUP) {
                    // Older disks (HFS+) can't change two files' places at once: one after the other, then.
                    try Disk.move(place(n), to: old(n))
                    guard was.isAt(old(n)) else { throw Changed(path: step.path) }
                    try before()
                    try put(n)
                    continue
                }
                guard was.isAt(new(n)) else { throw Changed(path: step.path) }
                try before()
                try Disk.move(new(n), to: old(n))
            } else {
                try before()
                try Disk.makeWay(to: place(n))
                try before()
                try put(n)
            }
        }
        for folder in record.made { if let mode = record.permissions[folder] { Disk.permit(record.root + "/" + folder, mode) } }
        // A program that had one of the files open has written in it after it moved.
        for (n, step) in steps.enumerated() { if let was = step.before, !was.isAt(old(n)) { throw Changed(path: step.path) } }
    }

    private func put(_ n: Int) throws {
        do { try Disk.move(new(n), to: place(n)) } catch let error as NSError where error.code == Int(EEXIST) { throw Changed(path: record.steps[n].path) }
    }

    /// Puts everything back as it was, from wherever it stopped, also when that was in here. What someone changed
    /// in the meantime stays as it is, and is named: then the version from before stays in the store.
    private func putBack() throws -> [String] {
        var stuck: [String] = []
        for (n, step) in record.steps.enumerated().reversed() {
            guard let after = step.after else { continue }
            try before()
            let isWaiting = after.isAt(new(n)), isOurs = after.isAt(place(n), orAlike: true)
            guard let was = step.before else {
                if isWaiting { continue }
                if isOurs { try? Disk.move(place(n), to: new(n)) }
                if Disk.look(place(n)) != .nothing { stuck.append(step.path) }
                continue
            }
            // Or someone put it back already, with git.
            if was.isAt(place(n), orAlike: true) { continue }
            do {
                if Disk.look(old(n)) != .nothing {
                    if isOurs, !isWaiting { try Disk.move(place(n), to: new(n)); try before() }
                    try Disk.makeWay(to: place(n))
                    try Disk.move(old(n), to: place(n))
                } else if !isWaiting {
                    // They've changed places, and what was there is still where the new one waited.
                    if !isOurs { try Disk.makeWay(to: place(n)) }
                    try Disk.move(new(n), to: place(n), swap: isOurs)
                }
            } catch let error as Unplugged { throw error } catch { stuck.append(step.path) }
        }
        // An emptied one is made again under its own name, when only the capitals of that were to change.
        for folder in record.made.reversed() + record.emptied.keys.sorted(by: { $0.utf8.count > $1.utf8.count }) { Disk.removeEmpty(record.root + "/" + folder) }
        for (n, step) in record.steps.enumerated() where step.after == nil && Disk.look(old(n)) != .nothing {
            try before()
            if step.before?.isAt(place(n), orAlike: true) ?? false { continue }
            do {
                try Disk.makeWay(to: place(n))
                try Disk.move(old(n), to: place(n))
            } catch { stuck.append(step.path) }
        }
        for (folder, mode) in record.emptied { Disk.permit(record.root + "/" + folder, mode) }
        return stuck
    }

    /// Whether everything it names is in the project. Its record is a file in the project's git folder, which a project from
    /// someone else can come with: it says nothing about where else to write.
    var isInside: Bool {
        (record.steps.map(\.path) + record.made + record.emptied.keys + record.permissions.keys).allSatisfy(Disk.isInside)
    }

    /// Puts back what a stop halfway left in the project at `root`. Only for who holds the project's `lock`: another one may be at work.
    static func mend(_ stores: String, in root: String, before: @escaping () throws -> Void = {}) throws {
        for name in Disk.contents(stores) {
            let store = stores + "/" + name
            // It stopped while the new versions were still being laid out. The project wasn't touched.
            if Disk.look(store + "/record.json") == .nothing { try? FileManager.default.removeItem(atPath: store); continue }
            guard var exchange = load(store), exchange.record.phase == .doing, exchange.isInside else { continue }
            exchange.before = before
            // It may have been moved since.
            exchange.record.root = root
            let stuck = try exchange.putBack()
            guard stuck.isEmpty else {
                try? exchange.save(.stuck)
                throw exchange.stuckProblem(stuck)
            }
            try? FileManager.default.removeItem(atPath: store)
        }
    }

    private func stuckProblem(_ paths: [String]) -> ProjectCopy.Problem {
        .cannot("Bringing changes into the project stopped halfway, and \(ProjectCopy.list(paths)) \(paths.count == 1 ? "was" : "were") changed since. The rest is as it was. The files from before are in \(store).")
    }

    private mutating func save(_ phase: Record.Phase) throws {
        record.phase = phase
        let path = store + "/record.json", data = try JSONEncoder().encode(record)
        let file = open(path + ".next", O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw Disk.error() }
        defer { close(file) }
        try data.withUnsafeBytes { bytes in
            var at = 0
            while at < bytes.count {
                let n = write(file, bytes.baseAddress! + at, bytes.count - at)
                guard n > 0 else { throw Disk.error() }
                at += n
            }
        }
        // On the disk itself, not on its way there: this has to be true after a power cut too.
        if fcntl(file, F_FULLFSYNC) != 0 { fsync(file) }
        try Disk.check(rename(path + ".next", path))
    }

    private static func folders(of path: String) -> [String] {
        let parts = path.pathParts.dropLast()
        return parts.indices.map { parts[...$0].joined(separator: "/") }
    }
}
