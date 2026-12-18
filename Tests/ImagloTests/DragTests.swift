import AppKit
import GalleryCore
import Testing
@testable import Imaglo

// Outside a window AppKit resets recognizer state immediately after each callback.
private final class OffscreenPan: ChatRowPan {
    private var phase: NSGestureRecognizer.State = .possible
    override var state: NSGestureRecognizer.State {
        get { phase }
        set { phase = newValue }
    }
}

enum RowInput: CaseIterable {
    case horizontal, vertical, pull, shortRow, selected, held, modified, doubleClick, click, wheel
}

@MainActor
@Test(arguments: RowInput.allCases)
func chatRowsDistinguishPanningFromFileDrags(input: RowInput) throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let count = input == .shortRow ? 2 : 12
    let files = (0..<count).map { root.appendingPathComponent("\($0).png") }
    var updates = 0
    let pull = PullToRefresh()
    let model = CollectionGrid(files: files, size: .tiny, square: false, horizontal: true,
                               chatPull: { phase, dy in
                                   pull.receive(phase, dy: dy, atTop: true) { updates += 1 }
                               }, commit: { _ in Issue.record("Scrolling must not change the order") })
    let source = model.makeCoordinator()
    let row = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(row, coordinator: source) }
    let list = NSScrollView(frame: CGRect(x: 0, y: 0, width: 480, height: 360))
    let document = NSView(frame: CGRect(x: 0, y: 0, width: 480, height: 960))
    list.documentView = document
    row.frame = CGRect(x: 0, y: 400, width: 480, height: 104)
    document.addSubview(row)
    list.layoutSubtreeIfNeeded()
    list.contentView.scroll(to: CGPoint(x: 0, y: 300))
    row.layoutSubtreeIfNeeded()
    let grid = try #require(row.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    row.layoutSubtreeIfNeeded()
    let installed = try #require(grid.gestureRecognizers.compactMap { $0 as? ChatRowPan }.first)
    #expect(installed.delaysPrimaryMouseButtonEvents)
    let pan = OffscreenPan(target: nil, action: nil)
    grid.addGestureRecognizer(pan)
    let path = IndexPath(item: 1, section: 0)
    let frame = try #require(grid.item(at: path)).view.frame
    let start = grid.convert(CGPoint(x: frame.midX, y: frame.midY), to: nil)
    let initialY = list.contentView.bounds.minY
    func mouse(_ type: NSEvent.EventType, _ time: Double, _ dx: CGFloat = 0, _ dy: CGFloat = 0) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: start.x + dx, y: start.y + dy),
            modifierFlags: input == .modified ? [.command] : [], timestamp: time, windowNumber: 0,
            context: nil, eventNumber: 0, clickCount: input == .doubleClick ? 2 : 1, pressure: 1))
    }
    if input == .wheel {
        let cgEvent = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                                           wheel1: 0, wheel2: -12, wheel3: 0))
        let wheel = try #require(NSEvent(cgEvent: cgEvent))
        row.scrollWheel(with: wheel)
        let during = try mouse(.leftMouseDown, wheel.timestamp + 0.05)
        let after = try mouse(.leftMouseDown, wheel.timestamp + 0.3)
        #expect(!source.collectionView(grid, canDragItemsAt: [path], with: during))
        #expect(source.collectionView(grid, canDragItemsAt: [path], with: after))
        return
    }
    if input == .selected { grid.selectionIndexPaths = [path] }
    let selection = grid.selectionIndexPaths
    pan.mouseDown(with: try mouse(.leftMouseDown, 1))
    switch input {
    case .pull:
        pan.mouseDragged(with: try mouse(.leftMouseDragged, 1.03, 2, -40))
        pan.mouseDragged(with: try mouse(.leftMouseDragged, 1.15, 4, -80))
        #expect(updates == 0)
        #expect(pull.progress == 1)
        pan.mouseUp(with: try mouse(.leftMouseUp, 1.20, 4, -80))
    case .shortRow:
        pan.mouseDragged(with: try mouse(.leftMouseDragged, 1.03, -16))
        #expect(pan.state == .began)
        #expect(row.contentView.bounds.minX == 0)
        pan.mouseUp(with: try mouse(.leftMouseUp, 1.1, -16))
        #expect(pan.state == .ended)
    case .horizontal:
        pan.mouseDragged(with: try mouse(.leftMouseDragged, 1.04, -32, 1))
        pan.mouseDragged(with: try mouse(.leftMouseDragged, 1.4, -48, 40))
        #expect(row.contentView.bounds.minX == 48)
        #expect(list.contentView.bounds.minY == initialY)
        pan.mouseUp(with: try mouse(.leftMouseUp, 1.5, -48, 40))
    case .vertical:
        pan.mouseDragged(with: try mouse(.leftMouseDragged, 1.05, -2, 24))
        #expect(row.contentView.bounds.minX == 0)
        #expect(list.contentView.bounds.minY == initialY - 24)
        pan.mouseUp(with: try mouse(.leftMouseUp, 1.1, -2, 24))
    case .held:
        pan.mouseDragged(with: try mouse(.leftMouseDragged, 1.03, 1, 2))
        pan.mouseDragged(with: try mouse(.leftMouseDragged, 1.25, -30))
        #expect(pan.state == .failed)
        #expect(row.contentView.bounds.minX == 0)
    case .click:
        pan.mouseUp(with: try mouse(.leftMouseUp, 1.1))
        #expect(pan.state == .failed)
    case .selected, .modified, .doubleClick:
        #expect(pan.state == .failed)
    case .wheel: break
    }
    #expect(grid.selectionIndexPaths == selection)
    #expect(updates == (input == .pull ? 1 : 0))
}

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

    var filtered = replacement
    filtered.canReorder = false
    source.update(filtered, in: scroll)
    grid.beginReorder(number: 17, indices: [1])
    #expect(!grid.finishReorder(number: 17, at: before))
    let export = source.collectionView(grid, pasteboardWriterForItemAt: path(1)) as? NSURL
    #expect(export == replacement.files[1] as NSURL)
    #expect(commits.count == 2)
}
