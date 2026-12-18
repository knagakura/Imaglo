import SwiftUI
import ImageIO

struct PreviewTarget: Identifiable {
    let url: URL
    var id: URL { url }
}

enum PreviewDecoder {
    nonisolated static func load(_ url: URL, maxPixels: Int) async -> CGImage? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

struct ImagePreview: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        GeometryReader { geometry in
            let pixels = max(1, Int(max(geometry.size.width, geometry.size.height) * scale))
            ZStack {
                Color.black
                if let image {
                    Image(image, scale: scale, label: Text(url.lastPathComponent))
                        .resizable().scaledToFit()
                } else if failed {
                    ContentUnavailableView("画像を開けませんでした", systemImage: "photo")
                } else {
                    ProgressView()
                }
            }
            .overlay(alignment: .topLeading) {
                Button("閉じる", systemImage: "xmark.circle.fill") { dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(.plain).font(.title)
                    .symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.65))
                    .help("閉じる").keyboardShortcut(.cancelAction)
                    .padding(12)
            }
            .environment(\.colorScheme, .dark)
            .focusable().focusEffectDisabled()
            .onKeyPress(.space, phases: .down) { _ in
                dismiss()
                return .handled
            }
            .task(id: pixels) {
                let result = await PreviewDecoder.load(url, maxPixels: pixels)
                guard !Task.isCancelled else { return }
                image = result
                failed = result == nil
            }
        }
    }
}
