import Foundation

/// A site running on this Mac, as development servers announce it: "Local: http://localhost:5173/".
public enum LocalSite {
    private static let hosts: Set<String> = ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"]
    private static let address = try! NSRegularExpression(pattern: #"https?://(?:localhost|127\.0\.0\.1|0\.0\.0\.0|\[::1?\])(?::\d{2,5})?(?![\w-]|\.\w|:\d)(?:/[^\s"'<>`]*)?"#)

    /// Only this Mac itself: never another computer, or a name that only begins like it.
    public static func isLocal(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased() else { return false }
        return hosts.contains(host) || host.hasSuffix(".localhost")
    }

    /// The first address in a program's output.
    public static func first(in output: String) -> URL? {
        let text = ChatTranscript.plain(output)
        guard let match = address.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)), let range = Range(match.range, in: text) else { return nil }
        var found = String(text[range])
        while let last = found.last, ".,;:)]}*".contains(last) { found.removeLast() }
        // "Listening on every address" isn't one to open.
        found = found.replacingOccurrences(of: "//0.0.0.0", with: "//localhost").replacingOccurrences(of: "//[::]", with: "//localhost")
        return URL(string: found)
    }

    /// "localhost:5173/cart", for people.
    public static func name(_ url: URL) -> String {
        let port = url.port.map { ":\($0)" } ?? "", path = url.path.isEmpty || url.path == "/" ? "" : url.path
        return (url.host ?? "localhost") + port + path
    }
}
