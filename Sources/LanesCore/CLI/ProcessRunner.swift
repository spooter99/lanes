import Darwin
import Foundation

public struct ProcessOutput: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data
    public let timedOut: Bool

    public var stdoutText: String { String(decoding: stdout, as: UTF8.self) }
    public var stderrText: String { String(decoding: stderr, as: UTF8.self) }
}

public enum ProcessRunnerError: Error, LocalizedError {
    case couldNotStart(String)

    public var errorDescription: String? {
        switch self {
        case .couldNotStart(let detail): return "Couldn't start the program: \(detail)"
        }
    }
}

/// Runs a short command (not a terminal session) and collects its output.
/// stdin is /dev/null, so nothing can wait for typing, unless `input` is given.
public enum ProcessRunner {
    /// - Parameters:
    ///   - input: written to the program's stdin. It stays open until `doneWhen` says the output
    ///     is complete (a server answering requests), or is closed at once without `doneWhen`.
    ///   - doneWhen: looks at the output so far; once true, stdin closes and the program is
    ///     asked to quit a second later if it hasn't.
    public static func run(_ executable: String, _ arguments: [String], environment: [String: String],
                           currentDirectory: URL? = nil, timeout: TimeInterval = 30,
                           maxOutput: Int = 16 * 1024 * 1024, input: Data? = nil,
                           doneWhen: (@Sendable (Data) -> Bool)? = nil) async -> Result<ProcessOutput, Error> {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.environment = environment
            if let currentDirectory { process.currentDirectoryURL = currentDirectory }
            let inPipe = input == nil ? nil : Pipe()
            process.standardInput = inPipe ?? FileHandle.nullDevice
            let outPipe = Pipe(), errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            let state = RunState()
            let closeInput: @Sendable () -> Void = {
                if let inPipe, state.claimInputClose() { try? inPipe.fileHandleForWriting.close() }
            }
            let finish: @Sendable () -> Void = {
                guard let exitCode = state.readyToFinish() else { return }
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let (out, err, timedOut) = state.snapshot()
                state.letGo()
                continuation.resume(returning: .success(
                    ProcessOutput(exitCode: exitCode, stdout: out, stderr: err, timedOut: timedOut)))
            }
            // Not for a session that's started in a terminal just now: while that has them too, there's no end to them.
            for pipe in [inPipe, outPipe, errPipe] { for end in [pipe?.fileHandleForReading, pipe?.fileHandleForWriting] { if let end { _ = fcntl(end.fileDescriptor, F_SETFD, FD_CLOEXEC) } } }
            // Reading never waits: only what's there is taken.
            for pipe in [outPipe, errPipe] { _ = fcntl(pipe.fileHandleForReading.fileDescriptor, F_SETFL, O_NONBLOCK) }
            // A Mac with much to do can get round to the handlers below long after the program has ended. All it said is in
            // the pipes by then, so it's taken from there before anyone gives up on them: nothing of it is ever missing, also
            // when something else has the pipes too and there's no end to them.
            state.hold(process, finish) {
                _ = state.read(outPipe.fileHandleForReading.fileDescriptor, stdout: true, max: maxOutput)
                _ = state.read(errPipe.fileHandleForReading.fileDescriptor, stdout: false, max: maxOutput)
            }
            // At the end of a pipe its handler is removed, so it isn't called again and again.
            outPipe.fileHandleForReading.readabilityHandler = { handle in
                if state.read(handle.fileDescriptor, stdout: true, max: maxOutput) {
                    handle.readabilityHandler = nil
                    finish()
                } else if let doneWhen, state.claimDone(doneWhen) {
                    closeInput()
                    let pid = process.processIdentifier
                    DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) {
                        if process.isRunning { kill(pid, SIGTERM) }
                    }
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                guard state.read(handle.fileDescriptor, stdout: false, max: maxOutput) else { return }
                handle.readabilityHandler = nil
                finish()
            }

            process.terminationHandler = { finished in
                closeInput()
                state.markExited(finished.terminationStatus)
                state.readRest()
                finish()
                // A grandchild that keeps a pipe open mustn't hang us: finish anyway after a second.
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) { state.giveUpWaitingForEOF() }
            }

            do {
                try process.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                if state.claimFailure() {
                    state.letGo()
                    continuation.resume(returning: .failure(ProcessRunnerError.couldNotStart(error.localizedDescription)))
                }
                return
            }
            if let inPipe, let input {
                // A program that quits early mustn't take Lanes with it (SIGPIPE).
                _ = fcntl(inPipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? inPipe.fileHandleForWriting.write(contentsOf: input)
                if doneWhen == nil { closeInput() }
            }

            let pid = process.processIdentifier
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard let process = state.running, process.isRunning else { return }
                state.markTimedOut()
                kill(pid, SIGTERM)
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
                    if process.isRunning { kill(pid, SIGKILL) }
                }
            }
        }
    }

    /// Thread-safe output buffers, and the rule for finishing exactly once: after the
    /// process exits and both pipes reached their end (or a grace period passed).
    private final class RunState: @unchecked Sendable {
        private let lock = NSLock()
        private var out = Data()
        private var err = Data()
        private var timedOut = false
        private var exitCode: Int32?
        private var stdoutEOF = false
        private var stderrEOF = false
        private var gaveUp = false
        private var finished = false
        private var done = false
        private var inputClosed = false
        /// Until it's done. What waits for the time to be up only knows this object, so the program's pipes close
        /// with the program: an app may have few files open, and a minute of short commands would use them up.
        private var process: Process?
        private var finish: (@Sendable () -> Void)?
        private var rest: (@Sendable () -> Void)?
        /// Each pipe is read by one at a time, so what's in it stays in order.
        private let readingOut = NSLock(), readingErr = NSLock()

        var running: Process? {
            lock.lock(); defer { lock.unlock() }
            return process
        }

        func hold(_ process: Process, _ finish: @escaping @Sendable () -> Void, rest: @escaping @Sendable () -> Void) {
            lock.lock(); (self.process, self.finish, self.rest) = (process, finish, rest); lock.unlock()
        }

        func readRest() {
            lock.lock()
            let rest = rest
            lock.unlock()
            rest?()
        }

        /// Takes what's in a pipe now. True at the end of it.
        func read(_ file: Int32, stdout: Bool, max: Int) -> Bool {
            let reading = stdout ? readingOut : readingErr
            reading.lock(); defer { reading.unlock() }
            var chunk = [UInt8](repeating: 0, count: 65_536)
            // Someone who never stops talking doesn't keep whoever reads here for good.
            for _ in 0..<64 {
                let count = Darwin.read(file, &chunk, chunk.count)
                if count > 0 { append(Data(chunk[..<count]), toStdout: stdout, max: max); continue }
                if count < 0, errno == EINTR { continue }
                if count < 0, errno == EAGAIN { return false }
                markEOF(stdout: stdout)
                return true
            }
            return false
        }

        func letGo() {
            lock.lock()
            let last = (process, finish, rest, out, err)
            (process, finish, rest, out, err) = (nil, nil, nil, Data(), Data())
            lock.unlock()
            // Only now, as they may be the last to hold on to something that comes back here.
            withExtendedLifetime(last) {}
        }

        private func append(_ chunk: Data, toStdout: Bool, max: Int) {
            lock.lock(); defer { lock.unlock() }
            if toStdout {
                if out.count < max { out.append(chunk.prefix(max - out.count)) }
            } else {
                if err.count < max { err.append(chunk.prefix(max - err.count)) }
            }
        }

        private func markEOF(stdout: Bool) {
            lock.lock(); defer { lock.unlock() }
            if stdout { stdoutEOF = true } else { stderrEOF = true }
        }

        func markExited(_ code: Int32) {
            lock.lock(); exitCode = code; lock.unlock()
        }

        func giveUpWaitingForEOF() {
            readRest()
            lock.lock()
            gaveUp = true
            let finish = finish
            lock.unlock()
            finish?()
        }

        /// True the first time `isDone` holds for the output so far.
        func claimDone(_ isDone: (Data) -> Bool) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !done, isDone(out) else { return false }
            done = true
            return true
        }

        func claimInputClose() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if inputClosed { return false }
            inputClosed = true
            return true
        }

        func markTimedOut() {
            lock.lock(); timedOut = true; lock.unlock()
        }

        func snapshot() -> (Data, Data, Bool) {
            lock.lock(); defer { lock.unlock() }
            return (out, err, timedOut)
        }

        /// The exit code, the first time everything is in; nil otherwise.
        func readyToFinish() -> Int32? {
            lock.lock(); defer { lock.unlock() }
            guard !finished, let exitCode, (stdoutEOF && stderrEOF) || gaveUp else { return nil }
            finished = true
            return exitCode
        }

        /// True the first time only (for a process that never started).
        func claimFailure() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if finished { return false }
            finished = true
            return true
        }
    }
}
