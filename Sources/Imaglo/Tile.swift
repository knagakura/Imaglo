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
    private var thumbnails = ThumbnailQueue.shared
    private let surface = TileSurface()
    var size: TileSize = .medium {
        didSet {
            guard oldValue != size, let current else { return }
            surface.bind(current, video: isVideo, size: size)
        }
    }
    override var isSelected: Bool {
        didSet {
            surface.layer?.borderColor = NSColor.controlAccentColor.cgColor
            surface.layer?.borderWidth = isSelected ? 3 : 0
        }
    }
    private let photo = CALayer()

    convenience init(thumbnails: ThumbnailQueue) {
        self.init(nibName: nil, bundle: nil)
        self.thumbnails = thumbnails
    }

    private func accepts(_ request: ImageRequest) -> Bool {
        current?.accepts(request, cancelled: Task.isCancelled) == true
    }

    func setFlags(_ flags: ImageFlags) {
        self.flags = flags
        surface.updateFavorite(flags.contains(.favorite))
        guard !surface.badges.isEmpty || flags.contains(.uploaded) || isVideo else { return }
        surface.badges.forEach { $0.removeFromSuperlayer() }
        surface.badges.removeAll()
        let symbols: [(Bool, String, NSColor)] = [
            (isVideo, movie?.playing == true ? "pause.fill" : "play.fill", .white),
            (flags.contains(.uploaded), "checkmark", .white)
        ]
        for (show, symbol, color) in symbols where show {
            let badge = CALayer()
            badge.backgroundColor = NSColor.black.withAlphaComponent(0.65).cgColor
            badge.contentsGravity = .center
            badge.contentsScale = surface.window?.backingScaleFactor ?? 2
            let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            let style = NSImage.SymbolConfiguration(pointSize: 10, weight: .semibold)
                .applying(.init(paletteColors: [color]))
            badge.contents = icon?.withSymbolConfiguration(style)
            surface.layer?.addSublayer(badge)
            surface.badges.append(badge)
        }
        surface.needsLayout = true
    }

    override func loadView() {
        surface.wantsLayer = true
        surface.layer?.masksToBounds = true
        surface.layer?.cornerRadius = 6
        photo.frame = surface.bounds
        photo.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        photo.actions = ["contents": NSNull(), "contentsGravity": NSNull()]
        surface.layer?.addSublayer(photo)
        surface.installButtons(target: self, action: #selector(performAction(_:)))
        view = surface
    }

    @objc private func performAction(_ button: TileButton) {
        guard button.isCurrent, button.request == current, let url,
              let grid = collectionView as? GalleryCollectionView,
              let actions = grid.actions(for: self) else { return }
        switch button {
        case surface.copyButton: actions.transfer?.copy([url])
        case surface.favoriteButton: actions.mark(.favorite, [url])
        case surface.trashButton: actions.requestTrash?(url)
        default: break
        }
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
                  let self, self.square, accepts(request) else { return }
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

    private func stopAnimation() {
        guard let animation else { return }
        animation.cancel()
        self.animation = nil
        photo.removeAnimation(forKey: GIFPlayback.loopKey)
    }

    func setAnimation(_ enabled: Bool) {
        animate = enabled
        movie?.suspended = !enabled
        stopAnimation()
        guard let request = current, let poster = thumbnail, FolderMedia.gifs.includes(request.url) else { return }
        guard enabled else {
            photo.contents = thumbnail
            return
        }
        animation = Task(priority: .utility) { [weak self] in
            _ = await GIFPlayback.play(request.url, target: .tile { [weak self] in
                guard let self, accepts(request) else { return nil }
                guard let window = surface.window,
                      window.occlusionState.contains(.visible), !surface.visibleRect.isEmpty,
                      !surface.isHiddenOrHasHiddenAncestor else {
                    // A clipped horizontal row can remain mounted after it leaves the viewport.
                    if photo.contents as AnyObject? !== poster { photo.contents = poster }
                    return nil
                }
                return Self.gifPixels(size: surface.bounds.size, scale: window.backingScaleFactor,
                                      image: poster, square: square)
            }, poster: poster, layer: self?.photo) { frame in
                guard let self, self.accepts(request) else { return }
                self.photo.contents = frame
            }
        }
    }

    static func gifPixels(size: CGSize, scale: CGFloat, image: CGImage, square: Bool) -> Int {
        let x = size.width / CGFloat(image.width), y = size.height / CGFloat(image.height)
        let factor = square ? max(x, y) : min(x, y)
        return max(1, Int(ceil(CGFloat(max(image.width, image.height)) * factor * scale)))
    }

    func show(_ url: URL, square: Bool, thumbnail: CGImage? = nil, animate: Bool = true,
              snapshotID: UUID? = nil, measured: @escaping (URL, CGFloat) -> Void) {
        _ = view
        clear()
        self.square = square
        self.animate = animate
        isVideo = FolderMedia.videos.includes(url)
        surface.setAccessibilityLabel(url.lastPathComponent)
        surface.toolTip = url.lastPathComponent
        beginRequest(url, retained: thumbnail, snapshotID: snapshotID, measured: measured)
    }

    func refresh(snapshotID: UUID? = nil, measured: @escaping (URL, CGFloat) -> Void) {
        guard let url else { return }
        // Keep the old layer visible, but don't offer stale pixels to a reordered slot.
        endRequest()
        beginRequest(url, retained: nil, snapshotID: snapshotID, measured: measured)
    }

    private func beginRequest(_ url: URL, retained: CGImage?, snapshotID: UUID?,
                              measured: @escaping (URL, CGFloat) -> Void) {
        let request = ImageRequest(url)
        current = request
        surface.bind(request, video: isVideo, size: size)
        if let retained {
            display(retained)
            return
        }
        thumbnails.enqueue(request, snapshotID: snapshotID) { [weak self] image in
            guard let self, accepts(request) else { return }
            display(image)
            if let image { measured(url, CGFloat(image.height) / CGFloat(image.width)) }
        }
    }

    private func display(_ image: CGImage?) {
        thumbnail = image
        crop(square)
        setAnimation(animate)
    }

    private func endRequest() {
        guard let request = current else { return }
        current = nil
        surface.bind(nil, video: false, size: size)
        thumbnails.cancel(request)
        if let thumbnail { thumbnails.discardGIFPoster(request.url, matching: thumbnail) }
        cropTask?.cancel()
        cropTask = nil
        stopAnimation()
        detachMovie()?.stop()
        thumbnail = nil
    }

    func clear() {
        isVideo = false
        animate = false
        endRequest()
        setFlags([])
        photo.contents = nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        clear()
    }

    deinit {
        animation?.cancel()
        cropTask?.cancel()
    }
}
