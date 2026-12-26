import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A small file can say it has more dots than this Mac has memory for, and whoever draws it ends with it.
public enum PictureRoom {
    public static func isHuge(_ source: CGImageSource) -> Bool {
        guard let about = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let width = about[kCGImagePropertyPixelWidth] as? Double, let height = about[kCGImagePropertyPixelHeight] as? Double else { return false }
        return width * height > 150_000_000
    }
}

/// A picture that a step brought back: one Claude looked at, or a screenshot it took. Kept small, as
/// it was then: the file may have changed since, and a long conversation can hold hundreds.
enum SeenPicture {
    private static let longest = 1000

    /// The first picture in a tool's result.
    static func read(_ content: Any?) -> Data? {
        guard let blocks = content as? [[String: Any]],
              let source = blocks.first(where: { $0["type"] as? String == "image" })?["source"] as? [String: Any],
              let text = source["data"] as? String, text.utf8.count < 40_000_000, let data = Data(base64Encoded: text) else { return nil }
        return small(data)
    }

    static func small(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), !PictureRoom.isHuge(source),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: longest] as CFDictionary) else { return nil }
        let out = NSMutableData()
        // See-through ones keep that; the rest take far less room as JPEG.
        let clear = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        guard let made = CGImageDestinationCreateWithData(out, (clear && data.count < 200_000 ? UTType.png : .jpeg).identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(made, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(made) ? out as Data : nil
    }
}
