import AppKit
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
