import Foundation

/// Finds a maker's own program, wherever its installer put it.
public enum MakerLocator {
    public static func candidates(_ maker: Maker, home: URL, override: String?, shellPath: String?) -> [String] {
        var list: [String] = []
        if let override, !override.isEmpty { list.append((override as NSString).expandingTildeInPath) }
        // Where most installers put it, then the shell's own choice.
        list.append(home.appendingPathComponent(".local/bin/" + maker.command).path)
        for folder in (shellPath ?? "").split(separator: ":") where folder.hasPrefix("/") { list.append(folder + "/" + maker.command) }
        let homes = [".\(maker.command)/bin", ".npm-global/bin", ".bun/bin"].map { home.appendingPathComponent($0).path }
        list += (homes + ["/opt/homebrew/bin", "/usr/local/bin"]).map { $0 + "/" + maker.command }
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }
    }

    /// Where it is and which version. nil when it isn't installed, or doesn't run.
    /// - Parameter onlyAtHome: in a test home, the programs of the person whose Mac this is aren't touched.
    public static func locate(_ maker: Maker, home: URL, override: String?, environment: [String: String], onlyAtHome: Bool = false) async -> MakerProgram? {
        let places = candidates(maker, home: home, override: override, shellPath: environment["PATH"]).filter { !onlyAtHome || $0.hasPrefix(home.path + "/") }
        for path in places where FileManager.default.isExecutableFile(atPath: path) {
            guard case .success(let out) = await ProcessRunner.run(path, ["--version"], environment: environment, timeout: 20), out.exitCode == 0 else { continue }
            return MakerProgram(maker: maker, path: path, version: version(in: out.stdoutText), environment: environment)
        }
        return nil
    }

    /// "codex-cli 0.144.5", "grok 1.0.77 (50ca579fa996) [stable]", "1.6.4".
    public static func version(in text: String) -> String? {
        text.range(of: #"\d+\.\d+(\.\d+)?"#, options: .regularExpression).map { String(text[$0]) }
    }

    /// The person's own shell environment, without what's about Claude: it isn't the other makers' business,
    /// and their programs would think they run inside Claude Code.
    public static func environment(from launch: [String: String]) -> [String: String] {
        launch.filter { name, _ in !["CLAUDE", "ANTHROPIC", "LANES_"].contains { name.hasPrefix($0) } }
    }
}
