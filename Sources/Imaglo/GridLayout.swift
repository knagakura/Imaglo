import AppKit
import GalleryCore

extension CollectionGrid {
    private var rowSpacing: CGFloat { square ? 10 : 8 }

    func makeLayout() -> NSCollectionViewLayout {
        if !horizontal && !square { return MasonryLayout() }
        let layout = GridLayout()
        layout.scrollDirection = horizontal ? .horizontal : .vertical
        if horizontal { layout.setRowSpacing(rowSpacing) }
        return layout
    }

    func updateLayout(from previous: CollectionGrid, in grid: NSCollectionView) {
        if previous.square != square {
            if horizontal {
                (grid.collectionViewLayout as? GridLayout)?.setRowSpacing(rowSpacing)
                grid.collectionViewLayout?.invalidateLayout()
            } else {
                grid.collectionViewLayout = makeLayout()
            }
            for case let tile as Tile in grid.visibleItems() { tile.crop(square) }
        } else if previous.size != size {
            grid.collectionViewLayout?.invalidateLayout()
        }
    }

    // Choose the anchor when applying the batch, not when a thumbnail arrived:
    // the user may still be scrolling while more measurements come in.
    func applyMeasurements(in grid: NSCollectionView) -> CGFloat {
        guard let layout = grid.collectionViewLayout else { return 0 }
        guard horizontal, let scroll = grid.enclosingScrollView else {
            layout.invalidateLayout()
            return 0
        }
        let clip = scroll.contentView
        let bounds = clip.bounds
        func distance(_ frame: NSRect) -> CGFloat {
            max(0, frame.minX - bounds.midX, bounds.midX - frame.maxX)
        }
        guard bounds.minX > 0,
              let anchor = layout.layoutAttributesForElements(in: bounds).min(by: {
                  distance($0.frame) < distance($1.frame)
              }), let path = anchor.indexPath else {
            layout.invalidateLayout()
            return 0
        }
        let offset = anchor.frame.midX - bounds.minX
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layout.invalidateLayout()
        grid.layoutSubtreeIfNeeded()
        if let frame = layout.layoutAttributesForItem(at: path)?.frame {
            var target = clip.bounds
            target.origin.x = frame.midX - offset
            let origin = clip.constrainBoundsRect(target).origin
            if origin != clip.bounds.origin {
                clip.scroll(to: origin)
                scroll.reflectScrolledClipView(clip)
            }
        }
        return clip.bounds.minX - bounds.minX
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

private final class GridLayout: NSCollectionViewFlowLayout {
    func setRowSpacing(_ gap: CGFloat) {
        // AppKit switches spacing metrics when a uniform row acquires mixed widths.
        minimumLineSpacing = gap
        minimumInteritemSpacing = gap
    }

    override func shouldInvalidateLayout(forBoundsChange bounds: NSRect) -> Bool {
        scrollDirection == .horizontal ? bounds.height != collectionView?.bounds.height
            : bounds.width != collectionView?.bounds.width
    }
}
