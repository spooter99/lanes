import AppKit
import QuartzCore
import LanesCore

/// How light Lanes is, seen from inside (scripts/demo/light.sh; from outside there's scripts/demo/cost.py). What it
/// finds goes into `pulse.txt`, beside the action file, a line for each:
///
///   pulse on=1 | pulse on=0 [name=Four at work]   how long the window made a click wait, meanwhile
///   timed session=x1 | timed page=projects        how long until that shows
///   models session=x1 times=10                    the model list, opened and closed again (`models` alone: once)
///   rest                                        lets go of what nobody looks at, as ten quiet minutes do
///   churn [times=50] [agents=codex,claude] folder=/path   conversations opened, answered and closed, one after another
///                                               (they stay in the list: forgetting one would put its file in the real Trash)
@MainActor
enum DebugPulse {
    private static var beat: DispatchSourceTimer?
    private static let waits = Waits()

    /// Milliseconds from asking the main thread for something until it got to it.
    private final class Waits: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Double] = []
        func add(_ wait: Double) { lock.withLock { all.append(wait) } }
        func take() -> [Double] { lock.withLock { defer { all = [] }; return all } }
    }

    /// False when the action isn't one of these.
    static func run(_ verb: String, _ args: [String: String], id: UUID?, model: AppModel, file: String?) -> Bool {
        guard ["pulse", "timed", "churn", "rest"].contains(verb) || (verb == "models" && args["times"] != nil) else { return false }
        guard let folder = file.map({ URL(fileURLWithPath: $0).deletingLastPathComponent() }) else { return true }
        func write(_ line: String) {
            let log = folder.appendingPathComponent("pulse.txt"), old = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
            try? (old + line + "\n").write(to: log, atomically: true, encoding: .utf8)
        }
        switch verb {
        case "pulse":
            beat?.cancel()
            beat = nil
            let seen = waits.take().sorted()
            if args["on"] == "1" { begin() } else if !seen.isEmpty {
                write(String(format: "%@: a click waited %.0f ms at worst, %.1f ms in 99 of 100, over 50 ms %d times of %d", args["name"] ?? "Meanwhile", seen.last!, seen[seen.count * 99 / 100], seen.filter { $0 > 50 }.count, seen.count))
            }
        case "rest":
            for chat in model.chats.values { chat.rest(after: 0) }
            model.crew.rest(after: 0) { model.chats[$0]?.loaded == true }
        case "timed": Task { await timed(args, id, model, write) }
        case "models":
            guard let id else { return true }
            Task {
                let chat = model.chat(id), times = Int(args["times"] ?? "") ?? 10
                var opening = 0.0
                for _ in 0..<times {
                    let windows = NSApp.windows.filter(\.isVisible).count, start = CACurrentMediaTime()
                    chat.choosing = true
                    while NSApp.windows.filter(\.isVisible).count == windows, CACurrentMediaTime() - start < 3 { try? await Task.sleep(nanoseconds: 2_000_000) }
                    settle()
                    opening += CACurrentMediaTime() - start
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    chat.choosing = false
                    try? await Task.sleep(nanoseconds: 400_000_000)
                }
                write(String(format: "The model list: %.0f ms to open, %d times", opening / Double(times) * 1_000, times))
            }
        default: Task { await churn(args, model, write) }
        }
        return true
    }

    private static func begin() {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: .milliseconds(20))
        timer.setEventHandler { [waits] in
            let asked = CACurrentMediaTime()
            DispatchQueue.main.async { waits.add((CACurrentMediaTime() - asked) * 1_000) }
        }
        timer.resume()
        beat = timer
    }

    /// Lays out and draws whatever is due, now.
    private static func settle() {
        for window in NSApp.windows where window.isVisible {
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
        CATransaction.flush()
    }

    private static func timed(_ args: [String: String], _ id: UUID?, _ model: AppModel, _ write: (String) -> Void) async {
        let start = CACurrentMediaTime(), what = args["session"] ?? args["page"] ?? ""
        if let id {
            let chat = model.chat(id)
            model.show(id)
            while !chat.loaded, CACurrentMediaTime() - start < 30 { await Task.yield(); try? await Task.sleep(nanoseconds: 1_000_000) }
        } else {
            switch args["page"] {
            case "projects": model.openPage(.projects)
            case "settings": model.openSettings(nil)
            default: model.openNewSession()
            }
        }
        let read = CACurrentMediaTime() - start
        await Task.yield()
        settle()
        write(String(format: "Opening %@: %.0f ms, %.0f of them until it was read", what, (CACurrentMediaTime() - start) * 1_000, read * 1_000))
    }

    /// What piles up shows after many of them: programs, threads, files, memory.
    private static func churn(_ args: [String: String], _ model: AppModel, _ write: (String) -> Void) async {
        let makers = (args["agents"] ?? "codex,grok,google,claude").split(separator: ",").compactMap { Maker(rawValue: String($0)) }, times = Int(args["times"] ?? "") ?? 50
        guard !makers.isEmpty, let folder = args["folder"].map({ URL(fileURLWithPath: $0, isDirectory: true) }), let account = model.accounts.first?.id else { return }
        func wait(_ seconds: Double, _ done: () -> Bool) async -> Bool {
            let end = CACurrentMediaTime() + seconds
            while !done() { if CACurrentMediaTime() > end { return false }; try? await Task.sleep(nanoseconds: 20_000_000) }
            return true
        }
        let start = Date()
        var answered = 0, closed = 0
        for n in 0..<times {
            let maker = makers[n % makers.count], text = args["text"] ?? "Hello, number \(n)"
            let id = maker == .claude ? model.startSession(accountId: account, folder: folder, name: nil, remoteControl: false, message: text)?.id : model.startMaker(maker, folder: folder, message: text)?.id
            guard let id else { continue }
            func answers() -> Int { model.chats[id]?.entries.filter { if case .message(let item) = $0, case .text = item.body { return true } else { return false } }.count ?? 0 }
            if await wait(20, { answers() > 0 && model.isQuiet(id) }) { answered += 1 }
            model.stop(id)
            if await wait(12, { !model.isRunning(id) }) { closed += 1 }
        }
        write(String(format: "%d conversations: %d answered, %d closed, %.0f s", times, answered, closed, Date().timeIntervalSince(start)))
    }
}
