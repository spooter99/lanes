import AppKit
import ImageIO
import QuickLookThumbnailing
import LanesCore

/// Small pictures of pictures, pages and documents, made away from the main thread and kept.
@MainActor
enum Pictures {
    enum Source {
        case data(Data, key: String)
        case file(String)
        var key: String { switch self { case .data(_, let key): key; case .file(let path): path } }
    }

    private static let cache: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 200; return c }()

    /// Large enough to fill `width` by `height` points. A page or document is drawn by macOS itself
    /// (Quick Look, in a program of its own), which runs none of its scripts and loads nothing from the internet.
    static func small(_ source: Source, width: CGFloat, height: CGFloat) async -> NSImage? {
        var key = "\(Int(width))|\(source.key)"
        if case .file(let path) = source {
            // Claude often writes the same file again.
            guard let changed = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date else { return nil }
            key += "|\(changed.timeIntervalSince1970)"
        }
        if let kept = cache.object(forKey: key as NSString) { return kept }
        var made: CGImage?
        switch source {
        case .data(let data, _):
            made = await Task.detached { CGImageSourceCreateWithData(data as CFData, nil).flatMap { reduced($0, max(width, height) * 4) } }.value
        case .file(let path):
            if ArtifactLink.isPicture(path) { made = await Task.detached { CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil).flatMap { reduced($0, max(width, height) * 4) } }.value }
            if made != nil { break }
            let request = QLThumbnailGenerator.Request(fileAt: URL(fileURLWithPath: path), size: CGSize(width: width * 2, height: width * 2), scale: 2, representationTypes: .thumbnail)
            made = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        }
        guard let made else { return nil }
        let image = NSImage(cgImage: made, size: .zero)
        cache.setObject(image, forKey: key as NSString)
        return image
    }

    private nonisolated static func reduced(_ source: CGImageSource, _ most: CGFloat) -> CGImage? {
        PictureRoom.isHuge(source) ? nil : CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                       kCGImageSourceThumbnailMaxPixelSize: most] as CFDictionary)
    }
}

/// A picture that came inside a message, saved so it can open beside the chat.
enum MessagePicture {
    static func file(_ data: Data, name: String) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Lanes pictures", isDirectory: true)
        try? AppPaths.ensurePrivateDirectory(folder)
        let file = folder.appendingPathComponent("message-\(name.filter { $0.isLetter || $0.isNumber || $0 == "-" }).png")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        return (try? PrivateFile.write(data, to: file)) == nil ? nil : file
    }
}
