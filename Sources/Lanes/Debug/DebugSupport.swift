import AppKit
import SwiftTerm
import WebKit

/// Test aids for agents and developers. Everything here is OFF unless Lanes is
/// started with one of these environment variables (see AGENTS.md):
///
///   LANES_DEBUG_SNAPSHOT_DIR  Lanes saves a PNG of each of its windows there every
///                             1.5 seconds (window-1.png, window-2.png, …). Lanes only
///                             draws its own windows into the file; it doesn't record the screen.
///   LANES_DEBUG_INPUT_FILE    Lanes reads commands from this file, one per line, and
///                             plays them into the terminal that has keyboard focus:
///                               text:<characters>     type characters
///                               key:<name>            press a key, e.g. key:return, key:shift+return,
///                                                     key:left, key:escape, key:ctrl+c, key:tab
///                               scroll:<lines>        scroll wheel; negative scrolls up
///                               paste:<characters>    paste text, as Cmd+V would
///                             The file is emptied after each read.
///   LANES_DEBUG_HOST_LOG_DIR  SwiftTerm writes everything the program sends to the
///                             terminal into this folder (raw bytes, for checking escape codes).
@MainActor
final class DebugSupport {
    static let shared = DebugSupport()

    private var snapshotTimer: Timer?
    private var inputTimer: Timer?
    private let environment = ProcessInfo.processInfo.environment

    var hostLogDirectory: String? { environment["LANES_DEBUG_HOST_LOG_DIR"] }

    func start() {
        // Pictures without a window on anyone's screen: far to the left, no Dock icon.
        if environment["LANES_DEBUG_OFFSCREEN"] == "1" {
            NSApp.setActivationPolicy(.accessory)
            // Whatever stands in front of them, and also while the Mac is locked.
            NSApplication.seenAnyway = true
            // What macOS would have shown goes into notifications.txt, beside the state file.
            let notes = environment["LANES_DEBUG_STATE_FILE"].map { URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("notifications.txt") }
            Notifier.shared.instead = { title, body in
                guard let notes else { return }
                let old = (try? String(contentsOf: notes, encoding: .utf8)) ?? ""
                try? (old + Redaction.scrub("\(title): \(body)") + "\n").write(to: notes, atomically: true, encoding: .utf8)
            }
            Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
                MainActor.assumeIsolated {
                    for window in NSApp.windows where window.isVisible && window.frame.width > 200 && window.frame.minX > -9_000 {
                        window.setFrameOrigin(NSPoint(x: -12_000, y: 0))
                    }
                }
            }
        }
        if let dir = environment["LANES_DEBUG_SNAPSHOT_DIR"], !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            snapshotTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { _ in
                MainActor.assumeIsolated { DebugSupport.shared.snapshotWindows(into: dir) }
            }
        }
        if let file = environment["LANES_DEBUG_INPUT_FILE"], !file.isEmpty {
            inputTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
                MainActor.assumeIsolated { DebugSupport.shared.pollInput(file: file) }
            }
        }
    }

    // MARK: Snapshots

    /// Writes window-N.png for each window and terminal-N.txt with the text of each
    /// terminal. SwiftTerm only refreshes its drawing on display frames, which macOS
    /// pauses while a window is hidden behind others, so the PNG can lag behind; the
    /// text file is read straight from the terminal and is always current.
    private func snapshotWindows(into dir: String) {
        let windows = NSApp.windows.filter { $0.isVisible && $0.contentView != nil }
        var terminalIndex = 0
        for (index, window) in windows.enumerated() {
            // Never picture a window showing a sheet, or a sheet: the sign-in sheet is one. Nor one where
            // another maker's sign-in shows, which has no sheet.
            guard let view = window.contentView, window.attachedSheet == nil, !window.isSheet,
                  !allTerminals(in: view).contains(where: { terminal in AppModel.shared.terminals.values.contains { $0.isSignIn && $0.terminal === terminal } }) else { continue }
            let bounds = view.bounds
            // SwiftUI content only shows up when the layer tree is rendered; AppKit's
            // cacheDisplay leaves it blank.
            if bounds.width > 0, bounds.height > 0, let layer = view.layer,
               let png = render(view: view, layer: layer, size: bounds.size, scale: window.backingScaleFactor) {
                let url = URL(fileURLWithPath: dir).appendingPathComponent("window-\(index + 1).png")
                try? png.write(to: url, options: .atomic)
            }
            // What a page shown beside a chat says, and any trouble loading it.
            for web in Self.webViews(in: view) {
                let url = URL(fileURLWithPath: dir).appendingPathComponent("web.txt")
                let state = "\(web.url?.lastPathComponent ?? "no page"), loading \(web.isLoading)\n"
                web.evaluateJavaScript("document.title + '\\n' + (document.body ? document.body.innerText : 'no body')") { value, error in
                    try? Redaction.scrub(state + (value as? String ?? "\(String(describing: error))")).write(to: url, atomically: true, encoding: .utf8)
                }
            }
            for terminal in allTerminals(in: view) {
                terminalIndex += 1
                terminal.selectAll()
                let text = terminal.getSelection() ?? ""
                terminal.selectNone()
                let url = URL(fileURLWithPath: dir).appendingPathComponent("terminal-\(terminalIndex).txt")
                try? Redaction.scrub(text).write(to: url, atomically: true, encoding: .utf8)
            }
        }
    }

    private func render(view: NSView, layer: CALayer, size: CGSize, scale: CGFloat) -> Data? {
        let width = Int(size.width * scale), height = Int(size.height * scale)
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(NSColor.windowBackgroundColor.cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.saveGState()
        ctx.scaleBy(x: scale, y: scale)
        if !layer.isGeometryFlipped {
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
        }
        layer.render(in: ctx)
        ctx.restoreGState()
        // A list's rows aren't drawn with the window's layers on recent macOS, so they came out
        // blank: draw each one where its clip view shows it. (Other scroll views are drawn already;
        // twice would make see-through colours too strong.)
        // Here, as in the window's picture, y counts down from the window's top.
        for scroll in Self.scrollViews(in: view) where Self.shows(scroll) {
            guard let document = scroll.documentView, let documentLayer = document.layer, document is NSTableView else { continue }
            let clip = scroll.contentView
            let shown = view.convert(clip.bounds, from: clip)
            let top = view.isFlipped ? shown.minY : size.height - shown.maxY
            let scrolled = document.isFlipped ? clip.bounds.minY : document.bounds.height - clip.bounds.maxY
            ctx.saveGState()
            ctx.scaleBy(x: scale, y: scale)
            ctx.clip(to: CGRect(x: shown.minX, y: top, width: shown.width, height: shown.height))
            ctx.translateBy(x: shown.minX - clip.bounds.minX, y: top - scrolled)
            documentLayer.render(in: ctx)
            ctx.restoreGState()
        }
        for terminal in allTerminals(in: view) where Self.shows(terminal) {
            guard let picture = terminal.bitmapImageRepForCachingDisplay(in: terminal.bounds) else { continue }
            terminal.cacheDisplay(in: terminal.bounds, to: picture)
            guard let image = picture.cgImage else { continue }
            let shown = view.convert(terminal.bounds, from: terminal)
            ctx.saveGState()
            ctx.scaleBy(x: scale, y: scale)
            // Only what shows of it: a question's card is a window on a taller screen.
            let seen = view.convert(terminal.visibleRect, from: terminal)
            let box = CGRect(x: seen.minX, y: view.isFlipped ? seen.minY : size.height - seen.maxY, width: seen.width, height: seen.height)
            ctx.clip(to: box)
            // It clears what's behind it before drawing, which here is the picture itself.
            if let behind = terminal.layer?.backgroundColor { ctx.setFillColor(behind); ctx.fill(box) }
            ctx.translateBy(x: shown.minX, y: view.isFlipped ? shown.maxY : size.height - shown.minY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(image, in: CGRect(origin: .zero, size: shown.size))
            ctx.restoreGState()
        }
        // A web page draws in a process of its own, so its picture is asked for and drawn in next time.
        for web in Self.webViews(in: view) where Self.shows(web) {
            web.takeSnapshot(with: nil) { image, _ in Self.webPictures.setObject(image, forKey: web) }
            guard let picture = Self.webPictures.object(forKey: web)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let shown = view.convert(web.bounds, from: web)
            let top = view.isFlipped ? shown.minY : size.height - shown.maxY
            ctx.saveGState()
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: shown.minX, y: top + shown.height)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(picture, in: CGRect(origin: .zero, size: shown.size))
            ctx.restoreGState()
        }
        guard let image = ctx.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// Neither hidden nor see-through (a tab behind the one that's open).
    private static func shows(_ view: NSView) -> Bool {
        !view.isHiddenOrHasHiddenAncestor && !sequence(first: view, next: \.superview).contains { $0.alphaValue == 0 || $0.layer?.opacity == 0 }
    }

    private static let webPictures = NSMapTable<WKWebView, NSImage>.weakToStrongObjects()

    private static func webViews(in view: NSView) -> [WKWebView] {
        (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap { webViews(in: $0) }
    }

    private static func scrollViews(in view: NSView) -> [NSScrollView] {
        ((view as? NSScrollView).map { [$0] } ?? []) + view.subviews.flatMap { scrollViews(in: $0) }
    }

    private func allTerminals(in view: NSView) -> [TerminalView] {
        if let terminal = view as? TerminalView { return [terminal] }
        return view.subviews.flatMap { allTerminals(in: $0) }
    }

    // MARK: Scripted input

    private func pollInput(file: String) {
        guard let data = FileManager.default.contents(atPath: file), !data.isEmpty,
              let text = String(data: data, encoding: .utf8) else { return }
        try? Data().write(to: URL(fileURLWithPath: file))
        guard let terminal = focusedTerminal() else { return }
        for line in text.split(separator: "\n", omittingEmptySubsequences: true) {
            play(String(line), into: terminal)
        }
    }

    private func focusedTerminal() -> TerminalView? {
        let window = NSApp.keyWindow ?? NSApp.windows.first { $0.isVisible }
        if let responder = window?.firstResponder as? TerminalView { return responder }
        return window?.contentView.flatMap { findTerminal(in: $0) }
    }

    private func findTerminal(in view: NSView) -> TerminalView? {
        if let terminal = view as? TerminalView { return terminal }
        for sub in view.subviews {
            if let found = findTerminal(in: sub) { return found }
        }
        return nil
    }

    private func play(_ command: String, into terminal: TerminalView) {
        guard let colon = command.firstIndex(of: ":") else { return }
        let kind = command[..<colon]
        let value = String(command[command.index(after: colon)...])
        switch kind {
        case "text":
            for character in value {
                let s = String(character)
                post(keyCode: 0, characters: s, charactersIgnoringModifiers: s, flags: [], to: terminal)
            }
        case "paste":
            terminal.send(txt: "\u{1b}[200~" + value + "\u{1b}[201~")
        case "key":
            pressKey(named: value, in: terminal)
        case "scroll":
            if let lines = Int(value) { scroll(lines: lines, in: terminal) }
        default:
            break
        }
    }

    private func pressKey(named name: String, in terminal: TerminalView) {
        var flags: NSEvent.ModifierFlags = []
        var parts = name.lowercased().split(separator: "+").map(String.init)
        guard let key = parts.popLast() else { return }   // "key:" with no key
        for modifier in parts {
            switch modifier {
            case "shift": flags.insert(.shift)
            case "ctrl", "control": flags.insert(.control)
            case "alt", "option", "opt": flags.insert(.option)
            case "cmd", "command": flags.insert(.command)
            default: break
            }
        }
        // (key code, characters) for the keys the tests use.
        let table: [String: (UInt16, String)] = [
            "return": (36, "\r"), "enter": (36, "\r"), "tab": (48, "\t"), "escape": (53, "\u{1b}"),
            "esc": (53, "\u{1b}"), "backspace": (51, "\u{7f}"), "space": (49, " "),
            "left": (123, "\u{F702}"), "right": (124, "\u{F703}"), "down": (125, "\u{F701}"), "up": (126, "\u{F700}"),
        ]
        if let (code, chars) = table[key] {
            var characters = chars
            if flags.contains(.control) && key == "return" { characters = "\r" }
            post(keyCode: code, characters: characters, charactersIgnoringModifiers: chars, flags: flags, to: terminal)
        } else if key.count == 1 {
            let lower = key
            var characters = lower
            if flags.contains(.control), let scalar = lower.unicodeScalars.first, scalar.value >= 97, scalar.value <= 122 {
                characters = String(UnicodeScalar(scalar.value - 96)!)
            }
            post(keyCode: Self.virtualKeyCodes[lower] ?? 0, characters: characters,
                 charactersIgnoringModifiers: lower, flags: flags, to: terminal)
        }
    }

    /// macOS virtual key codes (US layout) for letters and digits.
    private static let virtualKeyCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11,
        "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "o": 31, "u": 32, "i": 34, "p": 35,
        "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26, "8": 28, "0": 29,
    ]

    private func post(keyCode: UInt16, characters: String, charactersIgnoringModifiers: String,
                      flags: NSEvent.ModifierFlags, to terminal: TerminalView) {
        guard let window = terminal.window,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil,
                                           characters: characters,
                                           charactersIgnoringModifiers: charactersIgnoringModifiers,
                                           isARepeat: false, keyCode: keyCode) else { return }
        window.makeFirstResponder(terminal)
        terminal.keyDown(with: event)
    }

    private func scroll(lines: Int, in terminal: TerminalView) {
        guard let window = terminal.window else { return }
        let center = terminal.convert(NSPoint(x: terminal.bounds.midX, y: terminal.bounds.midY), to: nil)
        guard let cgEvent = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                    wheel1: Int32(-lines), wheel2: 0, wheel3: 0) else { return }
        cgEvent.location = window.convertPoint(toScreen: center)
        if let event = NSEvent(cgEvent: cgEvent) {
            terminal.scrollWheel(with: event)
        }
    }
}
