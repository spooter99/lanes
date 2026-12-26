import Foundation

/// Something an agent waits for the person to decide, and how the answer is told.
struct ACPAsked {
    enum Kind {
        case permission(options: [ACPObject])
        /// A form (the protocol's "elicitation"), and the field its answer says yes or no in.
        case form(ACPObject, answersIn: String)
        // Grok's own.
        case choices([ACPObject])
        case plan(String?)
        case trust
    }

    let request: Any
    let kind: Kind
    /// The step in the chat it's about, and the tool call's own id: a helper's isn't in the chat.
    let step: String?
    let about: String?
    /// The session of the helper that asks, when it's one.
    let asker: String?
    let question: MakerQuestion

    var isPermission: Bool { if case .permission = kind { return true } else { return false } }

    /// nil for a question Lanes doesn't know.
    init?(_ method: String, _ params: ACPObject, request: Any, id: String, step: String?, call: ToolCall?, others: [FileChange] = [], steps: ACPSteps, helper: String?, asker: String? = nil) {
        (self.request, self.step, self.asker) = (request, step, asker)
        about = params.object("toolCall")?.text("toolCallId") ?? params.text("toolCallId")
        let maker = steps.dialect.maker.name
        switch method {
        case "session/request_permission":
            let options = params.objects("options")
            kind = .permission(options: options)
            if let one = Self.step(params, steps), let used = steps.used(one), used.server == LeadTools.server {
                let asked = LeadTools.question(used.tool, steps.given(one))
                question = MakerQuestion(id: id, kind: .access, title: asked.title, reason: asked.reason, detail: asked.detail, options: options.compactMap(Self.option))
            } else {
                let told = Self.call(params, steps)
                question = Self.permission(id, params, options, call ?? told.call, others: call == nil ? told.others : others, helper: helper, steps.folder)
            }
        case "elicitation/create" where params.text("mode") == "form":
            guard let schema = params.object("requestedSchema") else { return nil }
            kind = .form(schema, answersIn: "action")
            question = Self.form(id, schema, params, from: maker)
        // Grok's name for a form that one of its connections asks for.
        case "_x.ai/mcp/elicit" where params.text("mode") ?? "form" == "form":
            guard let schema = params.object("requestedSchema") else { return nil }
            kind = .form(schema, answersIn: "outcome")
            question = Self.form(id, schema, params, from: params.text("serverName")?.nonEmpty ?? maker)
        case "_x.ai/ask_user_question":
            let asked = params.objects("questions")
            kind = .choices(asked)
            question = MakerQuestion(id: id, kind: .choice, title: "\(maker) has \(asked.count == 1 ? "a question" : "questions")", parts: asked.enumerated().map { index, one in
                .init(id: "\(index)", text: one.text("question") ?? "", options: one.objects("options").compactMap { option in
                    option.text("label").map { .init(id: $0, name: $0, what: option.text("description"), kind: .other) }
                }, several: one.flag("multiSelect"), takesWords: true)
            })
        case "_x.ai/exit_plan_mode":
            kind = .plan(params.text("planContent")?.nonEmpty)
            question = MakerQuestion(id: id, kind: .choice, title: "\(maker) has a plan", parts: [
                .init(id: "plan", text: "Go ahead with it?", options: [.init(id: "go", name: "Go ahead", kind: .allowOnce), .init(id: "wait", name: "Keep planning", kind: .rejectOnce)], takesWords: true),
            ])
        case "_x.ai/folder_trust/request":
            kind = .trust
            question = MakerQuestion(
                id: id, kind: .access, title: "Trust this folder?",
                reason: "\(maker) follows a project's own instructions (AGENTS.md, CLAUDE.md), and uses the connections and hooks it sets up, only once you trust it. It remembers that.",
                detail: params.text(["workspace", "cwd"]), options: [.init(id: "trust", name: "Trust it", kind: .allowAlways), .init(id: "no", name: "Not now", kind: .rejectOnce)])
        default: return nil
        }
    }

    // MARK: Permissions

    /// One that's asked about before it was told.
    private static func call(_ params: ACPObject, _ steps: ACPSteps) -> (call: ToolCall, others: [FileChange]) { steps.call(step(params, steps) ?? ACPStep(item: "", began: Date())) }

    static func step(_ params: ACPObject, _ steps: ACPSteps) -> ACPStep? {
        guard let call = params.object("toolCall") else { return nil }
        var step = ACPStep(item: "", began: Date())
        step.take(call, steps.dialect)
        return step
    }

    private static func permission(_ id: String, _ params: ACPObject, _ options: [ACPObject], _ call: ToolCall, others: [FileChange], helper: String?, _ folder: String) -> MakerQuestion {
        let file = call.path.map { ($0 as NSString).lastPathComponent }, input = params.object("toolCall")?.object("rawInput") ?? [:]
        /// Its few words, and what's behind them.
        func whole(_ words: String) -> String { words + (call.detail.isEmpty || call.detail == words ? "" : "\n" + call.detail) }
        let changes = (call.change.map { [$0] } ?? []) + others
        let (kind, title, detail): (MakerQuestion.Kind, String, String?) = switch call.kind {
        case .command: (.command, "Run this command?", call.detail)
        case .edit where changes.count > 1, .write where changes.count > 1: (.change, "Change \(changes.count) files?", nil)
        case .edit: (.change, "Change \(file ?? "a file")?", nil)
        case .write: (.change, "Create \(file ?? "a file")?", nil)
        case .read: (.access, "Read \(file ?? "a file")?", call.path)
        case .web: (.access, "Go to this page?", call.detail)
        case .search: (.access, "Look here?", call.detail)
        case .helper: (.access, "Start an agent for this?", whole(call.words))
        case .other where call.server != nil: (.access, "Use \(call.server!)?", whole(call.words))
        default: (.access, "Allow this?", whole(call.title))
        }
        // Its own few words about it; those of a file's change are in the change.
        let why = kind == .command ? input.text(["description", "toolSummary"]) : nil
        return MakerQuestion(id: id, kind: kind, title: title, reason: [why, helper.map { "For the agent it started: \($0)" }].compactMap { $0?.nonEmpty }.joined(separator: "\n").nonEmpty, detail: detail?.nonEmpty,
                             folder: kind == .command ? folder : nil, changes: changes, options: options.compactMap(option))
    }

    private static func option(_ option: ACPObject) -> MakerQuestion.Option? {
        guard let id = option.text("optionId") else { return nil }
        let name = option.text("name")?.nonEmpty ?? id
        let kind: MakerQuestion.Option.Kind = switch option.text("kind") {
        case "allow_once": .allowOnce
        case "allow_always": .allowAlways
        case "reject_once": .rejectOnce
        case "reject_always": .rejectAlways
        default: .other
        }
        return .init(id: id, name: name.prefix(1).uppercased() + name.dropFirst(), kind: kind)
    }

    // MARK: Forms

    private static func form(_ id: String, _ schema: ACPObject, _ params: ACPObject, from name: String) -> MakerQuestion {
        let message = params.text("message")?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? "", parts = parts(schema, message: message)
        // What it's about, unless the questions say that themselves.
        let isSaid = message.isEmpty || parts.contains { $0.text == message } || message.range(of: #"^The agent has (a|\d+) questions?\.?$"#, options: .regularExpression) != nil
        return MakerQuestion(id: id, kind: .choice, title: "\(name) has a question", reason: isSaid ? nil : message, parts: parts)
    }

    /// The fields of a form, in order. One that only takes "something else" for another belongs to it.
    private static func parts(_ schema: ACPObject, message: String) -> [MakerQuestion.Part] {
        let fields = schema.object("properties") ?? [:]
        // Nothing to fill in: it only wants to hear yes.
        guard !fields.isEmpty else { return [.init(id: "", text: message.nonEmpty ?? "Go ahead?", options: [.init(id: "yes", name: "Yes", kind: .other), .init(id: "no", name: "No", kind: .other)])] }
        let names = fields.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        return names.compactMap { name in
            guard let field = fields[name] as? ACPObject, companion(of: name, in: fields) == nil else { return nil }
            let several = field.text("type") == "array", source = several ? field.object("items") ?? [:] : field
            var options = (source.objects("oneOf") + source.objects("anyOf")).compactMap { one in one.text("const").map { MakerQuestion.Option(id: $0, name: one.text("title") ?? $0, what: one.text("description"), kind: .other) } }
            if options.isEmpty { options = (source["enum"] as? [String] ?? []).map { .init(id: $0, name: $0, kind: .other) } }
            if field.text("type") == "boolean" { options = [.init(id: "true", name: "Yes", kind: .other), .init(id: "false", name: "No", kind: .other)] }
            let text = field.text(["title", "description"]) ?? message.nonEmpty ?? name
            return .init(id: name, title: names.count == 1 || text == message ? "" : field.text("title") == nil ? "" : field.text("description") ?? "", text: text, options: options, several: several, takesWords: options.isEmpty || fields[name + "_other"] != nil)
        }
    }

    private static func companion(of name: String, in fields: ACPObject) -> String? {
        name.hasSuffix("_other") && fields[String(name.dropLast(6))] != nil ? String(name.dropLast(6)) : nil
    }

    // MARK: Answers

    var dismissed: ACPObject {
        switch kind {
        case .permission: ["outcome": ["outcome": "cancelled"]]
        case .form(_, let field): [field: "cancel"]
        case .choices, .plan, .trust: ["outcome": "cancelled"]
        }
    }

    /// The agent's own no, or none at all.
    var refused: ACPObject {
        guard case .permission(let options) = kind, let no = options.first(where: { $0.text("kind") == "reject_once" }) ?? options.first(where: { $0.text("kind") == "reject_always" }) else { return dismissed }
        return ["outcome": ["outcome": "selected", "optionId": no.text("optionId") ?? ""]]
    }

    /// A yes for this one time, where a yes was asked for.
    var allowed: ACPObject? {
        guard case .permission(let options) = kind, let yes = options.first(where: { $0.text("kind") == "allow_once" })?.text("optionId") else { return nil }
        return ["outcome": ["outcome": "selected", "optionId": yes]]
    }

    func saysNo(_ answer: MakerAnswer) -> Bool {
        switch answer {
        case .cancel: return true
        case .option(let id): return question.options.first { $0.id == id }.map { [.rejectOnce, .rejectAlways].contains($0.kind) } ?? true
        case .parts: return false
        }
    }

    func result(_ answer: MakerAnswer) -> ACPObject {
        switch (kind, answer) {
        case (.permission, .option(let id)) where question.options.contains { $0.id == id }: return ["outcome": ["outcome": "selected", "optionId": id]]
        case (.permission, .cancel): return refused
        case (.trust, .option("trust")): return ["outcome": "trust"]
        case (.form(let schema, let field), .parts(let parts)):
            if question.parts[0].id.isEmpty, Self.split(parts[""] ?? [], question.parts[0].options).picked != ["yes"] { return [field: "decline"] }
            return [field: "accept", "content": content(schema, parts)]
        case (.choices(let asked), .parts(let parts)):
            var answers: ACPObject = [:]
            for (index, one) in asked.enumerated() { if let text = one.text("question"), let said = parts["\(index)"], !said.isEmpty { answers[text] = said } }
            return answers.isEmpty ? dismissed : ["outcome": "accepted", "answers": answers]
        case (.plan, .parts(let parts)):
            let (picked, words) = Self.split(parts["plan"] ?? [], question.parts[0].options)
            if let words { return ["outcome": "rejected", "feedback": words] }
            return ["outcome": picked.contains("go") ? "approved" : "cancelled"]
        default: return dismissed
        }
    }

    /// The options among an answer, and what was written beside them.
    private static func split(_ answer: [String], _ options: [MakerQuestion.Option]) -> (picked: [String], words: String?) {
        var picked: [String] = [], words: [String] = []
        // By its name first, as the person saw it: an id can be another one's name ("1" for "2").
        for one in answer { if let option = options.first(where: { $0.name == one }) ?? options.first(where: { $0.id == one }) { picked.append(option.id) } else if !one.isEmpty { words.append(one) } }
        return (picked, words.joined(separator: "\n").nonEmpty)
    }

    private func content(_ schema: ACPObject, _ parts: [String: [String]]) -> ACPObject {
        let fields = schema.object("properties") ?? [:]
        var out: ACPObject = [:]
        for part in question.parts {
            guard let field = fields[part.id] as? ACPObject, let answer = parts[part.id] else { continue }
            let (picked, words) = Self.split(answer, part.options)
            if let words, !part.options.isEmpty { out[part.id + "_other"] = words }
            switch field.text("type") {
            case "array": out[part.id] = picked
            case "boolean": if let one = picked.first { out[part.id] = one == "true" }
            case "integer": out[part.id] = words.flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            case "number": out[part.id] = words.flatMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            default: out[part.id] = part.options.isEmpty ? words : picked.first
            }
        }
        return out
    }

    func reply(_ result: ACPObject) -> ACPObject { ["jsonrpc": "2.0", "id": request, "result": result] }
}

/// What went wrong, in plain words: agents pass on what their maker's servers said.
enum ACPProblem {
    static func isSignedOut(_ error: ACPObject) -> Bool { error.whole("code") == -32000 || (error["data"] as? ACPObject)?.whole("http_status") == 401 }

    /// The same in an error told as a reply: "Error 401, Message: …, Status: UNAUTHENTICATED".
    static func isSignedOut(_ said: String) -> Bool { said.contains(#/\bError 401\b|\bUNAUTHENTICATED\b|^Unauthorized \(401\)/#) }

    static func end(_ error: ACPObject, maker: Maker, now: Date) -> MakerTurnEnd {
        let data = error["data"] as? ACPObject
        let said = data?.text("message") ?? data?.text("detail") ?? error["data"] as? String ?? error.text("message") ?? ""
        return end(said, maker: maker, now: now, limit: error.whole("code") == -32003 || [402, 429].contains(data?.whole("http_status") ?? 0))
    }

    static func end(_ said: String, maker: Maker, now: Date, limit: Bool = false) -> MakerTurnEnd {
        let words = plain(said)
        guard limit || said.range(of: limits, options: .regularExpression) != nil else { return .failed(words.nonEmpty ?? "\(maker.program) ran into a problem and stopped.") }
        return .limit(words.nonEmpty ?? "You've reached the limit of your \(maker.company) plan for now.", resetsAt: wait(said).map { now.addingTimeInterval($0) })
    }

    private static let limits = #"(?i)usage.limit|rate.?limit|quota|RESOURCE_EXHAUSTED|out of credits|insufficient_credits|usage_pool_exhausted|limit (is |has been )?reached|reached your .{0,40}limit|\b(402|429)\b"#

    /// Without what's meant for programmers around it.
    static func plain(_ said: String) -> String {
        var text = said.trimmingCharacters(in: .whitespacesAndNewlines)
        if let match = text.firstMatch(of: #/Message: ([\s\S]+?),? Status: /#) { text = String(match.1) }
        for opening in [#"^⚠ agent executor error: "#, #"^API error \(status [^)]*\): "#, #"^[a-z]+(_[a-z]+)+: "#, #"^Unauthorized \(401\) from \S+: "#] {
            text = text.replacingOccurrences(of: opening, with: "", options: .regularExpression)
        }
        text = String(text.components(separatedBy: "\n\n")[0].prefix(600)).trimmingCharacters(in: CharacterSet(charactersIn: " ,\n"))
        return text.isEmpty || text == "Internal error" ? "" : text.prefix(1).uppercased() + text.dropFirst()
    }

    /// "retry in 3h12m", "retryDelay:11520s", "resets in 45 minutes".
    static func wait(_ said: String) -> TimeInterval? {
        guard let match = said.firstMatch(of: #/(?i)(?:retryDelay:|(?:retry|resets?|again)[a-z ]* (?:in|after) )((?:\d+(?:\.\d+)? ?(?:hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s|days?|d)[ ,]*(?:and )?)+)/#) else { return nil }
        let seconds = String(match.1).matches(of: #/(?i)(\d+(?:\.\d+)?) ?(d|h|m|s)/#).reduce(0.0) { sum, part in
            sum + (Double(part.1) ?? 0) * (["d": 86_400, "h": 3_600, "m": 60, "s": 1][part.2.lowercased()] ?? 0)
        }
        return seconds > 0 ? seconds : nil
    }
}
