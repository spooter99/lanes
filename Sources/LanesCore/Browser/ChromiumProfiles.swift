import Foundation

/// Profiles of Chrome-family browsers, read from their `Local State` file, so an
/// account can open links in one profile (one profile per Claude account is how
/// Claude in Chrome tells accounts apart).
public enum ChromiumProfiles {
    public struct Profile: Equatable, Identifiable, Sendable {
        /// The folder name Chrome uses, e.g. "Default" or "Profile 1".
        public let directory: String
        /// The name the person gave the profile.
        public let name: String
        /// The Google account signed in to the profile, if any. Shown only on this Mac.
        public let email: String?
        public var id: String { directory }

        public var displayName: String {
            if let email, !email.isEmpty { return "\(name) (\(email))" }
            return name
        }
    }

    /// Where each Chrome-family browser keeps `Local State`, relative to ~/Library/Application Support.
    static let localStateFolders: [String: String] = [
        "com.google.Chrome": "Google/Chrome",
        "com.google.Chrome.beta": "Google/Chrome Beta",
        "com.google.Chrome.dev": "Google/Chrome Dev",
        "com.google.Chrome.canary": "Google/Chrome Canary",
        "com.microsoft.edgemac": "Microsoft Edge",
        "com.microsoft.edgemac.Beta": "Microsoft Edge Beta",
        "com.brave.Browser": "BraveSoftware/Brave-Browser",
        "com.vivaldi.Vivaldi": "Vivaldi",
        "org.chromium.Chromium": "Chromium",
    ]

    public static func localStateFile(bundleIdentifier: String, home: URL) -> URL? {
        guard let folder = localStateFolders[bundleIdentifier] else { return nil }
        return home.appendingPathComponent("Library/Application Support")
            .appendingPathComponent(folder).appendingPathComponent("Local State")
    }

    public static func profiles(bundleIdentifier: String, home: URL) -> [Profile] {
        guard let file = localStateFile(bundleIdentifier: bundleIdentifier, home: home),
              let data = try? Data(contentsOf: file) else { return [] }
        return parse(localState: data)
    }

    public static func parse(localState data: Data) -> [Profile] {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profile = object["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: Any] else { return [] }
        let order = (profile["profiles_order"] as? [String]) ?? []
        let profiles = cache.compactMap { directory, value -> Profile? in
            guard let info = value as? [String: Any] else { return nil }
            let name = (info["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? directory
            let email = (info["user_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return Profile(directory: directory, name: name, email: email)
        }
        return profiles.sorted { a, b in
            let ia = order.firstIndex(of: a.directory) ?? Int.max
            let ib = order.firstIndex(of: b.directory) ?? Int.max
            return ia != ib ? ia < ib : a.directory < b.directory
        }
    }
}
