import Foundation
import Observation
import LanesCore
import LanesTools

/// What keeps a project's own conversation and its chats together while Lanes is open: the way in for its
/// agent's tools, the chats waiting for their turn, and the news its agent hasn't heard.
@MainActor
@Observable
final class LeadDesk {
    /// Chats of one project that work at the same time, when its agent starts them. The others wait in line.
    static let mostAtWork = 4

    /// The `lanes-tools` program. nil: agents get no tools.
    @ObservationIgnored var helper: String? = Helpers.tools
    @ObservationIgnored private var listener: ToolListener?
    /// Which conversation each secret was made for.
    @ObservationIgnored private var secrets: [String: UUID] = [:]

    /// A chat that begins when there's room.
    struct InLine: Identifiable { let id: UUID, project: UUID, start: () -> Void }
    private(set) var line: [InLine] = []

    /// By project: what its conversation hasn't heard.
    private(set) var books: [UUID: ReportBook] = [:]
    /// Projects whose news is looked at again in a moment.
    @ObservationIgnored var due: Set<UUID> = []
    /// Chats just given something to do, until they're seen at it.
    @ObservationIgnored var asked: [UUID: Date] = [:]
    /// Started or woken by an agent just now: they don't take the window.
    @ObservationIgnored private var quietly: [UUID: Date] = [:]
    func startsQuietly(_ id: UUID) { quietly[id] = Date() }
    func startedQuietly(_ id: UUID) -> Bool { quietly.removeValue(forKey: id).map { Date().timeIntervalSince($0) < 30 } ?? false }

    // MARK: The way in

    func open(_ path: String, answer: @escaping @Sendable (ToolRequest) async -> ToolReply) {
        guard helper != nil, listener == nil else { return }
        listener = ToolListener(path: path, answer: answer)
        if listener == nil { log.error("The way in for agents' tools couldn't be opened") }
    }

    func close() {
        listener?.close()
        listener = nil
    }

    /// The tools for a conversation about to start, with a secret of its own.
    func tools(for id: UUID, version: String, allowed: [String]) -> [MakerTools] {
        guard let helper, let listener else { return [] }
        let secret = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
        secrets[secret] = id
        return [MakerTools(name: ToolList.server, command: helper, environment: [ToolProgram.socketVariable: listener.path, ToolProgram.secretVariable: secret, ToolProgram.versionVariable: version], allowed: allowed)]
    }

    func conversation(_ secret: String) -> UUID? { secrets[secret] }
    /// One that went on while Lanes was closed still has the secret it started with.
    func know(_ secret: String, of id: UUID) { secrets[secret] = id }
    /// Its program ended.
    func revoke(_ id: UUID) { secrets = secrets.filter { $0.value != id } }

    // MARK: The line

    func isInLine(_ id: UUID) -> Bool { line.contains { $0.id == id } }
    func lineUp(_ id: UUID, project: UUID, start: @escaping () -> Void) { line.append(InLine(id: id, project: project, start: start)) }

    /// Takes a chat out of the line; nil when it isn't there.
    func leaveLine(_ id: UUID) -> InLine? { line.firstIndex { $0.id == id }.map { line.remove(at: $0) } }

    // MARK: News

    func change(_ project: UUID, at place: ProjectPlace, _ change: (inout ReportBook) -> Void) {
        let before = books[project] ?? ReportBook()
        var book = before
        change(&book)
        guard book != before else { return }
        books[project] = book
        guard let data = try? JSONEncoder().encode(book) else { return }
        try? PrivateFile.write(data, to: place.reports)
    }

    func load(_ project: UUID, at place: ProjectPlace) {
        guard books[project] == nil, let data = try? Data(contentsOf: place.reports) else { return }
        books[project] = try? JSONDecoder().decode(ReportBook.self, from: data)
    }
}
