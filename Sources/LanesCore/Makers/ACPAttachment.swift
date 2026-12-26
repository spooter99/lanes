import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A file that goes with a message: a picture is sent itself, anything else by where it is.
enum ACPAttachment {
    /// Larger ones are made smaller first: models see no more than this, and agents refuse huge messages.
    private static let longest = 2_000, heaviest = 4_000_000

    static func block(_ path: String, pictures: Bool) -> ACPObject? {
        let url = URL(fileURLWithPath: path)
        if pictures, ArtifactLink.isPicture(path), let (data, type) = picture(url) { return ["type": "image", "mimeType": type, "data": data.base64EncodedString()] }
        var link: ACPObject = ["type": "resource_link", "uri": url.absoluteString, "name": url.lastPathComponent]
        if let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType { link["mimeType"] = type }
        if let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int { link["size"] = size }
        return link
    }

    static func picture(_ url: URL) -> (Data, String)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
              let facts = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let data = try? Data(contentsOf: url) else { return nil }
        let size = max(facts[kCGImagePropertyPixelWidth] as? Int ?? 0, facts[kCGImagePropertyPixelHeight] as? Int ?? 0)
        if size <= longest, data.count <= heaviest, [.png, .jpeg, .gif, .webP].contains(type), let mime = type.preferredMIMEType { return (data, mime) }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                         kCGImageSourceThumbnailMaxPixelSize: min(size, longest)] as CFDictionary) else { return nil }
        let clear = ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        for type in clear ? [UTType.png, .jpeg] : [.jpeg] {
            let out = NSMutableData()
            guard let made = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { continue }
            CGImageDestinationAddImage(made, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            if CGImageDestinationFinalize(made), out.length <= heaviest || type == .jpeg { return (out as Data, type.preferredMIMEType ?? "image/jpeg") }
        }
        return nil
    }
}
