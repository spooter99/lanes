import Foundation

/// Codex, through `codex app-server`: the interface OpenAI documents for apps
/// (https://learn.chatgpt.com/docs/app-server). It speaks JSON-RPC in lines, without the "jsonrpc" field.
public struct CodexEngine: MakerEngine {
    public init() {}

    public func open(_ program: MakerProgram, _ start: MakerStart) -> any MakerLink {
        let link = CodexLink(program, start)
        Task { await link.run() }
        return link
    }

    public func check(_ program: MakerProgram) async -> MakerCheck {
        await CodexLink(program, MakerStart(folder: NSTemporaryDirectory())).check()
    }
}
