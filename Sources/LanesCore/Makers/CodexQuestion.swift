import Foundation

/// A request of Codex's that waits for the person, and how to answer it in the shape Codex wants.
struct CodexQuestion {
    /// What goes back to Codex, or what has to be put right first.
    enum Reply {
        case result([String: Any])
        case again(String)
    }

    private enum Sort {
        /// Each option's answer.
        case decision([String: [String: Any]])
        case questions([CodexJSON])
        case form([String: CodexJSON], required: Set<String>)
    }

    /// Codex's own id for the request: a number or a text.
    let request: Any
    let thread: String?
    /// The step it's about.
    let item: String?
    private(set) var question: MakerQuestion
    /// Codex goes on by itself after this long without an answer.
    var patience: TimeInterval?
    private let sort: Sort

    private init(request: Any, _ params: CodexJSON, _ question: MakerQuestion, _ sort: Sort) {
        (self.request, thread, item, self.question, self.sort) = (request, params.text("threadId"), params.text("itemId"), question, sort)
    }

    /// nil for a request Lanes doesn't know.
    /// - Parameters:
    ///   - changes: what the file change it's about would do.
    ///   - asker: who asks: "Codex", or "An agent" it sent off.
    static func read(_ method: String, request: Any, _ params: CodexJSON, changes: [FileChange], asker: String = "Codex") -> CodexQuestion? {
        let id = "codex-\(request)"
        switch method {
        case "item/commandExecution/requestApproval": return command(id, request, params, asker)
        case "item/fileChange/requestApproval": return change(id, request, params, changes, asker)
        case "item/permissions/requestApproval": return access(id, request, params, asker)
        case "item/tool/requestUserInput", "tool/requestUserInput": return questions(id, request, params)
        case "mcpServer/elicitation/request": return connection(id, request, params)
        default: return nil
        }
    }

    // MARK: Permissions

    private static let yes = MakerQuestion.Option(id: "accept", name: "Allow", kind: .allowOnce)
    private static let no = MakerQuestion.Option(id: "decline", name: "Don't allow", what: "Codex goes on without it", kind: .rejectOnce)
    private static let stop = MakerQuestion.Option(id: "cancel", name: "Don't allow, and stop", what: "Codex stops here and waits for you", kind: .other)

    private static func command(_ id: String, _ request: Any, _ params: CodexJSON, _ asker: String) -> CodexQuestion {
        let command = params.text("command").map(CodexSteps.plainCommand)
        let network = params.object("networkApprovalContext"), host = network?.text("host")
        var options: [MakerQuestion.Option] = [], answers: [String: [String: Any]] = [:]
        func offer(_ option: MakerQuestion.Option, _ decision: Any) {
            guard answers[option.id] == nil else { return }
            options.append(option)
            answers[option.id] = ["decision": decision]
        }
        // What this request can be answered with. Older versions don't say: then it's what all of them take.
        var offered = params.fields["availableDecisions"] as? [Any] ?? []
        if offered.isEmpty {
            offered = ["accept", "acceptForSession"]
            if let rule = params.fields["proposedExecpolicyAmendment"] as? [String], !rule.isEmpty { offered.append(["acceptWithExecpolicyAmendment": ["execpolicy_amendment": rule]]) }
            offered += params.list("proposedNetworkPolicyAmendments").map { ["applyNetworkPolicyAmendment": ["network_policy_amendment": $0.fields]] }
            offered.append("cancel")
        }
        for decision in offered {
            switch decision as? String ?? (decision as? [String: Any])?.keys.first {
            case "accept": offer(.init(id: "accept", name: "Allow", what: host == nil && params.object("additionalPermissions") == nil ? "It runs outside Codex's sandbox: it can change files anywhere and go online" : nil, kind: .allowOnce), decision)
            case "acceptForSession":
                offer(.init(id: "acceptForSession", name: "Allow for this session", what: host.map { "Doesn't ask again about \($0) in this conversation" } ?? "Doesn't ask again about this command in this conversation", kind: .allowAlways), decision)
            case "acceptWithExecpolicyAmendment":
                let rule = CodexJSON(decision as? [String: Any] ?? [:]).object("acceptWithExecpolicyAmendment")?.texts("execpolicy_amendment") ?? []
                // A rule made of the shell and all it runs is about this one command.
                let isShell = rule.count > 2 && rule[1].hasPrefix("-") && rule[0].hasSuffix("sh")
                offer(.init(id: "acceptAlways", name: isShell || rule.isEmpty ? "Always allow this command" : "Always allow “\(CodexWords.short(rule.joined(separator: " "), 60))”",
                            what: (isShell || rule.isEmpty ? "Codex" : "And whatever follows it. Codex") + " remembers this for every project, and runs it outside its sandbox", kind: .allowAlways), decision)
            case "applyNetworkPolicyAmendment":
                let rule = CodexJSON(decision as? [String: Any] ?? [:]).object("applyNetworkPolicyAmendment")?.object("network_policy_amendment"), allows = rule?.text("action") != "deny"
                let place = rule?.text("host") ?? host ?? "this address"
                offer(.init(id: allows ? "allowHost" : "denyHost", name: "\(allows ? "Always" : "Never") allow \(place)", what: "Codex remembers this for every project", kind: allows ? .allowAlways : .rejectAlways), decision)
            // Codex takes a plain no for every request, also when it lists only the one that stops it.
            case "decline", "cancel":
                offer(no, "decline")
                if decision as? String == "cancel" { offer(stop, decision) }
            default: continue
            }
        }
        offer(no, "decline")
        var question = MakerQuestion(id: id, kind: host == nil ? .command : .access, title: host == nil ? (asker == "Codex" ? "Run this command?" : "\(asker) wants to run a command. Allow it?") : "Connect to \(host!)?",
                                     reason: params.text("reason"), detail: host == nil ? command : [network?.text("protocol").map { "\($0)://\(host!)" } ?? host!, command].compactMap { $0 }.joined(separator: "\n"),
                                     folder: params.text("cwd"), options: options)
        if let more = params.object("additionalPermissions").map(wishes), !more.isEmpty { question.reason = ["It also needs to " + more.joined(separator: ", and to ") + ".", question.reason].compactMap { $0 }.joined(separator: "\n") }
        return CodexQuestion(request: request, params, question, .decision(answers))
    }

    private static func change(_ id: String, _ request: Any, _ params: CodexJSON, _ changes: [FileChange], _ asker: String) -> CodexQuestion {
        let options = [yes, .init(id: "acceptForSession", name: "Allow for this session", what: changes.count == 1 ? "Doesn't ask again about this file in this conversation" : "Doesn't ask again about these files in this conversation", kind: .allowAlways), no, stop]
        let name = changes.first.map { ($0.path as NSString).lastPathComponent }
        let title = changes.count == 1 ? "\(changes[0].isNew ? "Create" : "Change") \(name!)?" : changes.isEmpty ? "Change these files?" : "Change \(changes.count) files?"
        let root = params.text("grantRoot")
        // What it's given comes first: its own words can be as long as it likes.
        let reason = [root.map { "It wants to write anywhere in \($0) for the rest of this conversation." }, params.text("reason")].compactMap { $0 }.joined(separator: "\n").nonEmpty ?? (changes.isEmpty ? "\(asker) didn't say which files." : "")
        return CodexQuestion(request: request, params, MakerQuestion(id: id, kind: .change, title: asker == "Codex" ? title : "\(asker) wants to change files. Allow it?", reason: reason.isEmpty ? nil : reason, detail: root, changes: changes, options: options),
                             .decision(Dictionary(uniqueKeysWithValues: options.map { ($0.id, ["decision": $0.id]) })))
    }

    private static func access(_ id: String, _ request: Any, _ params: CodexJSON, _ asker: String) -> CodexQuestion {
        let wanted = params.object("permissions") ?? CodexJSON([:])
        // What Lanes can show, and nothing else.
        let given = wanted.fields.filter { ["network", "fileSystem"].contains($0.key) && !($0.value is NSNull) }
        let options: [MakerQuestion.Option] = [.init(id: "turn", name: "Allow until it's done", what: "Only for what it's working on now", kind: .allowOnce),
                                               .init(id: "session", name: "Allow for this session", what: "For the rest of this conversation", kind: .allowAlways), no]
        let wishes = wishes(wanted).map { $0.prefix(1).uppercased() + $0.dropFirst() }
        let question = MakerQuestion(id: id, kind: .access, title: "Give \(asker == "Codex" ? asker : "an agent") more access?", reason: params.text("reason"), detail: wishes.isEmpty ? nil : wishes.joined(separator: "\n"),
                                     folder: params.text("cwd"), options: options)
        return CodexQuestion(request: request, params, question, .decision(["turn": ["permissions": given, "scope": "turn"], "session": ["permissions": given, "scope": "session"],
                                                                            "decline": ["permissions": [String: Any](), "scope": "turn"]]))
    }

    /// "go online", "write in /Users/sam/other".
    private static func wishes(_ permissions: CodexJSON) -> [String] {
        var out: [String] = []
        if permissions.object("network")?.flag("enabled") == true { out.append("go online") }
        let files = permissions.object("fileSystem")
        var seen = Set<String>()
        func add(_ verb: String, _ place: String) { if seen.insert(verb + place).inserted { out.append("\(verb) \(place)") } }
        for path in files?.texts("write") ?? [] { add("write in", path) }
        for path in files?.texts("read") ?? [] { add("read", path) }
        for entry in files?.list("entries") ?? [] {
            let path = entry.object("path"), special = path?.object("value")
            let place = path?.text("path") ?? path?.text("pattern") ?? (special?.text("kind") == "root" ? "the whole Mac" : special?.text("path") ?? special?.text("kind")?.replacingOccurrences(of: "_", with: " ") ?? "a folder")
            switch entry.text("access") {
            case "write": add("write in", place)
            case "read": add("read", place)
            case "deny": continue
            default: add("use", place)
            }
        }
        return out
    }

    // MARK: Questions in words

    private static func questions(_ id: String, _ request: Any, _ params: CodexJSON) -> CodexQuestion {
        let asked = params.list("questions")
        let parts = asked.enumerated().map { index, one in
            let options = one.list("options").compactMap { option in option.text("label").map { MakerQuestion.Option(id: $0, name: $0, what: option.text("description").flatMap { $0.isEmpty ? nil : $0 }, kind: .other) } }
            return MakerQuestion.Part(id: one.text("id") ?? "\(index)", title: one.text("header") ?? "", text: one.text("question") ?? "", options: options,
                                      takesWords: options.isEmpty || one.flag("isOther") == true, secret: one.flag("isSecret") == true)
        }
        var made = CodexQuestion(request: request, params, MakerQuestion(id: id, kind: .choice, title: parts.count == 1 ? "Codex has a question" : "Codex has \(parts.count) questions", parts: parts), .questions(asked))
        made.patience = params.number("autoResolutionMs").map { min($0 / 1000, 86_400) }
        return made
    }

    /// Something a connection (an MCP server) wants: leave to use one of its tools, a form filled in, a page opened.
    private static func connection(_ id: String, _ request: Any, _ params: CodexJSON) -> CodexQuestion? {
        let server = params.text("serverName") ?? "A connection", message = params.text("message") ?? "", meta = params.object("_meta")
        func reply(_ action: String, _ content: Any = NSNull(), _ meta: Any = NSNull()) -> [String: Any] { ["action": action, "content": content, "_meta": meta] }
        let empty = [String: Any]()
        if params.text("mode") == "url" {
            guard let address = params.text("url") else { return nil }
            let options: [MakerQuestion.Option] = [.init(id: "accept", name: "I've opened it", what: "Open the page first, then carry on", kind: .allowOnce), .init(id: "decline", name: "Don't open it", kind: .rejectOnce)]
            return CodexQuestion(request: request, params, MakerQuestion(id: id, kind: .access, title: "\(server) asks you to open a page", reason: message, detail: address, options: options),
                                 .decision(["accept": reply("accept"), "decline": reply("decline")]))
        }
        guard params.text("mode") ?? "form" == "form" else { return nil }
        let schema = params.object("requestedSchema"), fields = schema?.object("properties")?.fields ?? [:]
        if fields.isEmpty {
            // Leave to use a tool, or a plain yes or no.
            let isTool = meta?.text("codex_approval_kind") == "mcp_tool_call"
            let keeps = Set((meta?.texts("persist") ?? []) + [meta?.text("persist")].compactMap { $0 })
            var options = [yes], answers = ["accept": reply("accept", empty), "decline": reply("decline"), "cancel": reply("cancel")]
            if keeps.contains("session") {
                options.append(.init(id: "session", name: "Allow for this session", what: "Doesn't ask again about this tool in this conversation", kind: .allowAlways))
                answers["session"] = reply("accept", empty, ["persist": "session"])
            }
            if keeps.contains("always") {
                options.append(.init(id: "always", name: "Always allow", what: "Codex remembers this for every project", kind: .allowAlways))
                answers["always"] = reply("accept", empty, ["persist": "always"])
            }
            options += [no, stop]
            let given = (meta?.list("tool_params_display") ?? []).compactMap { one in (one.text("display_name") ?? one.text("name")).map { "\($0): \(CodexJSON.plain(one.fields["value"] ?? ""))" } }
            let detail = given.isEmpty ? meta?.object("tool_params")?.lines : given.joined(separator: "\n")
            let tool = message.firstMatch(of: #/run tool "([^"]+)"/#).map { "Use “\($0.1)” from \(server.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " "))?" } ?? message
            if isTool, server == LeadTools.server, let name = message.firstMatch(of: #/run tool "([^"]+)"/#) {
                let asked = LeadTools.question(String(name.1), meta?.object("tool_params")?.fields ?? [:])
                return CodexQuestion(request: request, params, MakerQuestion(id: id, kind: .access, title: asked.title, reason: asked.reason, detail: asked.detail, options: options), .decision(answers))
            }
            let question = MakerQuestion(id: id, kind: .access, title: isTool ? tool : "\(server) is asking",
                                         reason: isTool ? meta?.text("tool_description") : message, detail: detail.flatMap { $0.isEmpty ? nil : ToolWords.cut($0, 8_000) }, options: options)
            return CodexQuestion(request: request, params, question, .decision(answers))
        }
        let required = Set(schema?.texts("required") ?? []), read = fields.compactMapValues { ($0 as? [String: Any]).map(CodexJSON.init) }
        // What's needed first; then as they're called, since their order is lost on the way.
        let parts = read.sorted { (required.contains($0.key) ? 0 : 1, $0.key) < (required.contains($1.key) ? 0 : 1, $1.key) }.map { part($0.key, $0.value, required: required.contains($0.key)) }
        return CodexQuestion(request: request, params, MakerQuestion(id: id, kind: .choice, title: "\(server) has a question", reason: message, parts: parts), .form(read, required: required))
    }

    private static func part(_ key: String, _ field: CodexJSON, required: Bool) -> MakerQuestion.Part {
        let items = field.object("items"), several = field.text("type") == "array"
        func named(_ field: CodexJSON?) -> [MakerQuestion.Option] {
            let titled = (field?.list("oneOf") ?? []) + (field?.list("anyOf") ?? [])
            if !titled.isEmpty { return titled.compactMap { one in one.text("const").map { .init(id: $0, name: one.text("title") ?? $0, kind: .other) } } }
            let names = field?.texts("enumNames") ?? []
            return (field?.texts("enum") ?? []).enumerated().map { .init(id: $1, name: names.indices.contains($0) ? names[$0] : $1, kind: .other) }
        }
        let options = field.text("type") == "boolean" ? [MakerQuestion.Option(id: "true", name: "Yes", kind: .other), .init(id: "false", name: "No", kind: .other)] : named(several ? items : field)
        let about = [field.text("description"), required ? nil : "You can leave this empty."].compactMap { $0 }.joined(separator: " ")
        let title = field.text("title") ?? key.replacingOccurrences(of: "_", with: " ")
        return .init(id: key, title: title, text: about.isEmpty ? title : about, options: options, several: several, takesWords: options.isEmpty)
    }

    // MARK: Answers

    func reply(to answer: MakerAnswer) -> Reply {
        switch sort {
        case .decision(let answers):
            let picked: String? = switch answer {
            case .option(let id): id
            case .parts(let parts): parts.values.first?.first
            case .cancel: nil
            }
            // Dismissed, or something that wasn't offered: no is the safe one.
            return .result(picked.flatMap { answers[$0] } ?? answers["decline"] ?? [:])
        case .questions(let asked):
            let given = parts(answer)
            var out: [String: Any] = [:]
            for (index, one) in asked.enumerated() {
                let id = one.text("id") ?? "\(index)", labels = Set(one.list("options").compactMap { $0.text("label") })
                // Written instead of picked: marked as a note, as Codex's own screen does.
                if let words = given[id]?.filter({ !$0.isEmpty }), !words.isEmpty { out[id] = ["answers": words.map { labels.isEmpty || labels.contains($0) ? $0 : "user_note: \($0)" }] }
            }
            return .result(["answers": out])
        case .form(let fields, let required):
            guard answer != .cancel else { return .result(["action": "decline", "content": NSNull(), "_meta": NSNull()]) }
            let given = parts(answer)
            var out: [String: Any] = [:]
            for (key, field) in fields.sorted(by: { $0.key < $1.key }) {
                let words = (given[key] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }, title = field.text("title") ?? key
                guard let first = words.first else {
                    if required.contains(key) { return .again("“\(title)” needs an answer.") }
                    continue
                }
                switch field.text("type") {
                case "boolean": out[key] = ["true", "yes"].contains(first.lowercased())
                case "integer":
                    guard let number = Int(first) else { return .again("“\(title)” has to be a whole number.") }
                    out[key] = number
                // "nan" and "1e999" are numbers to Swift, but not to JSON.
                case "number":
                    guard let number = Double(first) ?? Double(first.replacingOccurrences(of: ",", with: ".")), number.isFinite else { return .again("“\(title)” has to be a number.") }
                    out[key] = number
                case "array": out[key] = words
                default: out[key] = first
                }
            }
            return .result(["action": "accept", "content": out, "_meta": NSNull()])
        }
    }

    /// One answer to the only question counts as that part's.
    private func parts(_ answer: MakerAnswer) -> [String: [String]] {
        let given: [String: [String]] = switch answer {
        case .parts(let parts): parts
        case .option(let id): question.parts.first.map { [$0.id: [id]] } ?? [:]
        case .cancel: [:]
        }
        // An option can come back by its name.
        return Dictionary(uniqueKeysWithValues: question.parts.compactMap { part in
            given[part.id].map { words in (part.id, words.map { word in part.options.contains { $0.id == word } ? word : part.options.first { $0.name == word }?.id ?? word }) }
        })
    }

    /// The same question, saying what's missing.
    mutating func ask(again words: String) -> MakerQuestion {
        question.reason = words
        return question
    }

    /// What was asked and what the person said, for the chat. nil for a permission: the step it was about shows that.
    func record(_ answer: MakerAnswer) -> ToolCall? {
        guard !question.parts.isEmpty else { return nil }
        let given = parts(answer)
        var call = ToolCall(kind: .question, title: question.title, detail: "")
        call.state = .done
        call.questions = question.parts.map { part in
            let words = (given[part.id] ?? []).map { word in part.options.first { $0.id == word }?.name ?? word }.filter { !$0.isEmpty }
            return .init(text: part.text, options: part.options.map(\.name), answer: words.isEmpty ? nil : part.secret ? "Hidden" : words.joined(separator: ", "))
        }
        return call
    }
}
