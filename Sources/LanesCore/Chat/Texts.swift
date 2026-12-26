import Foundation

/// Long texts, handled without reading all of them again and again.
extension String {
    /// The same text as Swift keeps its own. One that comes out of `JSONSerialization` is still a Cocoa string, and
    /// every look at one of its characters is a call: many times the work.
    var own: String {
        var text = self
        text.makeContiguousUTF8()
        return text
    }

    /// Whether this byte is anywhere in it.
    func contains(byte: UInt8) -> Bool { utf8.withContiguousStorageIfAvailable { memchr($0.baseAddress, Int32(byte), $0.count) != nil } ?? utf8.contains(byte) }

    /// The start of the character this place is in.
    private func whole(_ place: String.Index) -> String.Index {
        var place = place
        while place > startIndex, place.samePosition(in: unicodeScalars) == nil { place = utf8.index(before: place) }
        return place
    }

    /// This many bytes from its start, or a few less: never half a character.
    public func start(bytes: Int) -> Substring { utf8.count > bytes ? self[..<whole(utf8.index(startIndex, offsetBy: bytes))] : self[...] }

    /// This many bytes from its end, or a few less.
    public func end(bytes: Int) -> Substring {
        guard utf8.count > bytes else { return self[...] }
        var start = utf8.index(endIndex, offsetBy: -bytes)
        while start.samePosition(in: unicodeScalars) == nil { start = utf8.index(after: start) }
        return self[start...]
    }

    /// Without its middle, when it's longer than `most`: three quarters of that from its start and one from its end.
    /// Counted as Cocoa counts (UTF-16), which needs no reading.
    func clipped(to most: Int) -> String {
        // Never more of those than bytes.
        guard utf8.count > most, case let count = utf16.count, count > most else { return self }
        let start = self[..<whole(utf16.index(startIndex, offsetBy: most * 3 / 4))], end = self[whole(utf16.index(endIndex, offsetBy: -most / 4))...]
        return start + "\n… \(count - most) characters left out …\n" + end
    }

    /// How often three backquotes in a row are in it: an odd number is a block of code that's still open.
    var fences: Int {
        var text = self
        return text.withUTF8 { bytes in
            var count = 0, run = 0
            for byte in bytes {
                run = byte == 0x60 ? run + 1 : 0
                if run == 3 { count += 1; run = 0 }
            }
            return count
        }
    }
}
