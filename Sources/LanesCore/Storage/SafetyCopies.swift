import Foundation

/// A copy a day of Lanes' own lists (accounts, conversations, sharing), kept for two weeks, so a
/// damaged file never means starting empty. They're as private as the originals and hold no secrets.
public struct SafetyCopies: Sendable {
    public let folder: URL
    public var keep: Int

    public init(folder: URL, keep: Int = 14) {
        self.folder = folder
        self.keep = keep
    }

    /// Copies the files into today's folder, unless today's copy is already there, and removes the
    /// oldest days beyond `keep`. A file that isn't valid JSON is never copied. Returns whether
    /// anything was copied.
    @discardableResult
    public func save(_ files: [URL], now: Date = Date(), calendar: Calendar = .current) -> Bool {
        let fm = FileManager.default
        let day = folder.appendingPathComponent(Self.dayName(now, calendar), isDirectory: true)
        var copied = false
        for file in files {
            let destination = day.appendingPathComponent(file.lastPathComponent)
            guard !fm.fileExists(atPath: destination.path), let data = try? Data(contentsOf: file),
                  (try? JSONSerialization.jsonObject(with: data)) != nil else { continue }
            do {
                try AppPaths.ensurePrivateDirectory(folder)
                try AppPaths.ensurePrivateDirectory(day)
                try PrivateFile.write(data, to: destination)
                copied = true
            } catch { continue }
        }
        if copied { removeOld() }
        return copied
    }

    /// The copies of one file, newest day first.
    public func copies(of name: String) -> [URL] {
        days().reversed().map { $0.appendingPathComponent(name) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// How many days there are copies of, and the newest.
    public var summary: (days: Int, newest: Date?) {
        let days = days()
        return (days.count, days.last.flatMap { try? Date($0.lastPathComponent, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day()) })
    }

    private func days() -> [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.filter(Self.isDayName).sorted().map { folder.appendingPathComponent($0, isDirectory: true) }
    }

    private func removeOld() {
        for day in days().dropLast(keep) { try? FileManager.default.removeItem(at: day) }
    }

    static func dayName(_ date: Date, _ calendar: Calendar) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Only folders Lanes named this way are ever removed.
    static func isDayName(_ name: String) -> Bool {
        name.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil
    }
}
