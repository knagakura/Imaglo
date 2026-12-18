import SwiftUI
import GalleryCore
import QuickLookThumbnailing
import AVFoundation

// Release the original events to NSCollectionView for drags, modified clicks and previews.
final class VideoClick: NSGestureRecognizer {
    private var pressed: ImageRequest?
    private var start = CGPoint.zero

    override func reset() {
        pressed = nil
        super.reset()
    }

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        pressed = nil
        guard event.clickCount == 1,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
              let grid = view as? GalleryCollectionView,
              let path = grid.indexPathForItem(at: grid.convert(event.locationInWindow, from: nil)),
              let tile = grid.item(at: path) as? Tile, let request = tile.videoRequest else {
            state = .failed
            return
        }
        pressed = request
        start = event.locationInWindow
    }

    override func mouseDragged(with event: NSEvent) {
        super.mouseDragged(with: event)
        let point = event.locationInWindow
        if max(abs(point.x - start.x), abs(point.y - start.y)) >= 4 {
            pressed = nil
            state = .failed
        }
    }

    override func mouseUp(with event: NSEvent) {
        super.mouseUp(with: event)
        guard let pressed, let grid = view as? GalleryCollectionView else { return }
        self.pressed = nil
        state = .ended
        grid.clickVideo(pressed, at: grid.convert(event.locationInWindow, from: nil))
    }
}

final class GalleryCollectionView: NSCollectionView {
    private var drag: (number: Int, indices: IndexSet)?
    private let insertionLine = CALayer()
    private var lastPress: (path: IndexPath, selection: Set<IndexPath>)?

    func beginReorder(number: Int, indices: IndexSet) {
        endReorder()
        guard (dataSource as? CollectionGrid.Source)?.model.canReorder != false else { return }
        drag = (number, indices)
    }

    func endReorder(number: Int? = nil) {
        if let number, number != drag?.number { return }
        drag = nil
        lastPress = nil
        insertionLine.removeFromSuperlayer()
    }

    private func target(at point: CGPoint) -> (index: Int, line: CGRect)? {
        guard visibleRect.contains(point) else { return nil }
        // Prefer the cell under the pointer, including the nearest edge in a gutter.
        var nearest: (distance: CGFloat, index: Int, line: CGRect)?
        for item in visibleItems() {
            guard let index = indexPath(for: item)?.item else { continue }
            let frame = item.view.frame
            let dx = max(0, frame.minX - point.x, point.x - frame.maxX)
            let dy = max(0, frame.minY - point.y, point.y - frame.maxY)
            let distance = dx * dx + dy * dy
            if let nearest, nearest.distance <= distance { continue }
            let after = point.x >= frame.midX
            let x = after ? frame.maxX - 3 : frame.minX
            nearest = (distance, index + (after ? 1 : 0),
                       CGRect(x: x, y: frame.minY, width: 3, height: frame.height))
        }
        guard let nearest else { return nil }
        return (nearest.index, nearest.line)
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard drag?.number == sender.draggingSequenceNumber else { return [] }
        if let event = NSApp.currentEvent, event.type == .leftMouseDragged,
           event.window === window { autoscroll(with: event) }
        guard let target = target(at: convert(sender.draggingLocation, from: nil)) else {
            insertionLine.removeFromSuperlayer()
            return []
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        insertionLine.backgroundColor = NSColor.controlAccentColor.cgColor
        insertionLine.frame = target.line
        insertionLine.zPosition = 1
        if insertionLine.superlayer == nil { layer?.addSublayer(insertionLine) }
        CATransaction.commit()
        return .move
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if let sender, sender.draggingSequenceNumber != drag?.number { return }
        insertionLine.removeFromSuperlayer()
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        drag?.number == sender.draggingSequenceNumber
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        finishReorder(number: sender.draggingSequenceNumber, at: convert(sender.draggingLocation, from: nil))
    }

    func finishReorder(number: Int, at point: CGPoint) -> Bool {
        guard let drag, drag.number == number else { return false }
        defer { endReorder() }
        guard let target = target(at: point), let source = dataSource as? CollectionGrid.Source,
              source.model.canReorder else { return false }
        let files = source.model.files
        let result = ManualOrder.move(files, selected: drag.indices, before: target.index)
        if result != files { source.model.commit(result) }
        return true
    }

    override func cancelOperation(_ sender: Any?) {
        lastPress = nil
        if drag != nil {
            endReorder()
        } else if !selectionIndexPaths.isEmpty {
            deselectAll(sender)
        } else {
            (dataSource as? CollectionGrid.Source)?.model.actions.exitShuffle?()
        }
    }

    private func currentTile(at path: IndexPath) -> Tile? {
        guard drag == nil, let source = dataSource as? CollectionGrid.Source,
              source.model.files.indices.contains(path.item),
              let tile = item(at: path) as? Tile, let url = tile.url,
              url == source.model.files[path.item] else { return nil }
        return tile
    }

    fileprivate func clickVideo(_ pressed: ImageRequest, at point: CGPoint) {
        guard let path = indexPathForItem(at: point),
              let tile = currentTile(at: path), tile.videoRequest == pressed else { return }
        window?.makeFirstResponder(self)
        lastPress = (path, selectionIndexPaths)
        selectionIndexPaths = [path]
        tile.toggleVideo()
    }

    @discardableResult
    func preview(at path: IndexPath) -> Bool {
        guard let source = dataSource as? CollectionGrid.Source,
              let tile = currentTile(at: path), let url = tile.url else { return false }
        source.model.preview(PreviewTarget(url: url, movie: tile.detachMovie(), grid: self, index: path.item))
        return true
    }

    override func mouseDown(with event: NSEvent) {
        let path = indexPathForItem(at: convert(event.locationInWindow, from: nil))
        if event.clickCount == 2, event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           let path, currentTile(at: path) != nil {
            // The first click may already have collapsed a multiple selection.
            if let lastPress, lastPress.path == path, lastPress.selection.contains(path),
               lastPress.selection.count > 1, selectionIndexPaths == [path] {
                selectionIndexPaths = lastPress.selection
            }
            if preview(at: path) { return }
        }
        lastPress = path.map { ($0, selectionIndexPaths) }
        super.mouseDown(with: event)
    }

    private var primarySelection: IndexPath? {
        if let path = lastPress?.path, selectionIndexPaths.contains(path) { return path }
        return selectionIndexPaths.min()
    }

    var selectedFiles: [URL] {
        guard let source = dataSource as? CollectionGrid.Source else { return [] }
        let files = source.model.files
        return selectionIndexPaths.sorted().compactMap { files.indices.contains($0.item) ? files[$0.item] : nil }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard let source = dataSource as? CollectionGrid.Source,
              let path = indexPathForItem(at: convert(event.locationInWindow, from: nil)),
              let tile = item(at: path) as? Tile, source.model.files.indices.contains(path.item),
              tile.url == source.model.files[path.item] else { return nil }
        window?.makeFirstResponder(self)
        if !selectionIndexPaths.contains(path) { selectionIndexPaths = [path] }
        let menu = NSMenu()
        for command in source.model.actions.commands(for: selectedFiles) {
            let item = menu.addItem(withTitle: command.title, action: #selector(runCommand(_:)), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
            item.representedObject = command
        }
        return menu
    }

    @objc private func runCommand(_ item: NSMenuItem) {
        (item.representedObject as? ImageCommand)?.perform()
    }

    @objc func copy(_ sender: Any?) {
        (dataSource as? CollectionGrid.Source)?.model.actions.transfer?.copy(selectedFiles)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            cancelOperation(self)
        } else if event.charactersIgnoringModifiers == "f",
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  let source = dataSource as? CollectionGrid.Source, !selectionIndexPaths.isEmpty {
            if !event.isARepeat { source.model.actions.mark(.favorite, selectedFiles) }
        } else if event.charactersIgnoringModifiers == " ",
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  let path = primarySelection, preview(at: path) {
            return
        } else {
            super.keyDown(with: event)
        }
    }
}

struct CollectionGrid: NSViewRepresentable {
    let files: [URL]
    let size: TileSize
    let square: Bool
    var horizontal = false
    var position = ScrollOffset()
    var preview: (PreviewTarget) -> Void = { _ in }
    var actions = ImageActions()
    var canReorder = true
    var chatPull: ((PullToRefresh.Phase, CGFloat) -> Void)?
    var allowsPlayback = true
    var snapshot: GalleryLoad.Snapshot?
    let commit: ([URL]) -> Void

    private var rowSpacing: CGFloat { square ? 10 : 8 }

    private func makeLayout() -> NSCollectionViewLayout {
        if !horizontal && !square { return MasonryLayout() }
        let layout = GridLayout()
        layout.scrollDirection = horizontal ? .horizontal : .vertical
        if horizontal { layout.minimumInteritemSpacing = rowSpacing }
        return layout
    }

    func makeCoordinator() -> Source { Source(self) }

    func makeNSView(context: Context) -> NSScrollView {
        makeScrollView(source: context.coordinator)
    }

    func makeScrollView(source: Source) -> NSScrollView {
        let scroll = RestoringScrollView()
        scroll.hasVerticalScroller = !horizontal
        scroll.hasHorizontalScroller = horizontal
        if !horizontal { scroll.verticalScrollElasticity = .allowed }
        scroll.restore = position.point
        let grid = GalleryCollectionView(frame: scroll.contentView.bounds)
        position.grid = grid
        grid.autoresizingMask = horizontal ? [.height] : [.width]
        grid.collectionViewLayout = makeLayout()
        grid.register(Tile.self, forItemWithIdentifier: Tile.key)
        grid.wantsLayer = true
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        if horizontal {
            let pan = ChatRowPan(target: nil, action: nil)
            pan.delaysPrimaryMouseButtonEvents = true
            grid.addGestureRecognizer(pan)
        } else {
            let click = VideoClick(target: nil, action: nil)
            click.delaysPrimaryMouseButtonEvents = true
            grid.addGestureRecognizer(click)
        }
        grid.registerForDraggedTypes([.fileURL])
        grid.setDraggingSourceOperationMask(.move, forLocal: true)
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        grid.dataSource = source
        grid.delegate = source
        scroll.documentView = grid
        return scroll
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Source) {
        if (scroll as? RestoringScrollView)?.restore == nil {
            coordinator.model.position.point = scroll.contentView.bounds.origin
        }
        if let grid = scroll.documentView as? GalleryCollectionView {
            grid.endReorder()
            for case let tile as Tile in grid.visibleItems() { tile.clear() }
        }
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self, in: scroll)
    }

    private func updateLayout(from previous: CollectionGrid, in grid: NSCollectionView) {
        if previous.square != square {
            if horizontal {
                (grid.collectionViewLayout as? GridLayout)?.minimumInteritemSpacing = rowSpacing
                grid.collectionViewLayout?.invalidateLayout()
            } else {
                grid.collectionViewLayout = makeLayout()
            }
            for case let tile as Tile in grid.visibleItems() { tile.crop(square) }
        } else if previous.size != size {
            grid.collectionViewLayout?.invalidateLayout()
        }
    }

    @MainActor final class Source: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
        var model: CollectionGrid
        private var retained = [URL: CGImage]()
        init(_ model: CollectionGrid) { self.model = model }

        func update(_ next: CollectionGrid, in scroll: NSScrollView) {
            guard let grid = scroll.documentView as? NSCollectionView else { return }
            let previous = model
            if previous.canReorder && !next.canReorder { (grid as? GalleryCollectionView)?.endReorder() }
            if let snapshot = next.snapshot, snapshot.id != previous.snapshot?.id {
                retained.removeAll()
                for case let tile as Tile in grid.visibleItems() {
                    guard let url = tile.url,
                          tile.thumbnail == nil || snapshot.needsUpdate(url, since: previous.snapshot) else { continue }
                    tile.refresh { [weak self, weak grid] url, ratio in
                        if let grid { self?.measure(url, ratio: ratio, grid: grid) }
                    }
                }
            }
            if previous.files == next.files {
                model = next
            } else {
                (grid as? GalleryCollectionView)?.endReorder()
                let selected = Set(grid.selectionIndexPaths.compactMap {
                    previous.files.indices.contains($0.item) ? previous.files[$0.item] : nil
                })
                model = next
                // Keep AppKit's slots in place. Moving items in a batch can evict even
                // untouched cells. Transfer the decoded images before rebinding any slot.
                let visible = grid.visibleItems().compactMap { $0 as? Tile }
                var decoded: [URL: CGImage] = [:]
                for tile in visible {
                    if let url = tile.url, let image = tile.thumbnail { decoded[url] = image }
                }
                if previous.files.count == next.files.count {
                    for tile in visible {
                        guard let path = grid.indexPath(for: tile) else { continue }
                        let url = next.files[path.item]
                        if tile.url != url { bind(tile, url: url, in: grid, thumbnail: decoded[url]) }
                    }
                    if !next.square {
                        grid.collectionViewLayout?.invalidateLayout()
                    }
                } else {
                    // AppKit may ask for replacement cells on its next layout pass.
                    // Only carry over the last viewport, keyed by file rather than slot.
                    retained = decoded
                    grid.reloadData()
                }
                grid.selectionIndexPaths = Set(next.files.indices.compactMap {
                    selected.contains(next.files[$0]) ? IndexPath(item: $0, section: 0) : nil
                })
            }
            next.updateLayout(from: previous, in: grid)
            if previous.allowsPlayback != next.allowsPlayback {
                for case let tile as Tile in grid.visibleItems() { tile.setAnimation(next.allowsPlayback) }
            }
            if previous.actions.marks.revision != next.actions.marks.revision {
                for case let tile as Tile in grid.visibleItems() {
                    if let url = tile.url { tile.setFlags(next.actions.marks.flags[url] ?? []) }
                }
            }
        }

        var ratios = [URL: CGFloat]()
        private var pendingLayout: Task<Void, Never>?

        private func measure(_ url: URL, ratio: CGFloat, grid: NSCollectionView) {
            guard ratios[url] != ratio else { return }
            ratios[url] = ratio
            guard !model.square, pendingLayout == nil else { return }
            pendingLayout = Task { [weak self, weak grid] in
                try? await Task.sleep(for: .milliseconds(50))
                guard let self else { return }
                pendingLayout = nil
                guard !model.square else { return }
                grid?.collectionViewLayout?.invalidateLayout()
            }
        }

        func collectionView(_ grid: NSCollectionView, canDragItemsAt paths: Set<IndexPath>,
                            with event: NSEvent) -> Bool {
            if model.horizontal, let scroll = grid.enclosingScrollView as? RestoringScrollView,
               event.timestamp < scroll.dragAllowedAfter { return false }
            return !paths.isEmpty && paths.allSatisfy { model.files.indices.contains($0.item) }
        }

        func collectionView(_ grid: NSCollectionView, pasteboardWriterForItemAt path: IndexPath) -> NSPasteboardWriting? {
            model.files[path.item] as NSURL
        }

        func collectionView(_ grid: NSCollectionView, draggingSession session: NSDraggingSession,
                            willBeginAt point: NSPoint, forItemsAt paths: Set<IndexPath>) {
            (grid as? GalleryCollectionView)?.beginReorder(number: session.draggingSequenceNumber,
                                                          indices: IndexSet(paths.map(\.item)))
        }

        func collectionView(_ grid: NSCollectionView, draggingSession session: NSDraggingSession,
                            endedAt point: NSPoint, dragOperation operation: NSDragOperation) {
            (grid as? GalleryCollectionView)?.endReorder(number: session.draggingSequenceNumber)
        }

        func collectionView(_ grid: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            model.files.count
        }

        func collectionView(_ grid: NSCollectionView, layout: NSCollectionViewLayout,
                            sizeForItemAt indexPath: IndexPath) -> NSSize {
            let side = model.size.side(available: model.horizontal ? grid.bounds.height : grid.bounds.width)
            if model.horizontal && !model.square {
                // Ratios are height / width. A chat row fixes the height, not the width.
                let ratio = ratios[model.files[indexPath.item]] ?? 1
                return NSSize(width: max(1, (side / ratio).rounded()), height: side)
            }
            return NSSize(width: side, height: side)
        }

        func collectionView(_ grid: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let tile = grid.makeItem(withIdentifier: Tile.key, for: indexPath) as! Tile
            let url = model.files[indexPath.item]
            bind(tile, url: url, in: grid, thumbnail: retained.removeValue(forKey: url))
            return tile
        }

        private func bind(_ tile: Tile, url: URL, in grid: NSCollectionView, thumbnail: CGImage? = nil) {
            tile.show(url, square: model.square, thumbnail: thumbnail, animate: model.allowsPlayback) { [weak self, weak grid] url, ratio in
                if let grid { self?.measure(url, ratio: ratio, grid: grid) }
            }
            tile.setFlags(model.actions.marks.flags[url] ?? [])
        }

        func collectionView(_ grid: NSCollectionView, didEndDisplaying item: NSCollectionViewItem,
                            forRepresentedObjectAt indexPath: IndexPath) {
            (item as? Tile)?.clear()
        }
    }
}

@MainActor final class ScrollOffset {
    var point = NSPoint.zero
    weak var grid: GalleryCollectionView?

    var displayedFiles: [URL]? { (grid?.dataSource as? CollectionGrid.Source)?.model.files }

    func focus(_ url: URL? = nil) {
        guard let grid else { return }
        grid.window?.makeFirstResponder(grid)
        guard let url, let source = grid.dataSource as? CollectionGrid.Source,
              let index = source.model.files.firstIndex(of: url) else { return }
        let path = IndexPath(item: index, section: 0)
        grid.selectionIndexPaths = [path]
        grid.scrollToItems(at: [path], scrollPosition: .centeredVertically)
    }
}

private final class RestoringScrollView: NSScrollView {
    var restore: NSPoint?
    private(set) var dragAllowedAfter: TimeInterval = 0

    override func scrollWheel(with event: NSEvent) {
        if hasHorizontalScroller {
            if event.scrollingDeltaX != 0 || event.scrollingDeltaY != 0 {
                dragAllowedAfter = event.timestamp + 0.15
            }
            if abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
                nextResponder?.scrollWheel(with: event)
                return
            }
        }
        super.scrollWheel(with: event)
    }

    override func layout() {
        super.layout()
        guard let restore, contentSize.width > 0, contentSize.height > 0,
              let documentView else { return }
        self.restore = nil
        documentView.layoutSubtreeIfNeeded()
        var bounds = contentView.bounds
        bounds.origin = restore
        contentView.scroll(to: contentView.constrainBoundsRect(bounds).origin)
        reflectScrolledClipView(contentView)
    }
}

private final class MasonryLayout: NSCollectionViewLayout {
    private var geometry: Masonry?
    private var width: CGFloat = 0

    override func prepare() {
        super.prepare()
        guard let grid = collectionView, let source = grid.dataSource as? CollectionGrid.Source else { return }
        width = max(1, grid.bounds.width)
        geometry = Masonry(width: width, side: CGFloat(source.model.size.rawValue),
                           ratios: source.model.files.map { source.ratios[$0] ?? 1 })
    }

    override var collectionViewContentSize: NSSize {
        NSSize(width: width, height: geometry?.height ?? 0)
    }

    override func shouldInvalidateLayout(forBoundsChange bounds: NSRect) -> Bool {
        bounds.width != width
    }

    override func layoutAttributesForItem(at path: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard let geometry, geometry.frames.indices.contains(path.item) else { return nil }
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: path)
        attributes.frame = geometry.frames[path.item]
        return attributes
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        guard let geometry else { return [] }
        return geometry.visible(in: rect).compactMap {
            layoutAttributesForItem(at: IndexPath(item: $0, section: 0))
        }
    }
}

private final class GridLayout: NSCollectionViewFlowLayout {
    override func shouldInvalidateLayout(forBoundsChange bounds: NSRect) -> Bool {
        scrollDirection == .horizontal ? bounds.height != collectionView?.bounds.height
            : bounds.width != collectionView?.bounds.width
    }
}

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

@MainActor private final class ThumbnailQueue {
    static let shared = ThumbnailQueue()
    private struct Job {
        let request: ImageRequest
        let deliver: (CGImage?) -> Void
    }
    private var pending: [Job] = []
    private var running: [URL: (ImageRequest, Task<Void, Never>)] = [:]

    func enqueue(_ request: ImageRequest, deliver: @escaping (CGImage?) -> Void) {
        pending.append(Job(request: request, deliver: deliver))
        start()
    }

    func cancel(_ request: ImageRequest) {
        pending.removeAll { $0.request == request }
        if let active = running[request.url], active.0 == request { active.1.cancel() }
    }

    private func start() {
        while running.count < 4,
              let index = pending.firstIndex(where: { running[$0.request.url] == nil }) {
            let job = pending.remove(at: index)
            let url = job.request.url
            let task = Task {
                let image: CGImage?
                if FolderMedia.videos.includes(url) {
                    image = await MoviePlayback.poster(url, maxPixels: 640)
                } else if FolderMedia.gifs.includes(url) {
                    image = await PreviewDecoder.load(url, maxPixels: 640)
                } else {
                    let request = QLThumbnailGenerator.Request(fileAt: url,
                        size: CGSize(width: 320, height: 320), scale: 2, representationTypes: .thumbnail)
                    let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
                    image = result?.cgImage
                }
                job.deliver(image)
                running[url] = nil
                start()
            }
            running[url] = (job.request, task)
        }
    }
}
