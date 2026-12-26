import Foundation

/// Claude Code's own Remote Control panel (`/remote-control` in a session that's connected), as its screen shows it:
/// "Disconnect this session", "Show QR code", "Continue". Seen on 2.1.358.
public struct RemotePanel: Equatable, Sendable {
    /// Steps from the row its cursor is on to "Disconnect this session": less than 0 is up.
    public let toDisconnect: Int

    /// nil when that panel isn't what's on the screen.
    public static func read(screen: [String]) -> RemotePanel? {
        let rows = screen.map { $0.trimmingCharacters(in: .whitespaces) }
        guard let title = rows.lastIndex(of: "Remote Control"), let off = rows[title...].firstIndex(where: { plain($0).hasPrefix("Disconnect this session") }),
              rows[title...].contains(where: { $0.contains("enter to select") }) else { return nil }
        // Its choices are the rows around that one, up to an empty row.
        var first = off, last = off
        while first > title + 1, !rows[first - 1].isEmpty { first -= 1 }
        while last + 1 < rows.count, !rows[last + 1].isEmpty { last += 1 }
        guard let at = (first...last).first(where: { rows[$0].hasPrefix("❯") }) else { return nil }
        return RemotePanel(toDisconnect: off - at)
    }

    private static func plain(_ row: String) -> String { row.drop { $0 == "❯" || $0 == " " }.description }
}
