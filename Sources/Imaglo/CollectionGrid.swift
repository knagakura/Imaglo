import SwiftUI
import GalleryCore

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

    func makeCoordinator() -> Source { Source(self) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard horizontal, let width = proposal.width, width.isFinite else { return nil }
        let ratio = square ? 1 : context.coordinator.rowRatio
        return CGSize(width: width, height: ceil(rowWidth(available: width) * ratio) + 16)
    }

    func makeNSView(context: Context) -> NSScrollView {
        makeScrollView(source: context.coordinator)
    }

    func makeScrollView(source: Source) -> NSScrollView {
        let scroll = RestoringScrollView()
        scroll.hasVerticalScroller = !horizontal
        scroll.hasHorizontalScroller = horizontal
        if horizontal { scroll.horizontalScrollElasticity = .none }
        else { scroll.verticalScrollElasticity = .allowed }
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
        coordinator.stop()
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

    @MainActor final class Source: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout {
        var model: CollectionGrid
        private var retained = [URL: CGImage]()
        private let prefetch = ThumbnailPrefetch()
        private var pendingPrefetch: Task<Void, Never>?
        private var stopped = false
        init(_ model: CollectionGrid) { self.model = model }

        func update(_ next: CollectionGrid, in scroll: NSScrollView) {
            guard let grid = scroll.documentView as? GalleryCollectionView else { return }
            let previous = model
            let filesChanged = previous.files != next.files
            let resetPrefetch = filesChanged || previous.snapshot?.id != next.snapshot?.id ||
                previous.allowsPlayback != next.allowsPlayback || previous.size != next.size || previous.square != next.square
            if resetPrefetch { prefetch.cancel() }
            if filesChanged || (previous.canReorder && !next.canReorder) { grid.endReorder() }
            if let snapshot = next.snapshot, snapshot.id != previous.snapshot?.id {
                refreshThumbnails(in: grid, for: snapshot)
            }
            model = next
            if filesChanged {
                if next.horizontal {
                    tallestRatio = nil
                    scroll.invalidateIntrinsicContentSize()
                }
                (grid.collectionViewLayout as? MasonryLayout)?.resetFiles()
                replaceFiles(in: grid, previous: previous.files)
            }
            next.updateLayout(from: previous, in: grid)
            if resetPrefetch { schedulePrefetch(in: grid) }
            if previous.allowsPlayback != next.allowsPlayback {
                for case let tile as Tile in grid.visibleItems() { tile.setAnimation(next.allowsPlayback) }
            }
            if previous.actions.marks.revision != next.actions.marks.revision {
                for case let tile as Tile in grid.visibleItems() {
                    if let url = tile.url { tile.setFlags(next.actions.marks.flags[url] ?? []) }
                }
            }
        }

        private func refreshThumbnails(in grid: GalleryCollectionView, for snapshot: GalleryLoad.Snapshot) {
            retained.removeAll()
            for case let tile as Tile in grid.visibleItems() {
                guard let url = tile.url,
                      tile.thumbnail == nil || snapshot.needsUpdate(url, since: model.snapshot) else { continue }
                tile.refresh(snapshotID: snapshot.id, measured: measurement(for: tile, in: grid))
            }
        }

        private func replaceFiles(in grid: GalleryCollectionView, previous: [URL]) {
            let selected = Set(grid.selectionIndexPaths.compactMap {
                previous.indices.contains($0.item) ? previous[$0.item] : nil
            })
            // Keep AppKit's slots in place. Moving items in a batch can evict even
            // untouched cells. Transfer the decoded images before rebinding any slot.
            let visible = grid.visibleItems().compactMap { $0 as? Tile }
            var decoded: [URL: CGImage] = [:]
            for tile in visible {
                if let url = tile.url, let image = tile.thumbnail { decoded[url] = image }
            }
            if previous.count == model.files.count {
                for tile in visible {
                    guard let path = grid.indexPath(for: tile), model.files.indices.contains(path.item) else { continue }
                    let url = model.files[path.item]
                    if tile.url != url { bind(tile, at: path.item, in: grid, thumbnail: decoded[url]) }
                }
                if !model.square {
                    grid.collectionViewLayout?.invalidateLayout()
                }
            } else {
                // AppKit may ask for replacement cells on its next layout pass.
                // Only carry over the last viewport, keyed by file rather than slot.
                retained = decoded
                grid.reloadData()
            }
            grid.selectionIndexPaths = Set(model.files.indices.compactMap {
                selected.contains(model.files[$0]) ? IndexPath(item: $0, section: 0) : nil
            })
        }

        var ratios = [URL: CGFloat]()
        private var tallestRatio: CGFloat?
        var rowRatio: CGFloat {
            if let tallestRatio { return tallestRatio }
            guard !ratios.isEmpty else { return 1 }
            let tallest = model.files.lazy.compactMap { self.ratios[$0] }.max()
            tallestRatio = tallest
            return tallest ?? 1
        }

        private var pendingLayout: Task<Void, Never>?

        func stop() {
            stopped = true
            pendingLayout?.cancel()
            pendingLayout = nil
            pendingPrefetch?.cancel()
            pendingPrefetch = nil
            prefetch.cancel()
        }

        // AppKit binds and releases several tiles in a single layout pass. Sample
        // the finished viewport once, not on every pixel of a trackpad gesture.
        private func schedulePrefetch(in grid: NSCollectionView) {
            guard !stopped, pendingPrefetch == nil, model.snapshot != nil, model.allowsPlayback else { return }
            pendingPrefetch = Task { [weak self, weak grid] in
                guard let self, !Task.isCancelled else { return }
                pendingPrefetch = nil
                guard let grid, let scroll = grid.enclosingScrollView,
                      let id = model.snapshot?.id, model.allowsPlayback else { return }
                let origin = scroll.contentView.bounds.origin
                let visible = grid.indexPathsForVisibleItems().map(\.item)
                prefetch.updateGrid(model.files, visible: visible, offset: model.horizontal ? origin.x : origin.y,
                                    horizontal: model.horizontal, snapshotID: id) { [weak self, weak grid] slot, url, ratio in
                    guard let self, let grid, model.snapshot?.id == id, !model.square,
                          model.files.indices.contains(slot), model.files[slot] == url else { return }
                    measure(url, ratio: ratio, slot: slot, in: grid)
                }
            }
        }

        private func measurement(for tile: Tile, in grid: NSCollectionView, slot: Int? = nil) -> (URL, CGFloat) -> Void {
            { [weak self, weak grid, weak tile] url, ratio in
                guard let self, let grid, let tile, tile.url == url else { return }
                measure(url, ratio: ratio, slot: slot ?? grid.indexPath(for: tile)?.item, in: grid)
            }
        }

        private func measure(_ url: URL, ratio: CGFloat, slot: Int?, in grid: NSCollectionView) {
            let previous = ratios.updateValue(ratio, forKey: url)
            guard ratio != previous else { return }
            if model.horizontal {
                if let tallestRatio {
                    self.tallestRatio = previous == tallestRatio && ratio < tallestRatio
                        ? nil : max(tallestRatio, ratio)
                } else if ratios.count == 1 {
                    tallestRatio = ratio
                }
            }
            guard !model.square, model.horizontal || ratio != (previous ?? 1) else { return }
            if let layout = grid.collectionViewLayout as? MasonryLayout {
                // A cache hit can arrive before AppKit attaches the new tile to its slot.
                if let slot, model.files.indices.contains(slot), model.files[slot] == url {
                    layout.measure(ratio, at: slot)
                } else {
                    layout.resetFiles()
                }
            }
            scheduleLayout(in: grid)
        }

        private func scheduleLayout(in grid: NSCollectionView) {
            guard pendingLayout == nil else { return }
            pendingLayout = Task { [weak self, weak grid] in
                do { try await Task.sleep(for: .milliseconds(50)) }
                catch { return }
                guard let self, !Task.isCancelled else { return }
                pendingLayout = nil
                guard !model.square, let grid else { return }
                grid.collectionViewLayout?.invalidateLayout()
                if model.horizontal { grid.enclosingScrollView?.invalidateIntrinsicContentSize() }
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
            let side = model.size.side(available: grid.bounds.width)
            return NSSize(width: side, height: side)
        }

        func collectionView(_ grid: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let tile = grid.makeItem(withIdentifier: Tile.key, for: indexPath) as! Tile
            let url = model.files[indexPath.item]
            bind(tile, at: indexPath.item, in: grid, thumbnail: retained.removeValue(forKey: url))
            schedulePrefetch(in: grid)
            return tile
        }

        private func bind(_ tile: Tile, at index: Int, in grid: NSCollectionView, thumbnail: CGImage?) {
            let url = model.files[index]
            tile.show(url, square: model.square, thumbnail: thumbnail, animate: model.allowsPlayback,
                      snapshotID: model.snapshot?.id, measured: measurement(for: tile, in: grid, slot: index))
            tile.setFlags(model.actions.marks.flags[url] ?? [])
        }

        func collectionView(_ grid: NSCollectionView, didEndDisplaying item: NSCollectionViewItem,
                            forRepresentedObjectAt indexPath: IndexPath) {
            (item as? Tile)?.clear()
            schedulePrefetch(in: grid)
        }
    }
}
