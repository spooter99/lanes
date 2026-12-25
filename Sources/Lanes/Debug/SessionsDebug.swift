import AppKit
import LanesCore

/// Actions for trying the sidebar and what goes with a conversation (see AGENTS.md):
///
///   arrange [by=account|project|none] [sort=lastActive|name] [running=0|1]      (the sidebar's groups and order)
///   pin session=… [on=0] | unread session=… [on=0] | failed session=…
///   checks session=…                                                           (the pull request's card)
///   details session=… | rename session=… (in its bar) | barClose
///   switcher step=1|-1 | switcher finish=1 | switcher cancel=1                  (⌃Tab, step by step)
///   controlTab [n=2] [shift=1]                                                 (the keys themselves, then ⌃ let go)
///   saveMarkdown session=… to=/path
///   startChoices [folder=/path] [model=opus] [effort=high] [mode=plan] [copy=fresh|head]
///   sidebarScroll at=0…1 | measure=1     (measure: from the top to the end; how long each frame took is in sidebar-scroll.txt)
@MainActor
enum SessionsDebug {
    /// False when the action isn't one of these.
    static func run(_ verb: String, _ args: [String: String], id: UUID?, model: AppModel, folder: String?) -> Bool {
        switch verb {
        case "arrange":
            model.updatePreferences {
                if let by = args["by"].flatMap(SidebarArrangement.Grouping.init) { $0.sidebar.grouping = by }
                if let sort = args["sort"].flatMap(SidebarArrangement.Sorting.init) { $0.sidebar.sorting = sort }
                if let running = args["running"] { $0.sidebar.runningOnly = running == "1" }
            }
        case "pin": if let id { model.setPinned(id, args["on"] != "0") }
        case "unread": if let id { model.setUnread(id, args["on"] != "0") }
        case "failed": if let id { model.terminals[id]?.programStatus = .init(state: "error", kind: nil, message: nil) }
        case "checks": BarState.shared.checks = id
        case "details": BarState.shared.details = id
        case "rename": BarState.shared.renaming = id
        case "barClose": (BarState.shared.details, BarState.shared.renaming, BarState.shared.checks) = (nil, nil, nil)
        case "switcher":
            if let step = Int(args["step"] ?? "") { Switcher.shared.step(step, model) }
            if args["finish"] == "1" { Switcher.shared.finish(model) }
            if args["cancel"] == "1" { Switcher.shared.cancel() }
        case "controlTab":
            guard let window = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }) else { return true }
            let flags: NSEvent.ModifierFlags = args["shift"] == "1" ? [.control, .shift] : [.control]
            func post(_ type: NSEvent.EventType, _ code: UInt16, _ flags: NSEvent.ModifierFlags) {
                let text = type == .flagsChanged ? "" : "\t"
                guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                   context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code) else { return }
                NSApp.postEvent(event, atStart: false)
            }
            for _ in 0..<(Int(args["n"] ?? "") ?? 1) { post(.keyDown, 48, flags) }
            post(.flagsChanged, 59, [])
        case "saveMarkdown":
            if let id, let record = model.record(id), let path = args["to"] {
                Task { await model.writeMarkdown(title: model.title(of: id), folder: record.folder, to: URL(fileURLWithPath: path)) { await model.conversationFile(id) } }
            }
        case "startChoices":
            let start = StartDraft.shared
            if let path = args["folder"] { start.dropped = URL(fileURLWithPath: path, isDirectory: true) }
            if let name = args["model"] { start.choices.model = .init(rawValue: name) }
            if let name = args["effort"] { start.choices.effort = .init(rawValue: name) }
            if let name = args["mode"] { start.choices.mode = .from(flag: name) }
            if let name = args["copy"] { start.copy = .init(rawValue: name) }
        case "sidebarScroll":
            guard let scroll = sidebar() else { return true }
            if args["measure"] == "1" { measure(scroll, into: folder); return true }
            let most = max(0, (scroll.documentView?.bounds.height ?? 0) - scroll.contentView.bounds.height)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: most * (Double(args["at"] ?? "") ?? 0)))
            scroll.reflectScrolledClipView(scroll.contentView)
        default: return false
        }
        return true
    }

    /// The scroll view that holds the conversations: the one at the window's left edge.
    private static func sidebar() -> NSScrollView? {
        var found: [NSScrollView] = []
        func look(_ view: NSView) { if let scroll = view as? NSScrollView { found.append(scroll) } else { view.subviews.forEach(look) } }
        NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }?.contentView.map(look)
        return found.filter { $0.convert($0.bounds, to: nil).minX < 20 }.max { $0.bounds.height < $1.bounds.height }
    }

    private static func measure(_ scroll: NSScrollView, into folder: String?) {
        var times: [Double] = [], y = 0.0
        while y < (scroll.documentView?.bounds.height ?? 0) - scroll.contentView.bounds.height, times.count < 2_000 {
            y += 40
            let start = CACurrentMediaTime()
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(scroll.contentView)
            RunLoop.main.run(mode: .default, before: Date())
            scroll.window?.contentView?.layoutSubtreeIfNeeded()
            scroll.window?.displayIfNeeded()
            CATransaction.flush()
            times.append((CACurrentMediaTime() - start) * 1_000)
        }
        let sorted = times.sorted()
        guard let folder, !sorted.isEmpty else { return }
        let text = String(format: "%d frames, middle %.1f ms, 95%% %.1f ms, worst %.1f ms, over one frame %d, height %.0f\n", times.count, sorted[sorted.count / 2],
                          sorted[sorted.count * 95 / 100], sorted.last!, times.filter { $0 > 16.7 }.count, scroll.documentView?.bounds.height ?? 0)
        try? text.write(toFile: folder + "/sidebar-scroll.txt", atomically: true, encoding: .utf8)
    }
}
