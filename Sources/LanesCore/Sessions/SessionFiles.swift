import Foundation

/// Which sessions' private MCP files (they can hold keys) Lanes can delete now. Lanes writes the
/// file again at every start, so it's only needed while something still runs with it.
public enum SessionFiles {
    /// - Parameters:
    ///   - files: the names (session keys) of the files there now.
    ///   - running: sessions with a program running in Lanes.
    ///   - inUse: sessions Claude Code still runs somewhere Lanes doesn't hold: moved to its
    ///     background service, which can start them again from the same file.
    ///   - unsure: sessions Lanes can't tell about yet (it ended moments ago, or its account hasn't
    ///     answered recently). They wait for the next look.
    public static func removable(files: Set<String>, running: Set<String>, inUse: Set<String>,
                                 unsure: Set<String>) -> Set<String> {
        files.subtracting(running).subtracting(inUse).subtracting(unsure)
    }
}
