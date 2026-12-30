import SwiftUI
import ImageIO
import GalleryCore

// The sheet keeps one identity while its media changes. Each grid already has
// the exact order to browse, including filters, shuffles and horizontal rows.
@MainActor @Observable
final class PreviewTarget: Identifiable {
    private(set) var url: URL
    private(set) var movie: MoviePlayback?
    private weak var grid: GalleryCollectionView?
    private var index: Int
    private let original: URL

    init(url: URL, movie: MoviePlayback? = nil, grid: GalleryCollectionView? = nil, index: Int = 0) {
        self.url = url
        self.movie = movie
        self.grid = grid
        self.index = index
        original = url
    }

    private func currentIndex(in files: [URL]) -> Int? {
        if files.indices.contains(index), files[index] == url { return index }
        return files.firstIndex(of: url)
    }

    func move(forward: Bool) {
        guard let files = grid?.displayedFiles else { return }
        // Removing the current favorite shifts its successor into the same slot.
        let next: Int
        if let current = currentIndex(in: files) {
            next = current + (forward ? 1 : -1)
        } else {
            next = min(index, files.count) - (forward ? 0 : 1)
        }
        guard files.indices.contains(next) else { return }
        index = next
        movie = nil
        url = files[next]
    }

    func returnToGrid() {
        guard let grid, let files = grid.displayedFiles,
              !grid.isHiddenOrHasHiddenAncestor else { return }
        grid.window?.makeFirstResponder(grid)
        guard url != original, let item = currentIndex(in: files) else { return }
        grid.layoutSubtreeIfNeeded()
        let path = IndexPath(item: item, section: 0)
        if let frame = grid.collectionViewLayout?.layoutAttributesForItem(at: path)?.frame {
            grid.scrollToVisible(frame)
        }
    }
}

enum PreviewDecoder {
    nonisolated static func load(_ url: URL, maxPixels: Int) async -> CGImage? {
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return frame(source, index: 0, maxPixels: maxPixels)
    }

    static func frame(_ source: CGImageSource, index: Int, maxPixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }
}

struct ImagePreview: View {
    let target: PreviewTarget
    let actions: ImageActions
    @State private var trashURL: URL?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var scale

    var body: some View {
        let url = target.url
        let video = FolderMedia.videos.includes(url)
        GeometryReader { geometry in
            let pixels = max(1, Int(max(geometry.size.width, geometry.size.height) * scale))
            ZStack {
                Color.black
                if video {
                    MoviePreview(target: target)
                } else {
                    PreviewImage(url: url, pixels: pixels, scale: scale)
                }
            }
            .id(url)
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
                        let title = video ? "ファイルをコピー" : "画像をコピー"
                        Button(title, systemImage: "doc.on.doc") { transfer.copy([url]) }
                            .buttonStyle(.plain).labelStyle(.iconOnly).font(.title2)
                            .foregroundStyle(.white).padding(7).background(.black.opacity(0.55), in: Circle())
                            .keyboardShortcut("c").help(title)
                    }
                    let favorite = actions.marks.flags[url]?.contains(.favorite) == true
                    let title = favorite ? "お気に入りから削除" : "お気に入りに追加"
                    Button(title, systemImage: favorite ? "star.fill" : "star") {
                        actions.mark(.favorite, [url])
                    }
                    .buttonStyle(.plain).labelStyle(.iconOnly).font(.title2)
                    .foregroundStyle(favorite ? Color.yellow : .white).padding(7)
                    .background(.black.opacity(0.55), in: Circle()).help(title)
                    Button("ゴミ箱に入れる", systemImage: "trash") { trashURL = url }
                        .buttonStyle(.plain).labelStyle(.iconOnly).font(.title2)
                        .foregroundStyle(.white).padding(7).background(.black.opacity(0.55), in: Circle())
                        .help("ゴミ箱に入れる")
                }.padding(12)
            }
            .copyFeedback(actions.transfer)
            .modifier(TrashConfirmation(url: $trashURL) { moved in
                if target.url == moved { dismiss() }
            })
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
                if video { return .ignored }
                dismiss()
                return .handled
            }
        }
        .background(PreviewKeys(target: target))
        .onDisappear { target.returnToGrid() }
    }
}

private struct PreviewImage: View {
    let url: URL
    let pixels: Int
    let scale: CGFloat
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(image, scale: scale, label: Text(url.lastPathComponent))
                    .resizable().scaledToFit()
            } else if failed {
                ContentUnavailableView("画像を開けませんでした", systemImage: "photo")
            } else {
                ProgressView()
            }
        }
        .task(id: pixels) {
            if FolderMedia.gifs.includes(url) {
                let success = await GIFPlayback.play(url, target: .preview(pixels)) { frame in
                    if !Task.isCancelled { image = frame }
                }
                if !Task.isCancelled { failed = !success }
                return
            }
            let result = await PreviewDecoder.load(url, maxPixels: pixels)
            guard !Task.isCancelled else { return }
            image = result
            failed = result == nil
        }
    }
}

// The native player can take focus. Match only unmodified arrows in this sheet.
struct PreviewKeys: NSViewRepresentable {
    let target: PreviewTarget

    final class Region: NSView {
        var target: PreviewTarget?
        var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func handle(_ event: NSEvent) -> Bool {
            guard let target, let window, event.window === window, window.attachedSheet == nil,
                  !isHiddenOrHasHiddenAncestor,
                  event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty else { return false }
            switch event.specialKey {
            case .leftArrow: target.move(forward: false)
            case .rightArrow: target.move(forward: true)
            default: return false
            }
            return true
        }
    }

    func makeNSView(context: Context) -> Region {
        let view = Region()
        view.target = target
        view.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view] event in
            view?.handle(event) == true ? nil : event
        }
        return view
    }

    func updateNSView(_ view: Region, context: Context) { view.target = target }

    static func dismantleNSView(_ view: Region, coordinator: ()) {
        if let monitor = view.monitor { NSEvent.removeMonitor(monitor) }
        view.monitor = nil
        view.target = nil
    }
}
