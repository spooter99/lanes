import Foundation

/// A program that talks in lines of JSON over its input and output, as the makers' programs do for apps.
public final class LineProcess: @unchecked Sendable {
    /// Each line it writes, in order. The stream ends when the program has.
    public let lines: AsyncStream<Data>
    public var pid: Int32? { lock.withLock { id } }
    /// The last of what it wrote to its error output: what to say when it ends badly. Never saved.
    public var problem: String { lock.withLock { String(decoding: errors.suffix(2_000), as: UTF8.self) } }
    public var exitCode: Int32? { lock.withLock { code } }

    private let process = Process(), input = Pipe(), output = Pipe(), error = Pipe()
    private var readers: [PipeReader] = []
    private let feed: AsyncStream<Data>.Continuation
    private let lock = NSLock()
    private let writing = DispatchQueue(label: "lanes.line-process.write")
    private var rest = Data(), errors = Data(), code: Int32?, id: Int32?, going = 3
    /// One line longer than this isn't a message.
    private static let longest = 64 << 20

    public init(_ executable: String, _ arguments: [String], environment: [String: String], folder: String) {
        (lines, feed) = AsyncStream.makeStream(of: Data.self, bufferingPolicy: .unbounded)
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        (process.standardInput, process.standardOutput, process.standardError) = (input, output, error)
        // Not for any other program Lanes starts, like one in a terminal: while that has them too, this one never
        // sees its input end. It would take longer to close, and be left behind when Lanes falls over.
        for pipe in [input, output, error] { for end in [pipe.fileHandleForReading, pipe.fileHandleForWriting] { _ = fcntl(end.fileDescriptor, F_SETFD, FD_CLOEXEC) } }
        // Writing to a program that has ended is an error here, not the end of Lanes.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    public func start() throws {
        process.terminationHandler = { [weak self, feed] process in
            self?.ended(code: process.terminationStatus)
            // A child it left behind can hold the pipes open: that isn't waited for long. (Not with `waitUntilExit`:
            // for a program that ends quickly it can wait for ever, and each time that's a thread gone.)
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                feed.finish()
                self?.stopReading()
            }
        }
        do { try process.run() } catch {
            feed.finish()
            throw error
        }
        lock.withLock { id = process.processIdentifier }
        let said = PipeReader(output.fileHandleForReading, over: { [weak self] in self?.ended() }) { [weak self] in self?.take($0) }
        let complained = PipeReader(error.fileHandleForReading, over: { [weak self] in self?.ended() }) { [weak self] data in
            guard let self else { return }
            lock.withLock { self.errors = Data((self.errors + data).suffix(8_000)) }
        }
        lock.withLock { readers = [said, complained] }
    }

    /// The program, or the last of what it said in one of its two ways: the stream ends after all three, so that why
    /// it ended is known by then.
    private func ended(code: Int32? = nil) {
        let isOver = lock.withLock {
            self.code = code ?? self.code
            going -= 1
            return going == 0
        }
        if isOver { feed.finish() }
        if code != nil { closeInput() }
    }

    private func closeInput() { writing.async { [input] in try? input.fileHandleForWriting.close() } }

    /// Something of it is still to be read, or could be: files of Lanes' that are open for it.
    var isOpen: Bool { lock.withLock { readers }.contains { !$0.isClosed } }

    private func stopReading() { lock.withLock { readers }.forEach { $0.stop() } }

    private func take(_ data: Data) {
        lock.lock()
        var out: [Data] = [], start = data.startIndex
        // Only what's new is searched: a long line (a picture, a whole conversation) comes in hundreds of pieces.
        while let end = data[start...].firstIndex(of: UInt8(ascii: "\n")) {
            rest += data[start..<end]
            if !rest.isEmpty { out.append(rest) }
            rest = Data()
            start = end + 1
        }
        rest += data[start...]
        if rest.count > Self.longest { rest = Data() }
        lock.unlock()
        for line in out { feed.yield(line) }
    }

    /// Writes one message, without ever holding up the caller.
    public func send(_ object: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: object, options: .withoutEscapingSlashes) else { return }
        data.append(UInt8(ascii: "\n"))
        writing.async { [input, data] in try? input.fileHandleForWriting.write(contentsOf: data) }
    }

    /// Closes its input, which ends these programs. One that stays is told to end, and then made to.
    public func close(patience: TimeInterval = 2) async {
        closeInput()
        await waitForEnd(patience)
        if process.isRunning { process.terminate(); await waitForEnd(patience) }
        if process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    private func waitForEnd(_ seconds: TimeInterval) async {
        let end = Date().addingTimeInterval(seconds)
        // In a task of its own: in one that's been cancelled nothing sleeps, and this would spin.
        await Task { while process.isRunning, Date() < end { try? await Task.sleep(nanoseconds: 40_000_000) } }.value
    }

    /// At once, for when Lanes itself is ending.
    public func endNow() { if process.isRunning { process.terminate() } }
}

/// Reads what a program writes, as it comes, and closes its end of the pipe after the last of it. One that writes in
/// thousands of tiny pieces is looked at a hundred times a second: every look wakes the Mac.
private final class PipeReader: @unchecked Sendable {
    private let source: DispatchSourceRead, queue = DispatchQueue(label: "lanes.line-process.read")
    private let heard: (Data) -> Void
    /// As much as a pipe holds. It goes with the last of it: what a program said is looked at long after it ended.
    private let room = UnsafeMutableRawBufferPointer.allocate(byteCount: 64 << 10, alignment: 16)
    // On its queue.
    private var last = DispatchTime(uptimeNanoseconds: 0), isPaused = false, isOver = false
    var isClosed: Bool { source.isCancelled }
    private static let pause = DispatchTimeInterval.milliseconds(10)

    init(_ handle: FileHandle, over: @escaping () -> Void, heard: @escaping (Data) -> Void) {
        self.heard = heard
        let descriptor = handle.fileDescriptor
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.read(descriptor) }
        source.setCancelHandler { [room] in
            try? handle.close()
            room.deallocate()
            over()
        }
        source.activate()
    }

    deinit {
        if isPaused { source.resume() }
        source.cancel()
    }

    private func read(_ descriptor: Int32) {
        // Not for ever: one that writes without end leaves room for being stopped.
        for _ in 0..<16 where !isOver {
            let count = Darwin.read(descriptor, room.baseAddress, room.count)
            if count < 0, errno == EINTR { continue }
            if count < 0, errno == EAGAIN { break }
            guard count > 0 else { end(); return }
            heard(Data(bytes: room.baseAddress!, count: count))
            if count < room.count { break }
        }
        let now = DispatchTime.now()
        if now < last + Self.pause { rest() }
        last = now
    }

    /// It has just been read: what comes in the next moment is read together.
    private func rest() {
        isPaused = true
        source.suspend()
        queue.asyncAfter(deadline: .now() + Self.pause) { [weak self] in
            guard let self, isPaused else { return }
            isPaused = false
            source.resume()
        }
    }

    private func end() {
        guard !isOver else { return }
        isOver = true
        if isPaused { isPaused = false; source.resume() }
        source.cancel()
    }

    func stop() { queue.async { self.end() } }
}
