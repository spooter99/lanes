import SwiftUI
import AppKit
import LanesCore

/// A text that's saved as it's written, while the project's agents may write the same file. What they change
/// shows at once; what both change is joined, or both versions are kept (`SharedText`).
@MainActor
@Observable
final class LiveFile {
    enum Note: Equatable { case joined, both(URL), failed(String) }

    let file: URL
    private let keep: URL
    var text = "" { didSet { if text != oldValue, loaded { changed() } } }
    private(set) var loaded = false
    private(set) var note: Note?
    /// What the file says, as far as Lanes knows.
    @ObservationIgnored private var base = ""
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var stamp: Date?

    init(_ file: URL, keep: URL) { (self.file, self.keep) = (file, keep) }

    var unsaved: Bool { loaded && text != base }

    /// Reads it again when somebody else wrote it. Words not saved yet are never replaced: saving joins them.
    func look() {
        let now = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        guard !loaded || (now != stamp && !unsaved) else { return }
        stamp = now
        let there = SharedText.read(file)
        base = there
        if text != there { text = there }
        loaded = true
    }

    private func changed() {
        guard text != base else { return }
        saving?.cancel()
        saving = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            if !Task.isCancelled { self?.save() }
        }
    }

    func save() {
        saving?.cancel()
        saving = nil
        guard unsaved else { return }
        do {
            let mine = text
            switch try SharedText.save(mine, over: base, to: file, keep: keep) {
            case .written: base = mine; if case .failed = note { note = nil }
            case .joined(let both): base = both; text = both; note = .joined
            case .both(let other): base = mine; note = .both(other)
            }
            stamp = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
        } catch { note = .failed(error.localizedDescription) }
    }

    func dismissNote() { note = nil }
}

/// One of a project's texts, to read and to change, with a line about it at its foot.
struct LiveFileEditor<Foot: View>: View {
    @Environment(AppModel.self) private var model
    let live: LiveFile
    let label: String
    var takesCursor = false
    var onLink: (String) -> Void = { _ in }
    @ViewBuilder var foot: Foot
    @Environment(\.overviewShown) private var shown

    var body: some View {
        @Bindable var live = live
        VStack(spacing: 0) {
            if let note = live.note { strip(note) }
            MarkdownField(text: $live.text, label: label, takesCursor: takesCursor, onLink: onLink)
            foot.font(.system(size: 11.5)).foregroundStyle(Theme.inkTertiary).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 9)
                .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        }
        .task(id: "\(live.file.path)\(shown)") {
            while shown, !Task.isCancelled {
                if NSApp.isSeen || !live.loaded { live.look() }
                try? await Task.sleep(nanoseconds: 900_000_000)
            }
        }
        .onDisappear { live.save() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in live.save() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in live.save() }
    }

    private func strip(_ note: LiveFile.Note) -> some View {
        HStack(spacing: 8) {
            Image(systemName: { if case .joined = note { "arrow.triangle.merge" } else { "exclamationmark.triangle" } }()).foregroundStyle({ if case .joined = note { AnyShapeStyle(Theme.inkSecondary) } else { AnyShapeStyle(Theme.caution) } }())
            Text(words(note)).foregroundStyle(Theme.ink).lineLimit(3)
            Spacer(minLength: 6)
            if case .both(let other) = note { Button("See it") { NSWorkspace.shared.open(other) }.buttonStyle(QuietButtonStyle(compact: true)).fixedSize() }
            Button { live.dismissNote() } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .medium)) }.buttonStyle(PaneButtonStyle()).help("Close").accessibilityLabel("Close this message")
        }
        .font(.system(size: 12)).padding(.leading, 14).padding(.trailing, 6).padding(.vertical, 5).background(Theme.bubble)
    }

    private func words(_ note: LiveFile.Note) -> String {
        switch note {
        case .joined: "An agent changed this at the same time. Both changes are in it."
        case .both: "An agent changed the same lines at the same time. Yours are here, and its version is kept."
        case .failed(let why): "This couldn't be saved: \(why)"
        }
    }
}

/// The Overview's Instructions: what every chat is told before its first word.
struct ProjectInstructions: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject
    @State private var live: LiveFile?

    var body: some View {
        ZStack {
            Color.clear
            if let live {
                LiveFileEditor(live: live, label: "Instructions", takesCursor: false) {
                    Text("Every chat gets these when it starts. Saved as you write.")
                }
                .overlay(alignment: .topLeading) { if live.loaded, live.text.isEmpty { empty(live) } }
            }
        }
        .onAppear {
            let place = model.place(of: project.id)
            if live?.file != place.instructions { live = LiveFile(place.instructions, keep: place.others) }
        }
    }

    private func empty(_ live: LiveFile) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("What should every chat know?").font(.system(size: 13.5)).foregroundStyle(Theme.inkTertiary).allowsHitTesting(false)
            Text("What the project is for, where the work happens, how to check it, and what needs your yes first.").font(.system(size: 12.5)).foregroundStyle(Theme.inkTertiary).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true).allowsHitTesting(false)
            Button("Start from an example") { live.text = Self.example(project) }.buttonStyle(QuietButtonStyle(compact: true))
        }
        .padding(.horizontal, 14).padding(.top, 15).padding(.trailing, 20)
    }

    static func example(_ project: LanesProject) -> String {
        """
        \(project.goal.isEmpty ? "What this project is for, in a sentence." : project.goal.hasSuffix(".") ? project.goal : project.goal + ".")

        ## How to work
        - \(project.folders.isEmpty ? "Put what you make in the project's files, so the other chats find it." : "Start from the main branch, one piece of work at a time.")
        - Before you call it done, check it yourself and say how.
        - If something you need is missing, say exactly what, and stop. Don't guess.

        ## Ask me first
        - Before you delete anything, or change something other people use.
        """
    }
}

/// The Overview's Memory: the list every chat starts with, and the notes behind it.
struct ProjectMemory: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject
    @State private var notes: [ClaudeNote] = []
    @State private var list = ""
    @State private var looked = false
    @State private var open: LiveFile?
    @State private var naming = false
    @State private var name = ""
    @FocusState private var typing: Bool
    @Environment(\.overviewShown) private var shown

    var body: some View {
        let place = model.place(of: project.id)
        Group {
            if let open {
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        Button { open.save(); self.open = nil } label: { HStack(spacing: 4) { Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold)); Text("Memory") } }.buttonStyle(PaneButtonStyle()).help("Back to all of it")
                        Text(open.file == place.index ? "The list" : notes.first { $0.file == open.file }?.title ?? open.file.lastPathComponent).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink).lineLimit(1)
                        Spacer(minLength: 4)
                        if open.file != place.index { Button { trash(open.file) } label: { Image(systemName: "trash") }.buttonStyle(PaneButtonStyle()).help("Move this note to the Trash").accessibilityLabel("Move this note to the Trash") }
                    }
                    .padding(.horizontal, 8).frame(height: 34)
                    LiveFileEditor(live: open, label: "Note", takesCursor: true, onLink: follow) {
                        Text(open.file == place.index ? "Every chat starts with this list, and opens the notes it needs." : "Saved as you write. \(open.file.lastPathComponent)")
                    }
                }
            } else { overview(place) }
        }
        .task(id: "\(project.id)\(shown)") {
            while shown, !Task.isCancelled {
                if NSApp.isSeen || !looked { await look() }
                try? await Task.sleep(nanoseconds: 1_500_000_000)
            }
        }
    }

    private func overview(_ place: ProjectPlace) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("What its agents keep in mind, as they learn it. You can change any of it.").font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Button("New note") { naming = true; typing = true }.buttonStyle(QuietLinkStyle()).fixedSize()
                }
                .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 10)
                if naming {
                    TextField("", text: $name).prompt("What's it about?", shown: name.isEmpty).quietField().focused($typing).accessibilityLabel("The new note's title")
                        .onSubmit(add).onExitCommand { (naming, name) = (false, "") }.padding(.horizontal, 8).padding(.bottom, 8).onAppear { typing = true }
                }
                ForEach(notes) { note in
                    NoteLine(note: note) { show(note.file) } remove: { trash(note.file) }
                }
                if notes.isEmpty, looked, !naming {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Nothing yet").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.ink)
                        Text("Tell any chat “remember that…”: a decision, how you like things, a trap to avoid. The next ones start with it.").font(.system(size: 12.5)).foregroundStyle(Theme.inkSecondary).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1)).padding(.horizontal, 8)
                }
                if !list.isEmpty {
                    Button { show(place.index) } label: { Text("The list they start from").underline() }.buttonStyle(QuietLinkStyle()).padding(.horizontal, 8).padding(.top, 14).help("MEMORY.md: a line for each note")
                }
            }
            .padding(.horizontal, 6).padding(.bottom, 28)
        }
    }

    private func look() async {
        let place = model.place(of: project.id)
        let (found, said) = await Task.detached { (place.notes(), SharedText.read(place.index)) }.value
        if found != notes { notes = found }
        if said != list { list = said }
        looked = true
    }

    private func show(_ file: URL) {
        let place = model.place(of: project.id)
        open?.save()
        open = LiveFile(file, keep: place.others)
    }

    /// A note's name in the list.
    private func follow(_ link: String) {
        let file = model.place(of: project.id).memory.appendingPathComponent((link as NSString).lastPathComponent)
        if link.contains("://") { if let url = URL(string: link), ["http", "https"].contains(url.scheme) { NSWorkspace.shared.open(url) } } else if FileManager.default.fileExists(atPath: file.path) { show(file) }
    }

    private func add() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { naming = false; return }
        do {
            let file = try model.place(of: project.id).addNote(title)
            (naming, name) = (false, "")
            show(file)
            Task { await look() }
        } catch { model.banner = "Lanes couldn't make the note: \(error.localizedDescription)" }
    }

    private func trash(_ file: URL) {
        let place = model.place(of: project.id)
        do {
            if open?.file == file { open = nil }
            try ProjectDesk.shared.trash(file)
            try place.unlist(file)
        } catch { model.banner = "Lanes couldn't move the note to the Trash: \(error.localizedDescription)" }
        Task { await look() }
    }

    private struct NoteLine: View {
        let note: ClaudeNote
        let open: () -> Void
        let remove: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: open) {
                HStack(alignment: .top, spacing: 11) {
                    Image(systemName: "note.text").font(.system(size: 12)).foregroundStyle(Theme.inkTertiary).frame(width: 16, height: 17)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(Redaction.text(note.title)).font(.system(size: 13)).foregroundStyle(Theme.ink).lineLimit(1)
                        if !note.what.isEmpty { Text(Redaction.text(note.what)).font(.system(size: 12)).foregroundStyle(Theme.inkSecondary).lineSpacing(2).lineLimit(2).multilineTextAlignment(.leading) }
                    }
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 8).padding(.vertical, 8)
                .background(hovering ? AnyShapeStyle(Theme.hover) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous)).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .overlay(alignment: .topTrailing) { if hovering { Button(action: remove) { Image(systemName: "trash") }.buttonStyle(PaneButtonStyle()).padding(.top, 5).padding(.trailing, 6).help("Move it to the Trash").accessibilityLabel("Move \(note.title) to the Trash") } }
            .onHover { hovering = $0 }
            .contextMenu {
                Button("Open", action: open)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([note.file]) }
                Divider()
                Button("Move to Trash", role: .destructive, action: remove)
            }
        }
    }
}

/// The Overview's Scheduled: chats this project starts by itself.
struct ProjectScheduled: View {
    @Environment(AppModel.self) private var model
    let project: LanesProject
    @State private var editing: Schedule?

    var body: some View {
        let list = model.schedules(in: project.id)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(project.paused ? "Paused with the project: nothing starts until you resume it." : "Chats that start by themselves while Lanes is open and the Mac is awake.").font(.system(size: 12.5)).foregroundStyle(project.paused ? AnyShapeStyle(Theme.caution) : AnyShapeStyle(Theme.inkSecondary))
                        .lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 12)
                    Button("New") { editing = model.blankSchedule(in: project) }.buttonStyle(QuietLinkStyle()).fixedSize()
                }
                .padding(.horizontal, 8).padding(.top, 14).padding(.bottom, 8)
                if list.isEmpty {
                    FlowRow(spacing: 8) {
                        ForEach(["Sum up what changed since yesterday", "Check that everything still works"], id: \.self) { idea in
                            Button(idea) { var new = model.blankSchedule(in: project); new.message = idea; editing = new }.buttonStyle(ChipStyle())
                        }
                    }
                    .padding(.horizontal, 8).padding(.top, 4)
                }
                ForEach(list) { schedule in ScheduleLine(schedule: schedule, inProject: true, last: schedule.id == list.last?.id) { editing = schedule }.padding(.horizontal, 8) }
            }
            .padding(.horizontal, 6).padding(.bottom, 28)
        }
        .sheet(item: $editing) { ScheduleSheet(schedule: $0) }
    }
}
