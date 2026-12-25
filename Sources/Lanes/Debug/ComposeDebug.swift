import AppKit

/// Types in a writing box for tests and pictures, through the same path as the keyboard.
@MainActor
enum ComposeDebug {
    static func run(_ args: [String: String], chat: ChatStore?) {
        // comment=3 [of=cart.ts] [text=…]: the box for a comment on that changed line, or the comment itself.
        if let chat, let line = Int(args["comment"] ?? ""), let change = chat.changes.first(where: { args["of"].map($0.path.hasSuffix) ?? true }), change.lines.indices.contains(line) {
            chat.startComment(on: change, at: line)
            if let text = args["text"] { chat.commenting?.words = text; chat.addComment() }
            return
        }
        // back=2: "Go back to here" on the person's second message; branch=2: "Branch off from here"; branch=0: all of it.
        if let chat, let number = Int(args["back"] ?? args["branch"] ?? "") {
            let said = chat.entries.compactMap { entry -> String? in if case .message(let item) = entry, case .user(let text, _) = item.body { return text } else { return nil } }
            if number == 0 { AppModel.shared.branchOff(chat.id) } else if said.indices.contains(number - 1) {
                if args["back"] != nil { AppModel.shared.goBack(to: said[number - 1], in: chat.id) } else { AppModel.shared.branchOff(chat.id, from: said[number - 1]) }
            }
            return
        }
        let field = chat.map { $0.field } ?? StartDraft.shared.field
        if args["clear"] == "1" {
            field?.selectAll(nil)
            field?.insertText("", replacementRange: field?.selectedRange() ?? NSRange())
            if let chat { chat.files = [] } else { StartDraft.shared.files = [] }
        }
        if let path = args["file"] {
            let file = URL(fileURLWithPath: path)
            if let chat { chat.files.append(file) } else { StartDraft.shared.files.append(file) }
        }
        if let text = args["text"] {
            field?.insertText(text.replacingOccurrences(of: "\\n", with: "\n"), replacementRange: field?.selectedRange() ?? NSRange())
        }
        let keys: [String: Selector] = ["up": #selector(NSResponder.moveUp(_:)), "down": #selector(NSResponder.moveDown(_:)), "tab": #selector(NSResponder.insertTab(_:)),
                                        "return": #selector(NSResponder.insertNewline(_:)), "escape": #selector(NSResponder.cancelOperation(_:))]
        if let key = args["key"], let selector = keys[key] { field?.doCommand(by: selector) }
        if args["usage"] == "1" { chat?.usageShown.toggle() }
    }
}
