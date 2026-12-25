import Darwin
import Foundation

/// Lets only one copy of Lanes use its saved files. Two copies each keep the whole list of
/// conversations in memory and save all of it, so each would erase what the other added.
///
/// The lock is macOS's own (`flock`), so it goes away by itself when Lanes ends, however it ends.
/// The file also says who holds it, so a second copy can bring the first one forward.
public final class InstanceLock {
    public struct Holder: Codable, Equatable, Sendable {
        public var pid: Int32
        public var version: String

        public init(pid: Int32, version: String) {
            self.pid = pid
            self.version = version
        }
    }

    public enum Outcome {
        case acquired(InstanceLock)
        /// Another copy has it (nil when the file doesn't say who).
        case held(by: Holder?)
        /// The lock couldn't be tried at all (a read-only disk, say). Lanes then opens as usual.
        case unavailable
    }

    private let descriptor: Int32

    private init(descriptor: Int32) { self.descriptor = descriptor }

    deinit { close(descriptor) }

    public static func acquire(file: URL, holder: Holder) -> Outcome {
        try? AppPaths.ensurePrivateDirectory(file.deletingLastPathComponent())
        // Close-on-exec: the programs Lanes starts mustn't keep the lock after Lanes ends.
        let fd = open(file.path, O_RDWR | O_CREAT | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return .unavailable }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            let busy = errno == EWOULDBLOCK
            close(fd)
            guard busy else { return .unavailable }
            let other = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Holder.self, from: $0) }
            return .held(by: other)
        }
        if let data = try? JSONEncoder().encode(holder) {
            ftruncate(fd, 0)
            _ = data.withUnsafeBytes { pwrite(fd, $0.baseAddress, $0.count, 0) }
        }
        return .acquired(InstanceLock(descriptor: fd))
    }
}
