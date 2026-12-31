import AppKit
import GalleryCore

extension CollectionGrid {
    func makeLayout() -> NSCollectionViewLayout {
        if !horizontal && !square { return MasonryLayout() }
        let layout = GridLayout()
        layout.scrollDirection = horizontal ? .horizontal : .vertical
        return layout
    }

    func updateLayout(from previous: CollectionGrid, in grid: NSCollectionView) {
        if previous.size != size {
            for case let tile as Tile in grid.visibleItems() { tile.size = size }
        }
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
           let layout = grid.collectionViewLayout as? GridLayout, layout.viewport != contentSize {
            layout.invalidateLayout()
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

// Square grids and horizontal rows share a fixed column pitch. A late image
// measurement can change a row item's height, never its horizontal position.
private final class GridLayout: NSCollectionViewFlowLayout {
    private(set) var viewport = CGSize.zero
    private var width: CGFloat = 1
    private let gap = Masonry.gap
    private var count = 0
    private var columns = 1
    private var step: CGFloat { width + gap }
    private var horizontal: Bool { scrollDirection == .horizontal }

    override func prepare() {
        super.prepare()
        guard let grid = collectionView, let source = grid.dataSource as? CollectionGrid.Source else { return }
        viewport = grid.enclosingScrollView?.contentSize ?? grid.bounds.size
        let metrics = Masonry.columns(width: viewport.width, side: CGFloat(source.model.size.rawValue))
        count = source.model.files.count
        width = metrics.width
        columns = horizontal ? max(1, count) : metrics.count
    }

    override func shouldInvalidateLayout(forBoundsChange bounds: NSRect) -> Bool {
        horizontal ? bounds.height != viewport.height : bounds.width != viewport.width
    }

    override var collectionViewContentSize: NSSize {
        if horizontal {
            return NSSize(width: max(viewport.width, CGFloat(count) * step - gap), height: viewport.height)
        }
        let rows = (count + columns - 1) / columns
        return NSSize(width: viewport.width, height: max(0, CGFloat(rows) * step - gap))
    }

    override func layoutAttributesForItem(at path: IndexPath) -> NSCollectionViewLayoutAttributes? {
        guard let source = collectionView?.dataSource as? CollectionGrid.Source,
              source.model.files.indices.contains(path.item) else { return nil }
        let ratio = source.model.square ? 1 : source.ratios[source.model.files[path.item]] ?? 1
        let attributes = NSCollectionViewLayoutAttributes(forItemWith: path)
        attributes.frame = CGRect(x: CGFloat(path.item % columns) * step, y: CGFloat(path.item / columns) * step,
                                  width: width, height: width * ratio)
        return attributes
    }

    override func layoutAttributesForElements(in rect: NSRect) -> [NSCollectionViewLayoutAttributes] {
        let perLine = CGFloat(horizontal ? 1 : columns)
        let start = floor((horizontal ? rect.minX : rect.minY) / step) * perLine
        let limit = ceil((horizontal ? rect.maxX : rect.maxY) / step) * perLine
        let first = Int(min(CGFloat(count), max(0, start)))
        let end = Int(min(CGFloat(count), max(CGFloat(first), limit)))
        return (first..<end).compactMap {
            guard let item = layoutAttributesForItem(at: IndexPath(item: $0, section: 0)),
                  item.frame.intersects(rect) else { return nil }
            return item
        }
    }
}
