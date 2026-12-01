import SwiftUI
import AppKit
import ImageIO

/// Renders an image attachment as a downsampled thumbnail. Decoding
/// happens off the main thread via ImageIO with a bounded pixel size, so
/// a 12 MP photo never allocates a full-size bitmap just to draw a bubble.
struct AttachmentThumbnailView: View {
    let url: URL
    var maxDimension: CGFloat = 280

    @State private var thumbnail: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: maxDimension, maxHeight: maxDimension)
            } else if failed {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary)
                    .frame(width: 160, height: 110)
                    .overlay {
                        Image(systemName: "photo")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                    }
            } else {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.quaternary)
                    .frame(width: 160, height: 110)
                    .overlay { ProgressView().controlSize(.small) }
            }
        }
        .task(id: url) {
            // 2× the display size so the thumbnail stays sharp on Retina.
            thumbnail = await Self.load(url: url, maxPixelSize: Int(maxDimension * 2))
            failed = thumbnail == nil
        }
    }

    /// `NSImage` isn't `Sendable`; the decoded image is handed back from
    /// the background task in a box and only used on the main actor.
    private struct DecodedImage: @unchecked Sendable { let image: NSImage? }

    private static func load(url: URL, maxPixelSize: Int) async -> NSImage? {
        await Task.detached(priority: .utility) { () -> DecodedImage in
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            else { return DecodedImage(image: nil) }
            return DecodedImage(image: NSImage(cgImage: cgImage,
                                               size: NSSize(width: cgImage.width, height: cgImage.height)))
        }.value.image
    }
}
