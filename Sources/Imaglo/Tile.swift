import AppKit
import AVFoundation
import GalleryCore

final class Tile: NSCollectionViewItem {
    var url: URL? { current?.url }
    private(set) var thumbnail: CGImage?
    private(set) var cropTask: Task<Void, Never>?
    private(set) var animation: Task<Void, Never>?
    private var animate = false
    private var isVideo = false
    var videoRequest: ImageRequest? { isVideo && animate ? current : nil }
    private var movie: InlineMovie?
    private var flags: ImageFlags = []
    private var square = false
    static let key = NSUserInterfaceItemIdentifier("image")
    private var current: ImageRequest?
    private let surface = NSView()
    override var isSelected: Bool {
        didSet {
            surface.layer?.borderColor = NSColor.controlAccentColor.cgColor
            surface.layer?.borderWidth = isSelected ? 3 : 0
        }
    }
    private let photo = CALayer()
    private var badges: [CALayer] = []

    func setFlags(_ flags: ImageFlags) {
        self.flags = flags
        guard !badges.isEmpty || !flags.isEmpty || isVideo else { return }
        badges.forEach { $0.removeFromSuperlayer() }
        badges.removeAll()
        let symbols: [(Bool, String, NSColor)] = [
            (isVideo, movie?.playing == true ? "pause.fill" : "play.fill", .white),
            (flags.contains(.favorite), "star.fill", .systemYellow),
            (flags.contains(.uploaded), "checkmark", .white)
        ]
        for (show, symbol, color) in symbols where show {
            let badge = CALayer()
            badge.frame = CGRect(x: 6 + 24 * badges.count, y: 6, width: 20, height: 20)
            badge.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
            badge.cornerRadius = 10
            badge.contentsGravity = .center
            badge.contentsScale = surface.window?.backingScaleFactor ?? 2
            let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            badge.contents = icon?.withSymbolConfiguration(.init(paletteColors: [color]))
            surface.layer?.addSublayer(badge)
            badges.append(badge)
        }
    }

    override func loadView() {
        surface.wantsLayer = true
        surface.layer?.masksToBounds = true
        surface.layer?.cornerRadius = 6
        photo.frame = surface.bounds
        photo.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        photo.actions = ["contents": NSNull(), "contentsGravity": NSNull()]
        surface.layer?.addSublayer(photo)
        view = surface
    }

    func crop(_ square: Bool) {
        self.square = square
        cropTask?.cancel()
        cropTask = nil
        photo.contents = thumbnail
        photo.contentsGravity = square ? .resizeAspectFill : .resizeAspect
        movie?.layer.videoGravity = square ? .resizeAspectFill : .resizeAspect
        guard square, let thumbnail, thumbnail.width != thumbnail.height, let request = current,
              !FolderMedia.gifs.includes(request.url) else { return }
        cropTask = Task(priority: .utility) { [weak self] in
            guard let crop = await FaceFocus.shared.square(thumbnail),
                  let self, self.square, current?.accepts(request, cancelled: Task.isCancelled) == true else { return }
            photo.contents = crop
        }
    }

    func toggleVideo() {
        guard let request = videoRequest else { return }
        if let movie {
            movie.toggle()
        } else {
            movie = InlineMovie(url: request.url, above: photo, square: square) { [weak self] in
                guard let self, self.current == request else { return }
                self.detachMovie()?.stop()
                self.surface.toolTip = "動画を再生できませんでした"
            }
            surface.toolTip = request.url.lastPathComponent
        }
        setFlags(flags)
    }

    func detachMovie() -> MoviePlayback? {
        guard let movie else { return nil }
        self.movie = nil
        if isVideo { setFlags(flags) }
        return movie.detach()
    }

    func setAnimation(_ enabled: Bool) {
        animate = enabled
        movie?.suspended = !enabled
        animation?.cancel()
        animation = nil
        guard enabled, let request = current, thumbnail != nil, FolderMedia.gifs.includes(request.url) else { return }
        animation = Task(priority: .utility) { [weak self] in
            _ = await GIFPlayback.play(request.url, maxPixels: 640, visible: {
                guard let surface = self?.surface, let window = surface.window else { return false }
                return window.occlusionState.contains(.visible) && !surface.visibleRect.isEmpty &&
                    !surface.isHiddenOrHasHiddenAncestor
            }) { frame in
                guard let self, self.current?.accepts(request, cancelled: Task.isCancelled) == true else { return }
                self.photo.contents = frame
            }
        }
    }

    func show(_ url: URL, square: Bool, thumbnail: CGImage? = nil, animate: Bool = true,
              measured: @escaping (URL, CGFloat) -> Void) {
        _ = view
        clear()
        self.square = square
        self.animate = animate
        isVideo = FolderMedia.videos.includes(url)
        surface.setAccessibilityLabel(url.lastPathComponent)
        surface.toolTip = url.lastPathComponent
        let request = ImageRequest(url)
        current = request
        if let thumbnail {
            self.thumbnail = thumbnail
            crop(square)
            setAnimation(animate)
            return
        }
        loadThumbnail(request, measured: measured)
    }

    func refresh(measured: @escaping (URL, CGFloat) -> Void) {
        guard let current else { return }
        detachMovie()?.stop()
        ThumbnailQueue.shared.cancel(current)
        cropTask?.cancel()
        animation?.cancel()
        // The layer keeps the old pixels until the replacement is ready. Don't
        // transfer stale pixels to a different tile if the order changes meanwhile.
        thumbnail = nil
        let request = ImageRequest(current.url)
        self.current = request
        loadThumbnail(request, measured: measured)
    }

    private func loadThumbnail(_ request: ImageRequest, measured: @escaping (URL, CGFloat) -> Void) {
        ThumbnailQueue.shared.enqueue(request) { [weak self] image in
            guard let self, current?.accepts(request, cancelled: Task.isCancelled) == true else { return }
            self.thumbnail = image
            crop(self.square)
            setAnimation(self.animate)
            if let image { measured(request.url, CGFloat(image.height) / CGFloat(image.width)) }
        }
    }

    func clear() {
        isVideo = false
        detachMovie()?.stop()
        setAnimation(false)
        setFlags([])
        cropTask?.cancel()
        cropTask = nil
        if let current { ThumbnailQueue.shared.cancel(current) }
        current = nil
        thumbnail = nil
        photo.contents = nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        clear()
    }

    deinit { animation?.cancel() }
}
