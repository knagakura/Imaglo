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
    first.keyDown(with: escape)
    #expect(first.selectionIndexPaths.isEmpty)
    first.keyDown(with: escape)
    #expect(other.selectionIndexPaths.count == 2)
    other.selectionIndexPaths = [IndexPath(item: 2, section: 0)]
    other.cancelOperation(nil)
    #expect(other.selectionIndexPaths.isEmpty)
}

@MainActor
@Test(arguments: [(false, false), (false, true), (true, false)])
func reorderingKeepsVisibleCellsAndSelection(horizontal: Bool, square: Bool) throws {
    _ = NSApplication.shared
    let files = (0..<120).map { URL.temporaryDirectory.appendingPathComponent("test-\($0).png") }
    var model = CollectionGrid(files: files, size: .tiny, square: square,
                               horizontal: horizontal, commit: { _ in })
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
    let base = try #require(grid.indexPathsForVisibleItems().map(\.item).min())
    func path(_ i: Int) -> IndexPath { IndexPath(item: base + i, section: 0) }
    let stationary = try #require(grid.item(at: path(0)))
    let moved = try #require(grid.item(at: path(1)) as? Tile)
    let image = try #require(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
        bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    moved.show(files[base + 1], square: square, thumbnail: image) { _, _ in }
    grid.selectionIndexPaths = [path(1), path(3)]
    let origin = scroll.contentView.bounds.origin
    let reordered = ManualOrder.move(files, selected: [base + 1, base + 3], before: base + 5)
    model = CollectionGrid(files: reordered, size: .tiny, square: square,
                           horizontal: horizontal, commit: { _ in })
    source.update(model, in: scroll)
    grid.layoutSubtreeIfNeeded()
    #expect(grid.item(at: path(0)) === stationary)
    let destination = try #require(grid.item(at: path(3)) as? Tile)
    #expect(destination.thumbnail === image)
    #expect(grid.selectionIndexPaths == [path(3), path(4)])
    #expect(scroll.contentView.bounds.origin == origin)
    for i in 0...4 {
        #expect(grid.item(at: path(i))?.view.toolTip == reordered[base + i].lastPathComponent)
    }
}
