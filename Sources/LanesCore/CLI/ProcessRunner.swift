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
                continuation.resume(returning: .success(
                    ProcessOutput(exitCode: exitCode, stdout: out, stderr: err, timedOut: timedOut)))
            }
            // At the end of a pipe its handler is removed, so it isn't called again and again.
            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    state.markEOF(stdout: true)
                    finish()
                } else {
                    state.append(chunk, toStdout: true, max: maxOutput)
                    if let doneWhen, state.claimDone(doneWhen) {
                        closeInput()
                        let pid = process.processIdentifier
                        DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) {
                            if process.isRunning { kill(pid, SIGTERM) }
                        }
                    }
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    handle.readabilityHandler = nil
                    state.markEOF(stdout: false)
                    finish()
                } else {
                    state.append(chunk, toStdout: false, max: maxOutput)
                }
            }

            process.terminationHandler = { finished in
                closeInput()
                state.markExited(finished.terminationStatus)
                finish()
                // A grandchild that keeps a pipe open mustn't hang us: finish anyway after a second.
                DispatchQueue.global().asyncAfter(deadline: .now() + 1.0) {
                    state.giveUpWaitingForEOF()
                    finish()
                }
            }

            do {
                try process.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                if state.claimFailure() {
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
                guard process.isRunning else { return }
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

        func append(_ chunk: Data, toStdout: Bool, max: Int) {
            lock.lock(); defer { lock.unlock() }
            if toStdout {
                if out.count < max { out.append(chunk.prefix(max - out.count)) }
            } else {
                if err.count < max { err.append(chunk.prefix(max - err.count)) }
            }
        }

        func markEOF(stdout: Bool) {
            lock.lock(); defer { lock.unlock() }
            if stdout { stdoutEOF = true } else { stderrEOF = true }
        }

        func markExited(_ code: Int32) {
            lock.lock(); exitCode = code; lock.unlock()
        }

        func giveUpWaitingForEOF() {
            lock.lock(); gaveUp = true; lock.unlock()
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
