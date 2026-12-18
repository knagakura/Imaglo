import AppKit
import GalleryCore
import Testing
@testable import Imaglo

// Deliver AppKit destination callbacks without a window, input events or the user's pasteboard.
@MainActor
private final class TestDrag: NSObject, NSDraggingInfo {
    var draggingSequenceNumber: Int
    var draggingLocation: NSPoint
    let draggingSource: Any?
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .move }
    var draggedImageLocation: NSPoint { draggingLocation }
    nonisolated var draggedImage: NSImage? { nil }
    let draggingPasteboard = NSPasteboard.withUniqueName()
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }

    init(number: Int, grid: GalleryCollectionView, point: CGPoint) {
        draggingSequenceNumber = number
        draggingSource = grid
        draggingLocation = grid.convert(point, to: nil)
    }

    func resetSpringLoading() {}
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?,
                                classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

@MainActor
@Test(arguments: [(false, false), (false, true), (true, false)])
func dragCallbacksCommitOnlyTheActiveDrop(horizontal: Bool, square: Bool) throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = (0..<12).map { root.appendingPathComponent("\($0).png") }
    var commits: [[URL]] = []
    let model = CollectionGrid(files: files, size: .tiny, square: square,
                               horizontal: horizontal, commit: { commits.append($0) })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame = CGRect(x: 0, y: 0, width: 620, height: horizontal ? 100 : 420)
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    scroll.layoutSubtreeIfNeeded()
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    func path(_ index: Int) -> IndexPath { IndexPath(item: index, section: 0) }
    let frame = try #require(grid.item(at: path(3))).view.frame
    let before = CGPoint(x: frame.minX + 8, y: frame.midY)
    let after = CGPoint(x: frame.maxX - 8, y: frame.midY)
    let drag = TestDrag(number: 13, grid: grid, point: before)
    defer { drag.draggingPasteboard.releaseGlobally() }
    grid.selectionIndexPaths = [path(1)]
    #expect(grid.registeredDraggedTypes.contains(.fileURL))
    let writer = try #require(source.collectionView(grid, pasteboardWriterForItemAt: path(1)))
    #expect((writer as? NSURL) == files[1] as NSURL)
    #expect(drag.draggingPasteboard.writeObjects([writer]))
    #expect(drag.draggingPasteboard.string(forType: .fileURL) == files[1].absoluteString)
    #expect(grid.draggingEntered(drag).isEmpty)
    #expect(!grid.prepareForDragOperation(drag))
    #expect(!grid.performDragOperation(drag))

    grid.beginReorder(number: 13, indices: [1])
    #expect(grid.draggingEntered(drag) == .move)
    grid.draggingExited(drag)
    #expect(commits.isEmpty)
    #expect(grid.draggingEntered(drag) == .move)
    drag.draggingLocation = grid.convert(after, to: nil)
    #expect(grid.draggingUpdated(drag) == .move)
    #expect(commits.isEmpty)
    #expect(grid.prepareForDragOperation(drag))
    #expect(grid.performDragOperation(drag))
    #expect(!grid.performDragOperation(drag))
    #expect(commits == [[files[0], files[2], files[3], files[1]] + Array(files.dropFirst(4))])

    let reordered = try #require(commits.first)
    source.update(CollectionGrid(files: reordered, size: .tiny, square: square,
                                 horizontal: horizontal, commit: { commits.append($0) }), in: scroll)
    grid.layoutSubtreeIfNeeded()
    #expect(grid.selectionIndexPaths == [path(3)])
    let left = try #require(grid.item(at: path(0))).view.frame
    let right = try #require(grid.item(at: path(1))).view.frame
    try #require(left.maxX < right.minX)
    let gap = CGPoint(x: (left.maxX + right.minX) / 2, y: left.midY)
    try #require(grid.indexPathForItem(at: gap) == nil)
    drag.draggingSequenceNumber = 14
    drag.draggingLocation = grid.convert(gap, to: nil)
    grid.beginReorder(number: 14, indices: [3])
    grid.endReorder(number: 13)
    #expect(grid.draggingEntered(drag) == .move)
    #expect(grid.performDragOperation(drag))
    #expect(commits == [reordered, files])
    source.update(model, in: scroll)
    grid.layoutSubtreeIfNeeded()
    #expect(grid.selectionIndexPaths == [path(1)])

    drag.draggingSequenceNumber = 15
    drag.draggingLocation = grid.convert(before, to: nil)
    grid.beginReorder(number: 15, indices: [1])
    #expect(grid.draggingEntered(drag) == .move)
    grid.cancelOperation(nil)
    #expect(!grid.performDragOperation(drag))
    #expect(grid.selectionIndexPaths == [path(1)])
    #expect(commits.count == 2)

    drag.draggingSequenceNumber = 16
    grid.beginReorder(number: 16, indices: [1])
    #expect(grid.draggingEntered(drag) == .move)
    let replacement = CollectionGrid(files: Array(files.reversed()), size: .tiny, square: square,
                                     horizontal: horizontal, commit: { commits.append($0) })
    source.update(replacement, in: scroll)
    #expect(!grid.prepareForDragOperation(drag))
    #expect(!grid.performDragOperation(drag))
    #expect(commits.count == 2)
}
