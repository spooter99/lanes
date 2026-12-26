import Foundation

/// A conversation as a Markdown document to keep or share: who said what, with code as it was, and
/// each of Claude's steps in a line.
public enum ConversationExport {
    /// `place`: the folder as people read it ("~/projects/shop").
    public static func markdown(_ items: [ChatItem], title: String, folder: String, place: String? = nil, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        var out = ["# " + oneLine(title)]
        var about = ["Saved from Lanes on " + ConversationDate.full(for: now, calendar: calendar, locale: locale)]
        if let from = items.lazy.compactMap(\.date).first { about.insert("Started " + ConversationDate.full(for: from, calendar: calendar, locale: locale), at: 0) }
        out.append(about.joined(separator: ". ") + ".  \nFolder: `\(place ?? folder)`")

        var speaker: String?
        var steps: [String] = []
        func closeSteps() {
            if !steps.isEmpty { out.append(steps.joined(separator: "\n")) }
            steps = []
        }
        func says(_ who: String) {
            closeSteps()
            guard speaker != who else { return }
            speaker = who
            out.append("## " + who)
        }
        for item in items {
            let who = (item.maker ?? .claude).name
            switch item.body {
            case .user(let text, let images):
                let message = AttachedFiles(text)
                says(message.isLeads ? "The project's agent" : "You")
                if !message.words.isEmpty { out.append(message.words) }
                var with = message.files.map { "`\($0)`" }
                if !images.isEmpty { with.append(images.count == 1 ? "a picture" : "\(images.count) pictures") }
                if !with.isEmpty { out.append("*With \(with.joined(separator: ", "))*") }
            case .command(let name, let output):
                says("You")
                out.append("`\(name)`")
                if !output.isEmpty { out.append(fenced(output)) }
            case .text(let text):
                says(who)
                out.append(text)
            case .thinking: continue
            case .tool(let call):
                if speaker != who { says(who) }
                switch call.kind {
                case .question:
                    closeSteps()
                    out += call.questions.map { "**\(who) asked:** \($0.text)" + ($0.answer.map { "  \n**You answered:** \($0)" } ?? "") }
                case .plan:
                    closeSteps()
                    if !call.detail.isEmpty { out.append("**\(who)'s plan**\n\n" + call.detail) }
                default: steps.append(step(call, in: folder))
                }
            case .note(let note):
                closeSteps()
                switch note {
                case .interrupted: out.append("*You stopped \(who) here.*")
                case .summarised: out.append("*\(who) summed up what came before here, to make room.*")
                case .handover(_, let to): out.append("*\(to.name) carried on from here.*")
                case .report(let report): out.append("*\(oneLine(report.summary))*")
                case .error(let text): out.append("*Something went wrong: \(oneLine(text))*")
                }
            }
        }
        closeSteps()
        return out.joined(separator: "\n\n") + "\n"
    }

    /// "- Edited `src/cart.ts` (+3 −3)".
    private static func step(_ call: ToolCall, in folder: String) -> String {
        var line = "- " + oneLine(call.title)
        if let path = call.path {
            let name = (path as NSString).lastPathComponent
            // The whole way there from the project's folder, instead of only its name.
            if call.title.hasSuffix(name) { line = "- " + oneLine(String(call.title.dropLast(name.count))) + " `\(ShortPath.short(path, in: folder))`" }
        }
        if let change = call.change, call.state == .done { line += " (+\(change.added) −\(change.removed))" }
        if call.state == .failed { line += " (didn't work)" }
        if let url = call.artifact?.url { line += ": \(url.absoluteString)" }
        return line
    }

    /// In a fence longer than any inside it.
    private static func fenced(_ text: String) -> String {
        var fence = "```"
        while text.contains(fence) { fence += "`" }
        return fence + "\n" + text + "\n" + fence
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    /// A file name for it: the title, without what a file's name can't have.
    public static func fileName(for title: String) -> String {
        let clean = oneLine(title).map { "/:\\".contains($0) ? "-" : String($0) }.joined()
        let short = String(clean.drop { $0 == "." }.prefix(80)).trimmingCharacters(in: .whitespaces)
        return (short.isEmpty ? "Conversation" : short) + ".md"
    }
}
