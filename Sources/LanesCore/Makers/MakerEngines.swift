import Foundation

public enum MakerEngines {
    /// How to talk to a maker's program. nil for Claude Code: it runs in a terminal of its own.
    public static func engine(for maker: Maker) -> (any MakerEngine)? {
        switch maker {
        case .claude: nil
        case .codex: CodexEngine()
        case .grok, .google: ACPEngine()
        }
    }
}
