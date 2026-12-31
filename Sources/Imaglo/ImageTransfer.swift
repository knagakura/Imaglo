import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import GalleryCore

@MainActor @Observable
final class ImageTransfer {
    private let board: NSPasteboard
    private var pending: Task<Void, Never>?
    private(set) var message: String?

    init(board: NSPasteboard = .general) { self.board = board }

    func copy(_ urls: [URL], asFiles: Bool = false) {
        guard !urls.isEmpty else { return }
        pending?.cancel()
        let version = board.changeCount
        message = nil
        pending = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let objects: [NSPasteboardWriting]
            if !asFiles, urls.count == 1, let url = urls.first, !FolderMedia.videos.includes(url) {
                let payload = await Self.readOriginal(url)
                guard !Task.isCancelled else { return }
                if let payload {
                    let item = NSPasteboardItem()
                    item.setData(payload.original, forType: .init(payload.type))
                    item.setData(payload.tiff, forType: .tiff)
                    objects = [item]
                } else {
                    objects = []
                }
            } else {
                objects = urls.map { $0 as NSURL }
            }

            guard !Task.isCancelled, let self else { return }
            // Never overwrite a newer copy from another window or application.
            guard board.changeCount == version else { return }
            var success = false
            if !objects.isEmpty {
                board.clearContents()
                success = board.writeObjects(objects)
            }
            let confirmation = asFiles ? "\(urls.count.formatted())件のファイルをコピーしました" : "コピーしました"
            message = success ? confirmation : "コピーできませんでした"
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { message = nil }
        }
    }

    private nonisolated static func readOriginal(_ url: URL) async -> (type: String, original: Data, tiff: Data)? {
        guard !Task.isCancelled, let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        if type as String == UTType.tiff.identifier { return (type as String, data, data) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ]
        let buffer = NSMutableData()
        guard !Task.isCancelled, let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let destination = CGImageDestinationCreateWithData(buffer, UTType.tiff.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return (type as String, data, buffer as Data)
    }
}

extension View {
    func copyFeedback(_ transfer: ImageTransfer?) -> some View {
        overlay(alignment: .bottom) {
            if let message = transfer?.message {
                Text(message).font(.callout).padding(.horizontal, 14).padding(.vertical, 7)
                    .background(.regularMaterial, in: Capsule())
                    .padding().allowsHitTesting(false)
            }
        }
    }
}
