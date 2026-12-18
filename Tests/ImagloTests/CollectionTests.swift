import AppKit
import GalleryCore
import Testing
@testable import Imaglo

@MainActor
private final class Items: NSObject, NSCollectionViewDataSource {
    func collectionView(_ view: NSCollectionView, numberOfItemsInSection section: Int) -> Int { 6 }

    func collectionView(_ view: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = NSCollectionViewItem()
        item.view = NSView()
        return item
    }
}

@MainActor
@Test func escapeOnlyClearsSelectionInReceivingGrid() throws {
    _ = NSApplication.shared
    let source = Items()
    let first = GalleryCollectionView()
    let other = GalleryCollectionView()
    for grid in [first, other] {
        grid.collectionViewLayout = NSCollectionViewFlowLayout()
        grid.dataSource = source
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.reloadData()
        grid.selectionIndexPaths = [IndexPath(item: 1, section: 0), IndexPath(item: 3, section: 0)]
        #expect(grid.selectionIndexPaths.count == 2)
    }
    let escape = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
        modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
    first.beginReorder(number: 7, indices: [1, 3])
    first.keyDown(with: escape)
    #expect(first.selectionIndexPaths.count == 2)
    #expect(!first.finishReorder(number: 7, at: .zero))
    first.keyDown(with: escape)
    #expect(first.selectionIndexPaths.isEmpty)
    first.keyDown(with: escape)
    #expect(other.selectionIndexPaths.count == 2)
    other.selectionIndexPaths = [IndexPath(item: 2, section: 0)]
    other.cancelOperation(nil)
    #expect(other.selectionIndexPaths.isEmpty)
}

@MainActor
@Test func faceCropOnlyAffectsTheCurrentSquareThumbnail() async throws {
    _ = NSApplication.shared
    let tile = Tile()
    let url = URL.temporaryDirectory.appendingPathComponent("portrait.png")
    let canvas = try #require(CGContext(data: nil, width: 160, height: 320, bitsPerComponent: 8,
        bytesPerRow: 640, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let original = try #require(canvas.makeImage())
    tile.show(url, square: true, thumbnail: original) { _, _ in }
    let layer = try #require(tile.view.layer?.sublayers?.first)
    await tile.cropTask?.value
    let crop = try #require(layer.contents) as! CGImage
    #expect(crop.width == 160 && crop.height == 160)
    #expect(tile.thumbnail === original)
    tile.crop(false)
    #expect((layer.contents as AnyObject?) === original)

    tile.crop(true)
    let cancelled = try #require(tile.cropTask)
    tile.crop(false)
    await cancelled.value
    #expect((layer.contents as AnyObject?) === original)
    tile.crop(true)
    let stale = try #require(tile.cropTask)
    let next = try #require(canvas.makeImage())
    tile.show(url, square: false, thumbnail: next) { _, _ in }
    await stale.value
    #expect((layer.contents as AnyObject?) === next)
    tile.clear()
    #expect(layer.contents == nil)
}

@MainActor
@Test(arguments: [(false, false), (false, true), (true, false)])
func reorderingKeepsVisibleCellsAndSelection(horizontal: Bool, square: Bool) throws {
    _ = NSApplication.shared
    let files = (0..<120).map { URL.temporaryDirectory.appendingPathComponent("test-\($0).png") }
    var commits: [[URL]] = []
    var model = CollectionGrid(files: files, size: .tiny, square: square,
                               horizontal: horizontal, commit: { commits.append($0) })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    scroll.frame = CGRect(x: 0, y: 0, width: 620, height: horizontal ? 100 : 480)
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    scroll.layoutSubtreeIfNeeded()
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    let offset = horizontal ? NSPoint(x: 196, y: 0) : NSPoint(x: 0, y: 196)
    scroll.contentView.scroll(to: offset)
    scroll.reflectScrolledClipView(scroll.contentView)
    grid.layoutSubtreeIfNeeded()
    #expect(scroll.contentView.bounds.origin != .zero)
    let fullyVisible = grid.visibleItems().filter { grid.visibleRect.contains($0.view.frame) }
    let indices = fullyVisible.compactMap { grid.indexPath(for: $0)?.item }
    let base = try #require(indices.min())
    func path(_ i: Int) -> IndexPath { IndexPath(item: base + i, section: 0) }
    let stationary = try #require(grid.item(at: path(0)))
    let moved = try #require(grid.item(at: path(1)) as? Tile)
    let image = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
        bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    moved.show(files[base + 1], square: square, thumbnail: image) { _, _ in }
    grid.selectionIndexPaths = [path(1), path(3)]
    let origin = scroll.contentView.bounds.origin
    let frame = try #require(grid.item(at: path(4))).view.frame.intersection(grid.visibleRect)
    let after = CGPoint(x: frame.maxX - 2, y: frame.midY)
    grid.beginReorder(number: 1, indices: [base + 1, base + 3])
    grid.endReorder(number: 0)
    #expect(!grid.finishReorder(number: 0, at: after))
    #expect(grid.finishReorder(number: 1, at: after))
    #expect(!grid.finishReorder(number: 1, at: after))
    #expect(commits.count == 1)
    let reordered = try #require(commits.first)
    #expect(Array(reordered[base...base + 4]) == [0, 2, 4, 1, 3].map { files[base + $0] })
    grid.beginReorder(number: 2, indices: [base])
    #expect(!grid.finishReorder(number: 2, at: CGPoint(x: -1, y: -1)))
    #expect(commits.count == 1)
    var opened: [URL] = []
    model = CollectionGrid(files: reordered, size: .tiny, square: square,
                           horizontal: horizontal, preview: { opened.append($0) }, commit: { _ in })
    source.update(model, in: scroll)
    grid.layoutSubtreeIfNeeded()
    #expect(grid.item(at: path(0)) === stationary)
    let destination = try #require(grid.item(at: path(3)) as? Tile)
    #expect(destination.thumbnail === image)
    #expect(grid.preview(at: path(3)))
    #expect(opened == [files[base + 1]])
    grid.beginReorder(number: 3, indices: [base + 3])
    #expect(!grid.preview(at: path(3)))
    grid.endReorder()
    let space = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero,
        modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
        characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
    grid.keyDown(with: space)
    #expect(opened == [files[base + 1], files[base + 1]])
    #expect(grid.selectionIndexPaths == [path(3), path(4)])
    #expect(scroll.contentView.bounds.origin == origin)
    for i in 0...4 {
        #expect(grid.item(at: path(i))?.view.toolTip == reordered[base + i].lastPathComponent)
    }
}
