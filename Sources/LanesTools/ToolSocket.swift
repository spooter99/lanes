import Darwin
import Foundation

/// What `lanes-tools` asks the running Lanes: one tool, for the conversation whose secret it was given.
public struct ToolRequest: Equatable, Sendable {
    public var secret: String
    public var tool: String
    /// The call's arguments, as JSON.
    public var arguments: Data

    public init(secret: String, tool: String, arguments: Data) { (self.secret, self.tool, self.arguments) = (secret, tool, arguments) }

    var line: Data? {
        guard let given = try? JSONSerialization.jsonObject(with: arguments) as? [String: Any] else { return nil }
        return Wire.line(["secret": secret, "tool": tool, "arguments": given])
    }

    init?(line: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let secret = o["secret"] as? String, let tool = o["tool"] as? String,
              let arguments = try? JSONSerialization.data(withJSONObject: o["arguments"] as? [String: Any] ?? [:]) else { return nil }
        self.init(secret: secret, tool: tool, arguments: arguments)
    }
}

/// What the agent reads back: plain words.
public struct ToolReply: Equatable, Sendable {
    public var text: String
    public var isError: Bool

    public init(_ text: String, isError: Bool = false) { (self.text, self.isError) = (text, isError) }

    var line: Data { Wire.line(["text": text, "isError": isError]) ?? Data() }

    init?(line: Data) {
        guard let o = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let text = o["text"] as? String else { return nil }
        self.init(text, isError: o["isError"] as? Bool ?? false)
    }
}

enum Wire {
    /// One line longer than this isn't a request.
    static let longest = 4 << 20

    static func line(_ object: [String: Any]) -> Data? {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes, .sortedKeys]) else { return nil }
        data.append(UInt8(ascii: "\n"))
        return data
    }

    /// The socket's address. macOS takes longer paths than `sockaddr_un` has room for, as long as the length says so.
    static func withAddress<R>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> R) -> R? {
        let bytes = Array(path.utf8), start = MemoryLayout<sockaddr_un>.offset(of: \.sun_path)!, length = start + bytes.count + 1
        guard length <= 250 else { return nil }
        var storage = [UInt8](repeating: 0, count: max(length, MemoryLayout<sockaddr_un>.size))
        storage[0] = UInt8(length)
        storage[1] = UInt8(AF_UNIX)
        storage.replaceSubrange(start..<(start + bytes.count), with: bytes)
        return storage.withUnsafeBytes { body($0.baseAddress!.assumingMemoryBound(to: sockaddr.self), socklen_t(length)) }
    }

    static func open() -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return fd }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        quiet(fd)
        return fd
    }

    /// Writing to someone who has gone is an error, not the end of the program.
    static func quiet(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    static func write(_ data: Data, to fd: Int32) -> Bool {
        data.withUnsafeBytes { raw in
            var sent = 0
            while sent < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + sent, raw.count - sent)
                if n > 0 { sent += n } else if n < 0, errno == EINTR { continue } else { return false }
            }
            return true
        }
    }

    /// Reads up to the end of the line. nil when the other side went first, or said too much.
    static func readLine(_ fd: Int32) -> Data? {
        var line = Data(), chunk = [UInt8](repeating: 0, count: 16_384)
        while line.count <= longest {
            let n = read(fd, &chunk, chunk.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return nil }
            if let end = chunk[..<n].firstIndex(of: UInt8(ascii: "\n")) { return line + chunk[..<end] }
            line += chunk[..<n]
        }
        return nil
    }
}

/// One call to the running Lanes. It can be given up from another thread.
public final class ToolCallLine: @unchecked Sendable {
    public enum Failure: Error, Equatable { case notThere, wentAway }

    private let lock = NSLock()
    private var fd: Int32 = -1, over = false

    public init() {}

    /// Asks, and waits for the answer however long it takes.
    public func ask(_ request: ToolRequest, at socket: String) -> Result<ToolReply, Failure> {
        let here = Wire.open()
        guard here >= 0, let line = request.line else { return .failure(.notThere) }
        defer { lock.withLock { fd = -1 }; Darwin.close(here) }
        guard Wire.withAddress(socket, { connect(here, $0, $1) }) == 0 else { return .failure(.notThere) }
        guard lock.withLock({ if !over { fd = here }; return !over }) else { return .failure(.wentAway) }
        guard Wire.write(line, to: here), let answer = Wire.readLine(here), let reply = ToolReply(line: answer) else { return .failure(.wentAway) }
        return .success(reply)
    }

    /// Lanes sees that nobody waits for the answer any more.
    public func giveUp() {
        lock.withLock {
            over = true
            if fd >= 0 { shutdown(fd, SHUT_RDWR) }
        }
    }
}

/// Lanes' end: a socket only this person can reach. What each request may do is for `answer` to say.
public final class ToolListener: @unchecked Sendable {
    public let path: String
    private let queue = DispatchQueue(label: "lanes.tools"), source: DispatchSourceRead

    /// - Parameter path: a file in a private folder. One left there by a Lanes that ended is replaced.
    public init?(path: String, answer: @escaping @Sendable (ToolRequest) async -> ToolReply) {
        let fd = Wire.open()
        guard fd >= 0 else { return nil }
        unlink(path)
        guard Wire.withAddress(path, { bind(fd, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(fd, 16) == 0 else { Darwin.close(fd); return nil }
        self.path = path
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler {
            let one = accept(fd, nil, nil)
            guard one >= 0 else { return }
            var user = uid_t(), group = gid_t()
            guard getpeereid(one, &user, &group) == 0, user == getuid() else { Darwin.close(one); return }
            _ = fcntl(one, F_SETFD, FD_CLOEXEC)
            Wire.quiet(one)
            // Someone who connects and says nothing doesn't keep a thread for long.
            var wait = timeval(tv_sec: 10, tv_usec: 0)
            for option in [SO_RCVTIMEO, SO_SNDTIMEO] { setsockopt(one, SOL_SOCKET, option, &wait, socklen_t(MemoryLayout<timeval>.size)) }
            DispatchQueue.global().async { Self.serve(one, answer) }
        }
        source.setCancelHandler { Darwin.close(fd) }
        source.resume()
    }

    private static func serve(_ fd: Int32, _ answer: @escaping @Sendable (ToolRequest) async -> ToolReply) {
        guard let asked = Wire.readLine(fd), let request = ToolRequest(line: asked) else { Darwin.close(fd); return }
        let work = Task { await answer(request) }, line = DispatchQueue(label: "lanes.tools.call")
        // It says nothing more, so anything to read is its end: nobody waits for the answer any more.
        let caller = DispatchSource.makeReadSource(fileDescriptor: fd, queue: line)
        caller.setEventHandler { work.cancel(); caller.suspend() }
        caller.setCancelHandler { Darwin.close(fd) }
        caller.resume()
        Task {
            let reply = await work.value
            line.async {
                let left = work.isCancelled
                if !left { _ = Wire.write(reply.line, to: fd) }
                caller.cancel()
                // A source that rests doesn't end.
                if left { caller.resume() }
            }
        }
    }

    public func close() {
        guard !source.isCancelled else { return }
        source.cancel()
        unlink(path)
    }
}
