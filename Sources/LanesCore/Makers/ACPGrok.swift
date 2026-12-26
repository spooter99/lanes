import Foundation

/// What Grok says beyond the protocol, under names of its own (`_x.ai/…`): its helpers, what it left in the
/// background, and when it's done with something it began by itself. Without these a chat still works.
extension ACPTranslator {
    mutating func heardFromGrok(_ method: String, _ params: ACPObject, _ now: Date) -> [MakerEvent]? {
        let update = params.object("update") ?? params, isOwn = (params.text("sessionId") ?? conversation) == conversation
        switch method {
        case "_x.ai/session_notification", "_x.ai/session/update", "_x.ai/task_backgrounded", "_x.ai/task_completed": break
        default: return nil
        }
        switch update.text("sessionUpdate") {
        case "subagent_spawned" where isOwn:
            guard let child = update.text("child_session_id") else { return [] }
            return helperBegan(child, for: update.text("description") ?? "a side task", sort: update.text("subagent_type").flatMap { $0 == "general-purpose" ? nil : $0 }, now)
        case "subagent_finished":
            guard let child = update.text("child_session_id") else { return [] }
            let spent = Spent(seconds: update.whole("duration_ms").map { max(1, $0 / 1000) }, tokens: update.whole("tokens_used"), steps: update.whole("tool_calls"))
            return helperEnded(child, answer: update.text("output"), failed: update.text("status") != "completed", spent: spent, now)
        case "task_completed":
            guard let task = update.object("task_snapshot"), let id = task.text("task_id") else { return [] }
            return finished(id, output: task.text("output"), failed: (task.whole("exit_code") ?? 0) != 0 || task.text("signal") != nil)
        // It's settled without the person: nothing waits for an answer.
        case "interaction_resolved":
            guard let id = update.text("tool_call_id") else { return [] }
            return gaveUp { $0.about == id }
        // The end of a turn nobody asked for. Those of messages end with their answers.
        case "turn_completed" where isOwn && byItself: return ended(["stopReason": update.text("stop_reason") ?? "end_turn"], now)
        case "auto_compact_started" where isOwn: return compaction("in_progress", id: nil, problem: nil, now)
        case "auto_compact_completed" where isOwn: return compaction("completed", id: nil, problem: nil, now)
        case "retry_state" where isOwn && update.text("type") == "retrying":
            return waits(update.text("error_type") == "rate_limited" ? "Too many requests just now. It tries again by itself" : "It couldn't get through. It tries again by itself")
        // Why a turn of its own ended badly. The answer to a message says that itself.
        case "retry_state" where isOwn && byItself: trouble = update.text(["reason", "message"]); return []
        default: return []
        }
    }
}
