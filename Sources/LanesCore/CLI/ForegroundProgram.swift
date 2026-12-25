import Darwin
import Foundation

/// What runs in the foreground of one of Lanes' terminals, to notice the person starting
/// Claude Code there by hand.
public enum ForegroundProgram {
    /// The program file a process runs, or nil (it ended, or isn't the person's).
    public static func executablePath(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }

    /// A process's own name. It's still known when the program's file is gone, as it is once Lanes was updated.
    public static func name(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 2 * Int(MAXCOMLEN) + 1)
        return proc_name(pid, &buffer, UInt32(buffer.count)) > 0 ? String(cString: buffer) : nil
    }

    /// Whether a process has a shell among its children: for Claude Code, a command it left running
    /// in the background (its tool servers are other programs).
    public static func hasShellChild(_ pid: Int32) -> Bool {
        var children = [Int32](repeating: 0, count: 512)
        let bytes = proc_listchildpids(pid, &children, Int32(children.count * MemoryLayout<Int32>.size))
        guard bytes > 0 else { return false }
        return children.prefix(Int(bytes)).filter { $0 > 0 }.contains { child in
            executablePath(child).map { ["zsh", "bash", "sh", "fish", "dash"].contains(($0 as NSString).lastPathComponent) } ?? false
        }
    }

    /// Whether that file is Claude Code: the one Lanes runs, or any install of it (a `claude`
    /// file, or the native installer's `…/claude/versions/<version>`).
    public static func isClaude(path: String, claudePath: String?) -> Bool {
        if let claudePath, let lanes = realPath(claudePath), lanes == realPath(path) { return true }
        let url = URL(fileURLWithPath: path)
        if url.lastPathComponent == "claude" { return true }
        let folder = url.deletingLastPathComponent()
        return folder.lastPathComponent == "versions" && folder.deletingLastPathComponent().lastPathComponent == "claude"
    }

    private static func realPath(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}
