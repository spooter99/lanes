import Foundation
import Observation
import LanesCore

/// What Lanes knows about one maker's program on this Mac.
struct MakerStatus: Equatable {
    var program: MakerProgram?
    /// Lanes has looked for it.
    var looked = false
    var check = MakerCheck()
    var checkedAt: Date?
    var checking = false

    /// It's here, and nothing says it's signed out.
    var isReady: Bool { program != nil && check.signedIn != false }
}

/// The agent that takes over with the next message, chosen in the model menu.
struct MakerChoice: Equatable {
    var maker: Maker
    var model: String?
    var effort: String?
    /// For Claude, when it hasn't had the conversation yet: whose.
    var account: UUID?
}

/// The makers beside Claude: their programs, the conversations open with them, and what was said.
@MainActor
@Observable
final class Crew {
    var statuses: [Maker: MakerStatus] = [:]
    var sessions: [UUID: MakerSession] = [:]
    @ObservationIgnored var chats: [UUID: SharedChat] = [:]
    /// How to talk to each; tests have their own.
    @ObservationIgnored var engine: (Maker) -> (any MakerEngine)? = MakerEngines.engine
    /// Conversations changing hands now.
    var handing: Set<UUID> = []
    /// What each program has saved, whoever began it, and how reading one of those went.
    var earlier: [Maker: EarlierList] = [:]
    var pasts: [UUID: PastReading] = [:]
    @ObservationIgnored var readingPasts: [UUID: Task<Void, Never>] = [:]
    /// Those that open as soon as their program is found, or what was said in them has been read once more.
    var opening: Set<UUID> = []
    /// Written to while their program was closing: they open again once it has.
    @ObservationIgnored var reopening: Set<UUID> = []
    /// Claude is about to hear what it missed there.
    @ObservationIgnored var catchingUp: Set<UUID> = []

    /// Lets go of what nobody has looked at for a while: what's left of a program that has ended, and what was said,
    /// which takes memory too. That's saved, and read again when it's next shown.
    func rest(after quiet: TimeInterval = 600, isShown: (UUID) -> Bool) {
        let left = chats.filter { id, chat in
            chat.isResting(for: quiet) && sessions[id]?.isOpen != true && sessions[id]?.problem == nil && !handing.contains(id) && !isShown(id)
        }
        for id in left.keys { (chats[id], sessions[id]) = (nil, nil) }
    }

    func status(_ maker: Maker) -> MakerStatus { statuses[maker] ?? MakerStatus() }
    var open: [MakerSession] { sessions.values.filter(\.isOpen) }
}
