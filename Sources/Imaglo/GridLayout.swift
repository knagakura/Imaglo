import AppKit
import GalleryCore

extension CollectionGrid {
    func rowWidth(available width: CGFloat) -> CGFloat {
        if square { return size.side(available: width) }
        return Masonry.columns(width: width, side: CGFloat(size.rawValue)).width
    }

    func makeLayout() -> NSCollectionViewLayout {
        if horizontal {
            let layout = RowLayout()
            layout.scrollDirection = .horizontal
            return layout
        }
        return square ? GridLayout() : MasonryLayout()
    }

    func updateLayout(from previous: CollectionGrid, in grid: NSCollectionView) {
        if previous.square != square {
            if horizontal {
                grid.collectionViewLayout?.invalidateLayout()
            } else {
                grid.collectionViewLayout = makeLayout()
            }
            for case let tile as Tile in grid.visibleItems() { tile.crop(square) }
        } else if previous.size != size {
            grid.collectionViewLayout?.invalidateLayout()
        }
    }
}

@MainActor final class ScrollOffset {
    var point = NSPoint.zero
    weak var grid: GalleryCollectionView?

    var displayedFiles: [URL]? { grid?.displayedFiles }

    func focus(_ url: URL? = nil) {
        guard let grid else { return }
        grid.window?.makeFirstResponder(grid)
        guard let url, let index = displayedFiles?.firstIndex(of: url) else { return }
        let path = IndexPath(item: index, section: 0)
        grid.selectionIndexPaths = [path]
        grid.scrollToItems(at: [path], scrollPosition: .centeredVertically)
    }
}

final class RestoringScrollView: NSScrollView {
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
        if let grid = documentView as? NSCollectionView,
           let row = grid.collectionViewLayout as? RowLayout, row.viewport != contentSize {
            row.invalidateLayout()
        }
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

final class MasonryLayout: NSCollectionViewLayout {
    private var geometry: Masonry?
    private var width: CGFloat = 0
    private var filesChanged = true

    func resetFiles() {
        filesChanged = true
    }

    func measure(_ ratio: CGFloat, at index: Int) {
        guard !filesChanged else { return }
        geometry?.setRatio(ratio, at: index)
    }

    override func prepare() {
        super.prepare()
        guard let grid = collectionView, let source = grid.dataSource as? CollectionGrid.Source else { return }
        width = max(1, grid.bounds.width)
        let side = CGFloat(source.model.size.rawValue)
        if filesChanged {
            let files = source.model.files
            let ratios = source.ratios.isEmpty ? Array(repeating: CGFloat(1), count: files.count)
                : files.map { source.ratios[$0] ?? 1 }
            geometry = Masonry(width: width, side: side, ratios: ratios)
            filesChanged = false
        } else {
            geometry?.resize(width: width, side: side)
            geometry?.prepare()
        }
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

// Only the height of a slot changes when a thumbnail arrives. Its horizontal
// position is independent of every other image, even during momentum scrolling.
private final class RowLayout: NSCollectionViewFlowLayout {
    private(set) var viewport = CGSize.zero
    private var width: CGFloat = 1
    private var gap: CGFloat = 0
    private var count = 0
    private var step: CGFloat { width + gap }

    override func prepare() {
        super.prepare()
        guard let grid = collectionView, let source = grid.dataSource as? CollectionGrid.Source else { return }
        viewport = grid.enclosingScrollView?.contentSize ?? grid.bounds.size
        width = source.model.rowWidth(available: viewport.width)
        gap = source.model.square ? 10 : Masonry.gap
        count = source.model.files.count
    }

    override func shouldInvalidateLayout(forBoundsChange bounds: NSRect) -> Bool {
        bounds.height != collectionView?.bounds.height
    }

    override var collectionViewContentSize: NSSize {
        NSSize(width: max(viewport.width, CGFloat(count) * step - gap), height: viewport.height)
    }

    override func layoutAttributesForItem(at path: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard let source = collectionView?.dataSource as? CollectionGrid.Source,
              source.model.files.indices.contains(path.item) else { return nil }
        let ratio = source.model.square ? 1 : source.ratios[source.model.files[path.item]] ?? 1
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: path)
        attributes.frame = CGRect(x: CGFloat(path.item) * step, y: 0, width: width, height: width * ratio)
        return attributes
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        let first = Int(min(CGFloat(count), max(0, floor(rect.minX / step))))
        let end = Int(min(CGFloat(count), max(CGFloat(first), ceil(rect.maxX / step))))
        return (first..<end).compactMap {
            guard let item = layoutAttributesForItem(at: IndexPath(item: $0, section: 0)),
                  item.frame.intersects(rect) else { return nil }
            return item
        }
    }
}

private final class GridLayout: NSCollectionViewFlowLayout {
    override func shouldInvalidateLayout(forBoundsChange bounds: NSRect) -> Bool {
        bounds.width != collectionView?.bounds.width
    }
}
