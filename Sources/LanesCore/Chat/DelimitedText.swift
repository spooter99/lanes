import Foundation

/// Reads CSV and TSV into rows: quoted cells may hold separators, quotes and new lines.
public enum DelimitedText {
    public static func rows(_ text: String, separator: Character = ",") -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], cell = ""
        var quoted = false
        var iterator = text.replacingOccurrences(of: "\r\n", with: "\n").makeIterator()
        var next = iterator.next()
        while let c = next {
            next = iterator.next()
            if quoted {
                if c == "\"" {
                    if next == "\"" { cell.append("\""); next = iterator.next() } else { quoted = false }
                } else { cell.append(c) }
            } else if c == "\"", cell.isEmpty { quoted = true
            } else if c == separator { row.append(cell); cell = ""
            } else if c == "\n" { row.append(cell); rows.append(row); row = []; cell = ""
            } else { cell.append(c) }
        }
        if !cell.isEmpty || !row.isEmpty { row.append(cell); rows.append(row) }
        return rows
    }
}
