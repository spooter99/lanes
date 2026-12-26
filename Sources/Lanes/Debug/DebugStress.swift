import AppKit
import SwiftUI
import LanesCore

/// `stress seconds=50 [seed=1] [every=40] [only=size,panes]`: does what a hurried person does, all at once and many times a
/// second, while replies are being written: the window and the sidebar change size, panels, panes,
/// Settings and ⌘K come and go, the text grows and shrinks, chats turn into terminals and back, and everything
/// there is to do with agents (StressAgents.swift). It looks for the crashes that need such timing (macOS ends an app
/// whose layout never settles), and for words that got lost. `scripts/demo/stress.sh` runs it.
@MainActor
enum DebugStress {
    private static var timer: Timer?
    private static var random = Seeded(state: 1)

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (state ^ (state >> 33)) &* 0xff51afd7ed558ccd
        }
    }

    static func run(_ args: [String: String], model: AppModel, log file: String?) {
        timer?.invalidate()
        random = Seeded(state: UInt64(args["seed"] ?? "") ?? 1)
        let end = Date().addingTimeInterval(Double(args["seconds"] ?? "") ?? 50), started = Date()
        var kinds = args["only"].map { Set($0.split(separator: ",").map(String.init)) }
        if kinds?.remove("agents") != nil { kinds?.formUnion(StressAgents.odds.map(\.key)) }
        let folder = file.map { URL(fileURLWithPath: $0).deletingLastPathComponent() }
        StressAgents.begin(in: folder)
        var steps = 0, slowest = 0.0, last = CACurrentMediaTime()
        timer = Timer.scheduledTimer(withTimeInterval: (Double(args["every"] ?? "") ?? 40) / 1_000, repeats: true) { timer in
            MainActor.assumeIsolated {
                let now = CACurrentMediaTime()
                slowest = max(slowest, now - last)
                last = now
                step(steps, model, kinds)
                steps += 1
                guard Date() > end else { return }
                timer.invalidate()
                calm(model)
                let text = String(format: "%d steps in %.0f s, longest wait between two %.0f ms", steps, Date().timeIntervalSince(started), slowest * 1_000)
                Task { [folder] in
                    let words = await StressAgents.finish(model)
                    if let folder { try? "\(text)\n\(words)\n".write(to: folder.appendingPathComponent("stress.txt"), atomically: true, encoding: .utf8) }
                }
            }
        }
    }

    /// Everything as it was, so the end can be looked at.
    private static func calm(_ model: AppModel) {
        model.settingsPart = nil
        model.showPalette = false
        model.sidebarShown = true
        model.filledPane = nil
        model.zoom(by: nil)
        for chat in model.chats.values { chat.panel = nil; chat.finding = nil }
    }

    private static func step(_ count: Int, _ model: AppModel, _ kinds: Set<String>?) {
        func may(_ kind: String, _ odds: Int) -> Bool { kinds?.contains(kind) != false && Int.random(in: 0..<odds, using: &random) == 0 }
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) else { return }
        for (kind, odds) in StressAgents.odds where may(kind, odds) { StressAgents.step(kind, model, &random) }
        // A drag of the window's corner never stops.
        if kinds?.contains("size") != false {
            let turn = Double(count) / 14
            window.setContentSize(NSSize(width: 1_050 + 420 * sin(turn), height: 700 + 180 * cos(turn * 0.7)))
        }
        // The green button, or a tiling shortcut: macOS moves the edges itself, frame by frame.
        if may("zoom", 40) {
            var frame = window.frame
            frame.size = NSSize(width: Double.random(in: 740...1_600, using: &random), height: Double.random(in: 480...1_000, using: &random))
            window.setFrame(frame, display: true, animate: true)
        }
        if may("sidebar", 25) { withAnimation(.easeOut(duration: 0.18)) { model.sidebarShown.toggle() } }
        if may("sidebar", 4) { UserDefaults.standard.set(Double.random(in: 210...420, using: &random), forKey: "sidebarWidth") }
        if may("text", 20) { model.zoom(by: Bool.random(using: &random) ? 1 : -1) }
        if may("look", 120) { model.updatePreferences { $0.appearance = [.light, .dark, .glass, .matrix].randomElement(using: &random)! } }
        if may("settings", 60) { model.settingsPart = model.settingsPart == nil ? SettingsPart.allCases.randomElement(using: &random) : nil }
        if may("palette", 60) { model.showPalette.toggle() }
        let running = model.records.map(\.id).filter { model.terminals[$0]?.isRunning == true }
        if may("panes", 14), let id = running.randomElement(using: &random) {
            switch Int.random(in: 0..<5, using: &random) {
            case 0: model.show(id)
            case 1, 2: model.showBeside(id)
            case 3: if model.selectedSessions.count > 1 { model.closeTab(id) }
            default: model.filledPane = model.filledPane == nil ? model.selectedSessions.randomElement(using: &random) : nil
            }
        }
        if may("panes", 200), let id = model.records.randomElement(using: &random)?.id { model.show(id) }
        guard let id = model.selectedSessions.randomElement(using: &random) else { return }
        if may("terminal", 40) { model.toggleChat(id) }
        guard let chat = model.chats[id] else { return }
        if may("panel", 10) {
            let folder = model.folder(of: id)
            let choices: [PanelContent?] = [nil, .changes(nil), .site(URL(string: "http://localhost:9")!), chat.tasks.last.map { .task(id: $0.id, title: $0.title) },
                                            folder.map { .file(ArtifactLink(title: "receipt.html", path: $0.appendingPathComponent("receipt.html").path)) },
                                            .reading(id: "x", String(repeating: "Words to read. ", count: 200))]
            chat.panel = choices.randomElement(using: &random)!
        }
        if may("steps", 8) {
            let steps = chat.entries.suffix(30).flatMap { entry -> [String] in if case .steps(let id, let items) = entry { return [id] + items.map(\.id) } else { return [] } }
            if let step = steps.randomElement(using: &random) { withAnimation(.easeOut(duration: 0.15)) { chat.toggleStep(step) } }
        }
        if may("find", 60) { if chat.finding == nil { chat.finding = "the"; chat.find(-1) } else { chat.finding = nil } }
        if may("find", 60) { chat.goTo = chat.entries.randomElement(using: &random)?.id }
        if may("earlier", 80) { chat.shown = chat.shown > 400 ? ChatStore.page : chat.shown + ChatStore.page * 2 }
        if may("draft", 20), !StressAgents.isNumbered(chat.draft) { chat.draft = Bool.random(using: &random) ? "" : String(repeating: "one more line\n", count: Int.random(in: 0..<14, using: &random)) }
        if may("terminal", 60) { chat.terminalShown.toggle() }
        if may("lists", 40) { chat.openList = [nil, .tasks, .todos].randomElement(using: &random)! }
    }
}
