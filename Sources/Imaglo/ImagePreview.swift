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
    let actions: ImageActions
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
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 8) {
                    if let transfer = actions.transfer {
                        Button("画像をコピー", systemImage: "doc.on.doc") { transfer.copy([url]) }
                            .buttonStyle(.plain).labelStyle(.iconOnly).font(.title2)
                            .foregroundStyle(.white).padding(7).background(.black.opacity(0.55), in: Circle())
                            .keyboardShortcut("c").help("画像をコピー")
                    }
                    Button("お気に入り", systemImage: actions.marks.flags[url]?.contains(.favorite) == true ? "star.fill" : "star") {
                        actions.mark(.favorite, [url])
                    }
                    .buttonStyle(.plain).labelStyle(.iconOnly).font(.title2)
                    .foregroundStyle(.yellow).padding(7).background(.black.opacity(0.55), in: Circle())
                    .help("お気に入りを切り替え")
                }.padding(12)
            }
            .copyFeedback(actions.transfer)
            .contextMenu {
                ForEach(actions.commands(for: [url]), id: \.title) { command in
                    Button(command.title, systemImage: command.symbol) {
                        command.perform()
                        if command.dismissPreview { dismiss() }
                    }
                }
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
