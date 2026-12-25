import AppKit

/// The mouse, for tests without one: real events sent to Lanes' own window, so what answers a
/// click is what would answer the person's. Points count from the window's top left corner.
///
///   click x=300 y=20 [n=2] [cmd=1] [shift=1] [right=1]   (a click; n=2: the second of a double click)
///                                                         (macOS gives buttons no clicks while the window is at the back)
///                                                         (a menu it opens is written to mouse.txt and closed again)
///   pick x=300 y=20 item=Rename…                          (a click, then that item of the menu it opens; right=1 too)
///   hover x=300 y=20
///   drag x=300 y=200 dx=80 dy=0
///   key code=125 [cmd=1] [text=…]                         (a key press for whatever has the cursor)
///   hit x=300 y=20                                        (which view is there: in mouse.txt, beside the state file)
///   window                                                (the window's buttons and size: in mouse.txt too)
///   access                                                (what VoiceOver would read, in order: in mouse.txt too)
///   use label=Add… [item=Rename…] [text=…]                (presses what VoiceOver calls that, also while the window is at the
///                                                         back; item= chooses from the menu it opens, text= is written in it)
///   page y=600                                            (scrolls the page that far down)
///   real                                                  (the window as macOS draws it, buttons too: real.png beside it)
///
/// With own=1 all of them act on a conversation's own window instead of the main one.
@MainActor
enum DebugMouse {
    static func run(_ verb: String, _ args: [String: String], log file: String?) {
        let open = NSApp.windows.filter { $0.isVisible && $0.contentView != nil && $0.frame.width > 400 }
        // own=1: a conversation's own window rather than the main one.
        guard let window = open.first(where: { $0.title.contains(" — ") == (args["own"] == "1") }), let frame = window.contentView?.superview else { return }
        let x = Double(args["x"] ?? "") ?? 0, y = Double(args["y"] ?? "") ?? 0
        let point = NSPoint(x: x, y: window.frame.height - y)
        listen()
        readMenus(file)
        var flags: NSEvent.ModifierFlags = []
        if args["cmd"] == "1" { flags.insert(.command) }
        if args["shift"] == "1" { flags.insert(.shift) }
        if args["opt"] == "1" { flags.insert(.option) }
        switch verb {
        case "click":
            let right = args["right"] == "1"
            let count = max(1, Int(args["n"] ?? "1") ?? 1)
            send(right ? .rightMouseDown : .leftMouseDown, at: point, flags, count, window)
            send(right ? .rightMouseUp : .leftMouseUp, at: point, flags, count, window)
        case "pick":
            wanted = args["item"]
            let right = args["right"] == "1"
            send(right ? .rightMouseDown : .leftMouseDown, at: point, flags, 1, window)
            send(right ? .rightMouseUp : .leftMouseUp, at: point, flags, 1, window)
        case "hover":
            // The view that follows the pointer is the one around everything.
            guard let event = NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: mark, clickCount: 0, pressure: 0) else { return }
            window.contentView?.mouseMoved(with: event)
        case "drag":
            let dx = Double(args["dx"] ?? "") ?? 0, dy = Double(args["dy"] ?? "") ?? 0
            send(.leftMouseDown, at: point, flags, 1, window)
            for step in 1...8 {
                let part = Double(step) / 8
                send(.leftMouseDragged, at: NSPoint(x: point.x + dx * part, y: point.y - dy * part), flags, 1, window)
            }
            send(.leftMouseUp, at: NSPoint(x: point.x + dx, y: point.y - dy), flags, 1, window)
        case "key":
            let code = UInt16(args["code"] ?? "") ?? 0
            let named: [UInt16: String] = [36: "\r", 48: "\t", 53: "\u{1b}", 125: "\u{F701}", 126: "\u{F700}"]
            let text = args["text"] ?? named[code] ?? ""
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text,
                                                isARepeat: false, keyCode: code) {
                    // A shortcut goes through the menus, as macOS sends it.
                    if flags.contains(.command) {
                        if type == .keyDown { _ = window.performKeyEquivalent(with: event) || NSApp.mainMenu?.performKeyEquivalent(with: event) == true }
                    } else { window.sendEvent(event) }
                }
            }
        case "hit":
            let view = frame.hitTest(point)
            let chain = sequence(first: view, next: { $0?.superview }).prefix(5).compactMap { $0.map { String(describing: type(of: $0)) } }
            write("hit \(Int(x)),\(Int(y)): \(chain.joined(separator: " < "))", to: file)
        case "access":
            // What VoiceOver would read, in its order.
            readable(window) { one, role, words in
                if !words.isEmpty || ["AXButton", "AXMenuButton", "AXPopUpButton", "AXTextField", "AXTextArea", "AXCheckBox"].contains(role) {
                    write("access \(role): \(words.isEmpty ? "NO LABEL \(type(of: one))" : String(words.joined(separator: " | ").prefix(110)).replacingOccurrences(of: "\n", with: " "))", to: file)
                }
                return true
            } end: { write("access end", to: file) }
        case "use":
            guard let label = args["label"] else { return }
            wanted = args["item"]
            var done = false
            readable(window) { one, role, words in
                guard role != "AXStaticText", role != "AXHeading", words.contains(where: { $0 == label || $0.hasPrefix(label + ",") }) else { return true }
                done = true
                if let text = args["text"] {
                    _ = one.perform(Selector(("setAccessibilityFocused:")), with: true as NSNumber)
                    DispatchQueue.main.async { (window.firstResponder as? NSTextView)?.insertText(text, replacementRange: NSRange(location: 0, length: (window.firstResponder as? NSTextView)?.string.utf16.count ?? 0)) }
                } else { _ = one.perform(Selector(("accessibilityPerformPress"))) }
                return false
            } end: { if !done { write("nothing called \(label)", to: file) } }
        case "page":
            func scrolls(_ view: NSView) -> [NSScrollView] { ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
            guard let view = window.contentView, let page = scrolls(view).max(by: { ($0.documentView?.bounds.height ?? 0) < ($1.documentView?.bounds.height ?? 0) }) else { return }
            page.contentView.scroll(to: NSPoint(x: 0, y: y))
            page.reflectScrolledClipView(page.contentView)
        case "windows":
            let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }.map { button in
                let r = button.convert(button.bounds, to: nil)
                return "\(Int(r.minX))…\(Int(r.maxX)) middle \(window.frame.height - r.midY)"
            }
            write("window \(window.frame.size) buttons \(buttons) cursor in \(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nothing"), key \(window.isKeyWindow), sidebar \(AppModel.shared.sidebarShown)", to: file)
            for (i, view) in titleViews(frame).enumerated() { write("  \(i) \(view)", to: file) }
        case "real":
            // Only ever Lanes' own window, by its number.
            typealias Make = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
            guard let file, let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage") else { write("no picture call", to: file); return }
            guard let image = unsafeBitCast(symbol, to: Make.self)(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue(),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { write("no picture", to: file); return }
            try? png.write(to: URL(fileURLWithPath: file).deletingLastPathComponent().appendingPathComponent("real.png"))
        default: break
        }
    }

    /// Goes over what VoiceOver finds in the window, in its order, until `each` says stop.
    private static func readable(_ window: NSWindow, each: @escaping (NSObject, String, [String]) -> Bool, end: @escaping () -> Void) {
        func ask(_ one: NSObject, _ what: String) -> Any? {
            one.responds(to: Selector((what))) ? one.perform(Selector((what)))?.takeUnretainedValue() : nil
        }
        func read(_ element: Any, _ depth: Int) -> Bool {
            guard depth < 80, let one = element as? NSObject else { return true }
            let words = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue"].compactMap { ask(one, $0) }.compactMap { $0 as? String ?? ($0 as? NSAttributedString)?.string }.filter { !$0.isEmpty }
            guard each(one, ask(one, "accessibilityRole") as? String ?? "?", words) else { return false }
            return (ask(one, "accessibilityChildren") as? [Any] ?? []).allSatisfy { read($0, depth + 1) }
        }
        // SwiftUI builds the tree only once something asks for it, as VoiceOver does.
        _ = NSApp.perform(Selector(("accessibilitySetValue:forAttribute:")), with: true as NSNumber, with: "AXEnhancedUserInterface")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            if let view = window.contentView { _ = read(view, 0) }
            end()
        }
    }

    /// The views in the window's title bar, for checking that nothing there shows or takes clicks.
    private static func titleViews(_ frame: NSView) -> [String] {
        func walk(_ view: NSView, _ depth: Int) -> [String] {
            [String(repeating: " ", count: depth) + "\(type(of: view)) \(view.convert(view.bounds, to: nil)) \(view.isHiddenOrHasHiddenAncestor ? "hidden" : "")"]
                + view.subviews.flatMap { walk($0, depth + 1) }
        }
        return frame.subviews.filter { String(describing: type(of: $0)).contains("Titlebar") }.flatMap { walk($0, 0) }
    }

    /// The item to choose from the next menu; nil only reads it.
    private static var wanted: String?
    private static var reading = false

    /// An open menu holds everything up until it's closed, and nobody is there to close it.
    private static func readMenus(_ file: String?) {
        guard !reading else { return }
        reading = true
        NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated {
                guard let menu = note.object as? NSMenu, menu !== NSApp.mainMenu else { return }
                RunLoop.main.perform(inModes: [.eventTracking, .default]) {
                    MainActor.assumeIsolated {
                        let items = menu.items.map { $0.isSeparatorItem ? "-" : ($0.state == .on ? "✓ " : "") + $0.title.replacingOccurrences(of: "\n", with: " / ") + ($0.isEnabled ? "" : " (off)") + ($0.hasSubmenu ? " ›" : "") }
                        write("menu: " + items.joined(separator: " | "), to: file)
                        menu.cancelTrackingWithoutAnimation()
                        if let index = menu.items.firstIndex(where: { $0.title == wanted }) { menu.performActionForItem(at: index) }
                        wanted = nil
                    }
                }
            }
        }
    }

    private static var monitor: Any?
    private static var pressed: NSView?
    private static let mark = 7_417

    /// Hands the made-up events straight to the view under them. Sent the usual way, a click on a
    /// window at the back would only bring it forward, and taking the keyboard from whatever the
    /// person is using isn't on.
    private static func listen() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp]) { event in
            guard event.eventNumber == mark, let window = event.window else { return event }
            if event.type == .leftMouseDown || event.type == .rightMouseDown { pressed = window.contentView?.superview?.hitTest(event.locationInWindow) }
            switch event.type {
            case .leftMouseDown: pressed?.mouseDown(with: event)
            case .leftMouseDragged: pressed?.mouseDragged(with: event)
            case .leftMouseUp: pressed?.mouseUp(with: event)
            case .rightMouseDown: pressed?.rightMouseDown(with: event)
            default: pressed?.rightMouseUp(with: event)
            }
            return nil
        }
    }

    private static func send(_ type: NSEvent.EventType, at point: NSPoint, _ flags: NSEvent.ModifierFlags, _ count: Int, _ window: NSWindow) {
        guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: window.windowNumber, context: nil, eventNumber: mark, clickCount: count, pressure: 1) else { return }
        // Through the app's queue, so `NSApp.currentEvent` is this event, as it is for a real click.
        NSApp.postEvent(event, atStart: false)
    }

    private static func write(_ line: String, to file: String?) {
        guard let file else { return }
        let url = URL(fileURLWithPath: file).deletingLastPathComponent().appendingPathComponent("mouse.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + line + "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
