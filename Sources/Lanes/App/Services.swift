import AppKit
import IOKit.pwr_mgt
import UserNotifications
import ServiceManagement
import os
import LanesCore

/// Lanes' own log. Never logs secrets, terminal content, emails or tokens.
let log = Logger(subsystem: "com.jtttsolutions.lanes", category: "app")

extension NSApplication {
    /// Whether anyone can see one of Lanes' windows: nothing is looked at again and again while nobody can.
    var isSeen: Bool { Self.seenAnyway || occlusionState.contains(.visible) }
    /// A demo's windows are off screen, and count as seen (DebugSupport).
    static var seenAnyway = false
}

/// The helper scripts inside Lanes.app (Contents/Resources/bin).
enum Helpers {
    static func path(_ name: String) -> String? {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("bin/\(name)"),
           FileManager.default.isExecutableFile(atPath: url.path) {
            return url.path
        }
        return nil
    }

    static var openURL: String? { path("lanes-open-url") }
    /// The helper that keeps sessions running, beside Lanes' own program.
    static var keeper: String? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/lanes-keeper")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url.path : nil
    }
    /// The program that hands Lanes' own tools to a project's agent, beside Lanes' own program too.
    static var tools: String? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/lanes-tools")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url.path : nil
    }
    static var statusLine: String? { path("lanes-statusline") }
    static var liveText: String? { path("lanes-live-text") }

    /// Quotes a path for `sh -c` (the status line runs through a shell).
    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// Installed browsers and opening links in an account's browser.
enum Browsers {
    struct Installed: Identifiable, Hashable {
        let bundleIdentifier: String
        let name: String
        let url: URL
        var id: String { bundleIdentifier }
    }

    /// Apps that open web links, by name.
    static func installed() -> [Installed] {
        guard let probe = URL(string: "https://example.com") else { return [] }
        var seen = Set<String>()
        var list: [Installed] = []
        for appURL in NSWorkspace.shared.urlsForApplications(toOpen: probe) {
            guard let bundle = Bundle(url: appURL), let id = bundle.bundleIdentifier, seen.insert(id).inserted else { continue }
            let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? appURL.deletingPathExtension().lastPathComponent
            list.append(Installed(bundleIdentifier: id, name: name, url: appURL))
        }
        return list.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func icon(for bundleIdentifier: String?) -> NSImage? {
        guard let id = bundleIdentifier, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    /// Opens a web link in the account's browser, through the same script Claude Code uses,
    /// so both behave the same.
    static func open(_ url: URL, with choice: BrowserChoice) {
        guard url.scheme == "https" || url.scheme == "http" else { return }
        guard let script = Helpers.openURL else {
            NSWorkspace.shared.open(url)
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: script)
        process.arguments = [url.absoluteString]
        var env = ["PATH": "/usr/bin:/bin"]
        if let id = choice.bundleIdentifier { env["LANES_BROWSER_BUNDLE_ID"] = id }
        if let profile = choice.profileDirectory { env["LANES_BROWSER_PROFILE"] = profile }
        process.environment = env
        try? process.run()
    }

    /// Brings up a Chrome-family profile: a window of it, in front.
    static func showProfile(_ choice: BrowserChoice) {
        guard let id = choice.bundleIdentifier else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        if let profile = choice.profileDirectory {
            // -n lets a browser that's already running receive the profile: the new copy hands
            // it over and quits (as lanes-open-url does).
            process.arguments = ["-n", "-b", id, "--args", "--profile-directory=\(profile)"]
        } else {
            process.arguments = ["-b", id]
        }
        try? process.run()
    }

    /// A link clicked in a terminal: web links go to the account's browser; files open with
    /// their usual app, except programs, which are only shown in Finder.
    static func openClickedLink(_ link: String, with choice: BrowserChoice) {
        guard let url = URL(string: link) else { return }
        switch url.scheme {
        case "http", "https":
            open(url, with: choice)
        case "file":
            guard FileManager.default.fileExists(atPath: url.path) else { return }
            if OpenIn.starts(url) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } else {
                NSWorkspace.shared.open(url)
            }
        case "mailto":
            NSWorkspace.shared.open(url)
        default:
            break
        }
    }
}

/// Makes sure one copy of Lanes uses its saved files (`InstanceLock`).
@MainActor
enum OnlyCopy {
    private static var lock: InstanceLock?

    /// Returns when this copy may go on. Otherwise it brings the other one forward and ends.
    static func claim(paths: AppPaths) {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? LanesCore.version
        let me = ProcessInfo.processInfo.processIdentifier
        var other: NSRunningApplication?
        var otherVersion: String?
        switch InstanceLock.acquire(file: paths.lockFile, holder: .init(pid: me, version: version)) {
        case .acquired(let held):
            lock = held
            // Lanes 0.10 and earlier don't take the lock, so look for one by its app id too.
            // (Not in a test home: its files are its own.)
            guard (ProcessInfo.processInfo.environment["LANES_TEST_HOME"] ?? "").isEmpty, let id = Bundle.main.bundleIdentifier else { return }
            other = NSRunningApplication.runningApplications(withBundleIdentifier: id).first { $0.processIdentifier != me && !$0.isTerminated }
            guard let other else { return }
            otherVersion = other.bundleURL.flatMap(Bundle.init(url:))?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        case .held(let holder):
            other = holder.flatMap { NSRunningApplication(processIdentifier: $0.pid) }
            otherVersion = holder?.version
        case .unavailable:
            return
        }
        other?.activate()
        if otherVersion != version {
            let alert = NSAlert()
            alert.messageText = "Lanes\(otherVersion.map { " \($0)" } ?? "") is already open"
            alert.informativeText = "Two copies would overwrite each other's list of conversations. To use version \(version), quit the open one first (its menu bar icon > Quit), then open this one again."
            alert.addButton(withTitle: "OK")
            NSApplication.shared.setActivationPolicy(.regular)
            NSApplication.shared.activate(ignoringOtherApps: true)
            alert.runModal()
        }
        exit(0)
    }
}

/// macOS notifications for sessions that need the person. A click opens the conversation.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    private var asked = false
    /// Set as Lanes opens: a click on yesterday's notification can be what opened it.
    var onOpen: ((UUID) -> Void)? {
        didSet { if Bundle.main.bundleURL.pathExtension == "app" { UNUserNotificationCenter.current().delegate = self } }
    }
    /// Takes the notifications instead of macOS: for tests, and a demo that mustn't show anything on screen.
    var instead: ((_ title: String, _ body: String) -> Void)?

    enum Permission { case on, off, notAsked }

    /// Whether macOS shows Lanes' notifications.
    func permission() async -> Permission {
        guard Self.canNotify else { return .on }
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .denied: return .off
        case .notDetermined: return .notAsked
        default: return .on
        }
    }

    /// Has macOS ask the person, as it does by itself the first time there's something to say.
    func ask() async {
        guard Self.canNotify, instead == nil else { return }
        asked = true
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    /// Lanes' own page in System Settings > Notifications.
    static var systemSettings: URL {
        URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")")!
    }

    /// Only an app can notify; tests run without one.
    private static var canNotify: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    func notify(title: String, body: String, session: UUID, sound: Bool) {
        if let instead { instead(title, body); return }
        guard Self.canNotify else { return }
        let center = UNUserNotificationCenter.current()
        let post = {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = sound ? .default : nil
            content.userInfo = ["session": session.uuidString]
            center.add(UNNotificationRequest(identifier: "lanes-\(session.uuidString)", content: content, trigger: nil))
        }
        if asked {
            post()
        } else {
            asked = true
            center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                if granted { post() }
            }
        }
    }

    /// Lanes only notifies about a conversation that isn't on screen, so the banner shows while
    /// Lanes is in front too (macOS hides it otherwise).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .list, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler done: @escaping () -> Void) {
        let id = (response.notification.request.content.userInfo["session"] as? String).flatMap(UUID.init(uuidString:))
        Task { @MainActor in
            if let id { Notifier.shared.onOpen?(id) }
            done()
        }
    }
}

/// Keeps sessions responsive: no App Nap while sessions run, and (if the person
/// asked) no idle sleep while a session is working.
@MainActor
final class PowerManager {
    static let shared = PowerManager()
    private var activity: NSObjectProtocol?
    private var sleepAssertion: IOPMAssertionID = 0

    func update(sessionsRunning: Bool, keepAwake: Bool, anyWorking: Bool) {
        if sessionsRunning, activity == nil {
            activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                             reason: "Conversations are running")
        } else if !sessionsRunning, let a = activity {
            ProcessInfo.processInfo.endActivity(a)
            activity = nil
        }
        let wantAwake = keepAwake && anyWorking
        if wantAwake, sleepAssertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Lanes: a conversation is at work" as CFString, &sleepAssertion)
        } else if !wantAwake, sleepAssertion != 0 {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertion = 0
        }
    }
}

/// "Open Lanes at login".
enum LoginItem {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ enabled: Bool) throws {
        if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
