import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers
import LanesCore

extension MessageFiles {
    /// The files' names as a message can hold them.
    static func paths(_ files: [URL]) -> [String] {
        let links = FileManager.default.temporaryDirectory.appendingPathComponent("Lanes files", isDirectory: true)
        return files.map { writable($0.path, links: links) }
    }
}

/// The files going with a message: small chips above the words, each with a way to take it off.
struct AttachmentChips: View {
    @Binding var files: [URL]

    var body: some View {
        FlowRow(spacing: 6) {
            ForEach(files, id: \.self) { file in
                AttachmentChip(file: file) { withAnimation(.easeOut(duration: 0.12)) { files.removeAll { $0 == file } } }
            }
        }
    }
}

/// One file: a picture shows itself, anything else its name.
struct AttachmentChip: View {
    let file: URL
    let remove: () -> Void
    @State private var thumbnail: NSImage?
    @State private var hovering = false
    private static let height: CGFloat = 40

    var body: some View {
        Group {
            if isPicture {
                ZStack {
                    Rectangle().fill(Theme.hover)
                    if let thumbnail { Image(nsImage: thumbnail).resizable().scaledToFill() } else { Image(systemName: "photo").foregroundStyle(Theme.inkTertiary) }
                }
                .frame(width: 52, height: Self.height)
                .clipShape(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    if hovering {
                        Button(action: remove) {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 16, height: 16).background(.black.opacity(0.65), in: Circle())
                        }
                        .buttonStyle(.plain).padding(3).help("Remove").accessibilityLabel("Remove \(name)")
                    }
                }
            } else {
                HStack(spacing: 7) {
                    Image(systemName: isFolder ? "folder" : "doc").font(.system(size: 13)).foregroundStyle(Theme.inkSecondary)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(name).font(.system(size: 12.5)).foregroundStyle(Theme.ink).lineLimit(1).truncationMode(.middle)
                        Text(kind).font(.system(size: 11)).foregroundStyle(Theme.inkTertiary).lineLimit(1)
                    }
                    Button(action: remove) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(hovering ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(Theme.inkTertiary))
                            .frame(width: 18, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Remove").accessibilityLabel("Remove \(name)")
                }
                .padding(.leading, 10).padding(.trailing, 5)
                .frame(height: Self.height)
                .frame(maxWidth: 220)
                .background(Theme.hover, in: RoundedRectangle(cornerRadius: Theme.smallRadius, style: .continuous))
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .onHover { hovering = $0 }
        .help(name)
        .task(id: file) { if isPicture { thumbnail = await Self.thumbnail(file) } }
        .accessibilityElement(children: .contain).accessibilityLabel(name)
    }

    private var isPasted: Bool { file.deletingLastPathComponent().lastPathComponent == "Lanes pictures" }
    private var name: String { !isPasted ? file.lastPathComponent : file.lastPathComponent.hasPrefix("screenshot") ? "Screenshot" : "Pasted picture" }
    private var isFolder: Bool { file.hasDirectoryPath || (try? file.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    private var isPicture: Bool { UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true }

    private var kind: String { isFolder ? "Folder" : file.pathExtension.isEmpty ? "File" : file.pathExtension.uppercased() + " file" }

    /// Small and made away from the main thread: the picture itself can be huge.
    private static func thumbnail(_ file: URL) async -> NSImage? {
        let picture = await Task.detached { () -> CGImage? in
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                                  kCGImageSourceThumbnailMaxPixelSize: 160] as CFDictionary)
        }.value
        return picture.map { NSImage(cgImage: $0, size: .zero) }
    }
}

/// Views in a row that carries on below when it's full.
struct FlowRow: Layout {
    var spacing: CGFloat = 8
    var centered = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal.width ?? .infinity, subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.minX + (centered ? ((bounds.width - row.width) / 2).rounded() : 0)
            for index in row.items {
                let size = subviews[index].sizeThatFits(.init(width: bounds.width, height: nil))
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .init(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private func rows(_ width: CGFloat, _ subviews: Subviews) -> [(items: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(items: [Int], width: CGFloat, height: CGFloat)] = []
        for (index, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.init(width: width, height: nil))
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1] = (last.items + [index], last.width + spacing + size.width, max(last.height, size.height))
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}
