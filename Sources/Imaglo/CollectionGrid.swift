import SwiftUI
import GalleryCore
import QuickLookThumbnailing

final class GalleryCollectionView: NSCollectionView {
    override func cancelOperation(_ sender: Any?) {
        if !selectionIndexPaths.isEmpty {
            deselectAll(sender)
        }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 {
            cancelOperation(self)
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
    let commit: ([URL]) -> Void

    private func makeLayout() -> NSCollectionViewLayout {
        if !horizontal && !square { return MasonryLayout() }
        let layout = GridLayout()
        layout.scrollDirection = horizontal ? .horizontal : .vertical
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
        scroll.restore = position.point
        let grid = GalleryCollectionView(frame: scroll.contentView.bounds)
        grid.autoresizingMask = horizontal ? [.height] : [.width]
        grid.collectionViewLayout = makeLayout()
        grid.register(Tile.self, forItemWithIdentifier: Tile.key)
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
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
        if let grid = scroll.documentView as? NSCollectionView {
            for case let tile as Tile in grid.visibleItems() { tile.clear() }
        }
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.update(self, in: scroll)
    }

    private func updateLayout(from previous: CollectionGrid, in grid: NSCollectionView) {
        if previous.square != square && !horizontal {
            grid.collectionViewLayout = makeLayout()
        }
        if previous.size != size {
            grid.collectionViewLayout?.invalidateLayout()
        }
        if previous.square != square {
            for case let tile as Tile in grid.visibleItems() { tile.crop(square) }
        }
    }

    @MainActor final class Source: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
        var model: CollectionGrid
        init(_ model: CollectionGrid) { self.model = model }

        func update(_ next: CollectionGrid, in scroll: NSScrollView) {
            guard let grid = scroll.documentView as? NSCollectionView else { return }
            let previous = model
            if previous.files == next.files {
                model = next
            } else {
                let selected = Set(grid.selectionIndexPaths.compactMap {
                    previous.files.indices.contains($0.item) ? previous.files[$0.item] : nil
                })
                model = next
                // Keep AppKit's slots in place. Moving items in a batch can evict even
                // untouched cells. Transfer the decoded images before rebinding any slot.
                if previous.files.count == next.files.count {
                    let visible = grid.visibleItems().compactMap { $0 as? Tile }
                    var decoded: [URL: CGImage] = [:]
                    for tile in visible {
                        if let url = tile.url, let image = tile.thumbnail { decoded[url] = image }
                    }
                    for tile in visible {
                        guard let path = grid.indexPath(for: tile) else { continue }
                        let url = next.files[path.item]
                        if tile.url != url { bind(tile, url: url, in: grid, thumbnail: decoded[url]) }
                    }
                    if grid.collectionViewLayout is MasonryLayout {
                        grid.collectionViewLayout?.invalidateLayout()
                    }
                } else {
                    grid.reloadData()
                }
                grid.selectionIndexPaths = Set(next.files.indices.compactMap {
                    selected.contains(next.files[$0]) ? IndexPath(item: $0, section: 0) : nil
                })
            }
            next.updateLayout(from: previous, in: grid)
        }

        var ratios = [URL: CGFloat]()
        private var pendingLayout: Task<Void, Never>?

        private func measure(_ url: URL, ratio: CGFloat, grid: NSCollectionView) {
            guard ratios[url] != ratio else { return }
            ratios[url] = ratio
            guard grid.collectionViewLayout is MasonryLayout, pendingLayout == nil else { return }
            pendingLayout = Task { [weak self, weak grid] in
                try? await Task.sleep(for: .milliseconds(50))
                guard let self else { return }
                pendingLayout = nil
                guard let grid, let layout = grid.collectionViewLayout as? MasonryLayout else { return }
                layout.invalidateLayout()
            }
        }

        private var dragging = IndexSet()

        func collectionView(_ grid: NSCollectionView, canDragItemsAt paths: Set<IndexPath>,
                            with event: NSEvent) -> Bool {
            !paths.isEmpty && paths.allSatisfy { model.files.indices.contains($0.item) }
        }

        func collectionView(_ grid: NSCollectionView, pasteboardWriterForItemAt path: IndexPath) -> NSPasteboardWriting? {
            model.files[path.item] as NSURL
        }

        func collectionView(_ grid: NSCollectionView, draggingSession session: NSDraggingSession,
                            willBeginAt point: NSPoint, forItemsAt paths: Set<IndexPath>) {
            dragging = IndexSet(paths.map(\.item))
        }

        func collectionView(_ grid: NSCollectionView, draggingSession session: NSDraggingSession,
                            endedAt point: NSPoint, dragOperation operation: NSDragOperation) {
            dragging.removeAll()
        }

        func collectionView(_ grid: NSCollectionView, validateDrop info: NSDraggingInfo,
                            proposedIndexPath path: AutoreleasingUnsafeMutablePointer<NSIndexPath>,
                            dropOperation operation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
            guard info.draggingSource as? NSCollectionView === grid, !dragging.isEmpty else { return [] }
            let point = grid.convert(info.draggingLocation, from: nil)
            if let index = grid.indexPathForItem(at: point), let item = grid.item(at: index) {
                let offset = point.x < item.view.frame.midX ? 0 : 1
                path.pointee = IndexPath(item: index.item + offset, section: 0) as NSIndexPath
            }
            operation.pointee = .before
            return .move
        }

        func collectionView(_ grid: NSCollectionView, acceptDrop info: NSDraggingInfo,
                            indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
            guard info.draggingSource as? NSCollectionView === grid, !dragging.isEmpty else { return false }
            let result = ManualOrder.move(model.files, selected: dragging, before: indexPath.item)
            if result != model.files { model.commit(result) }
            return true
        }

        func collectionView(_ grid: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            model.files.count
        }

        func collectionView(_ grid: NSCollectionView, layout: NSCollectionViewLayout,
                            sizeForItemAt indexPath: IndexPath) -> NSSize {
            let side = model.size.side(available: model.horizontal ? grid.bounds.height : grid.bounds.width)
            return NSSize(width: side, height: side)
        }

        func collectionView(_ grid: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let tile = grid.makeItem(withIdentifier: Tile.key, for: indexPath) as! Tile
            bind(tile, url: model.files[indexPath.item], in: grid)
            return tile
        }

        private func bind(_ tile: Tile, url: URL, in grid: NSCollectionView, thumbnail: CGImage? = nil) {
            tile.show(url, square: model.square, thumbnail: thumbnail) { [weak self, weak grid] url, ratio in
                if let grid { self?.measure(url, ratio: ratio, grid: grid) }
            }
        }

        func collectionView(_ grid: NSCollectionView, didEndDisplaying item: NSCollectionViewItem,
                            forRepresentedObjectAt indexPath: IndexPath) {
            (item as? Tile)?.clear()
        }
    }
}

final class ScrollOffset {
    var point = NSPoint.zero
}

private final class RestoringScrollView: NSScrollView {
    var restore: NSPoint?

    override func scrollWheel(with event: NSEvent) {
        if hasHorizontalScroller && abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX) {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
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

    override func loadView() {
        surface.wantsLayer = true
        surface.layer?.masksToBounds = true
        surface.layer?.cornerRadius = 6
        photo.frame = surface.bounds
        photo.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        photo.actions = ["contents": NSNull(), "contentsGravity": NSNull()]
        surface.layer?.addSublayer(photo)
        let click = NSClickGestureRecognizer(target: self, action: #selector(openImage))
        click.numberOfClicksRequired = 2
        click.delaysPrimaryMouseButtonEvents = false
        surface.addGestureRecognizer(click)
        view = surface
    }

    @objc private func openImage() {
        if let current { NSWorkspace.shared.open(current.url) }
    }

    func crop(_ square: Bool) {
        photo.contentsGravity = square ? .resizeAspectFill : .resizeAspect
    }

    func show(_ url: URL, square: Bool, thumbnail: CGImage? = nil, measured: @escaping (URL, CGFloat) -> Void) {
        _ = view
        clear()
        crop(square)
        surface.setAccessibilityLabel(url.lastPathComponent)
        surface.toolTip = url.lastPathComponent
        let request = ImageRequest(url)
        current = request
        if let thumbnail {
            self.thumbnail = thumbnail
            photo.contents = thumbnail
            return
        }
        ThumbnailQueue.shared.enqueue(request) { [weak self] image in
            guard let self, current?.accepts(request, cancelled: Task.isCancelled) == true else { return }
            self.thumbnail = image
            photo.contents = image
            if let image { measured(url, CGFloat(image.height) / CGFloat(image.width)) }
        }
    }

    func clear() {
        if let current { ThumbnailQueue.shared.cancel(current) }
        current = nil
        thumbnail = nil
        photo.contents = nil
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        clear()
    }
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
                let request = QLThumbnailGenerator.Request(fileAt: url,
                    size: CGSize(width: 320, height: 320), scale: 2, representationTypes: .thumbnail)
                let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
                job.deliver(result?.cgImage)
                running[url] = nil
                start()
            }
            running[url] = (job.request, task)
        }
    }
}
