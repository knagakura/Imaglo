import AppKit
import GalleryCore
import Testing
@testable import Imaglo

@MainActor
@Test func tileActionsStayInTheCornerAcrossSizesAndReuse() throws {
    _ = NSApplication.shared
    let tile = Tile()
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    tile.show(url, square: false) { _, _ in }
    defer { tile.clear() }
    let surface = try #require(tile.view as? TileSurface)
    tile.setFlags(.uploaded)
    let buttons = [surface.copyButton, surface.favoriteButton, surface.trashButton]
    for size in TileSize.allCases + [.tiny] {
        tile.size = size
        let side = CGFloat(size.rawValue)
        surface.frame.size = CGSize(width: side, height: side * 0.55)
        surface.layoutSubtreeIfNeeded()
        let visible = size == .tiny ? [surface.copyButton] : buttons
        for button in visible {
            #expect(!button.isHidden && button.isCurrent && button.image != nil)
            #expect(button.frame.width >= 22 && surface.bounds.contains(button.frame))
            #expect(surface.bounds.maxY - button.frame.maxY <= 6)
            #expect(!surface.badges.contains { !$0.isHidden && $0.frame.intersects(button.frame) })
        }
        if size == .tiny {
            #expect(surface.bounds.maxX - surface.copyButton.frame.maxX <= 6)
            #expect(buttons.dropFirst().allSatisfy { $0.isHidden && !$0.isCurrent })
        } else {
            #expect(surface.bounds.maxX - surface.trashButton.frame.maxX <= 6)
            #expect(surface.copyButton.frame.maxX < surface.favoriteButton.frame.minX)
            #expect(surface.favoriteButton.frame.maxX < surface.trashButton.frame.minX)
        }
    }
    #expect(surface.copyButton.toolTip == "画像をコピー")
    tile.setFlags([.favorite, .uploaded])
    tile.size = .small
    #expect(surface.favoriteButton.toolTip == "お気に入りから削除")
    #expect(surface.favoriteButton.contentTintColor == .systemYellow)
    let old = try #require(surface.trashButton.request)
    tile.prepareForReuse()
    #expect(buttons.allSatisfy { $0.isHidden && !$0.isCurrent })
    tile.show(url, square: true) { _, _ in }
    #expect(buttons.allSatisfy { $0.request != old })
    #expect(surface.favoriteButton.toolTip == "お気に入りに追加")
}

@MainActor
@Test(arguments: [false, true], [false, true])
func tileActionsFollowSizeEvenWhenColumnWidthStaysTheSame(horizontal: Bool, square: Bool) throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
    func gridModel(_ size: TileSize) -> CollectionGrid {
        CollectionGrid(files: [url], size: size, square: square, horizontal: horizontal, commit: { _ in })
    }
    let model = gridModel(.tiny)
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame.size = CGSize(width: 168, height: 240)
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    let tile = try #require(grid.item(at: IndexPath(item: 0, section: 0)) as? Tile)
    let surface = try #require(tile.view as? TileSurface)
    let request = try #require(surface.copyButton.request)
    let width = surface.bounds.width
    for size in [TileSize.tiny, .small, .tiny, .small] {
        source.update(gridModel(size), in: scroll)
        grid.layoutSubtreeIfNeeded()
        surface.layoutSubtreeIfNeeded()
        #expect(surface.bounds.width == width)
        #expect(surface.copyButton.request == request && !surface.copyButton.isHidden)
        for button in [surface.favoriteButton, surface.trashButton] {
            #expect(button.isHidden == (size == .tiny))
            #expect(button.request == (size == .tiny ? nil : request))
        }
        let rightmost = size == .tiny ? surface.copyButton : surface.trashButton
        #expect(surface.bounds.maxX - rightmost.frame.maxX <= 6)
    }
}

@MainActor
@Test(arguments: [false, true], [TileSize.tiny, .small])
func tileButtonsTargetOnlyTheClickedItemAndNeverStartVideo(horizontal: Bool, size: TileSize) async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = (0..<3).map { root.appendingPathComponent("\($0).mov") }
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let transfer = ImageTransfer(board: board)
    var trashed = [URL]()
    var starred = [URL]()
    let actions = ImageActions(transfer: transfer, requestTrash: { trashed.append($0) }, mark: { flag, urls in
        #expect(flag == .favorite)
        starred.append(contentsOf: urls)
    })
    let model = CollectionGrid(files: files, size: size, square: true, horizontal: horizontal,
                               actions: actions, commit: { _ in Issue.record("Unexpected file drag") })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame = CGRect(x: 0, y: 0, width: 440, height: 240)
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    let paths = files.indices.map { IndexPath(item: $0, section: 0) }
    grid.selectionIndexPaths = Set(paths.prefix(2))
    let tile = try #require(grid.item(at: paths[1]) as? Tile)
    let surface = try #require(tile.view as? TileSurface)
    surface.layoutSubtreeIfNeeded()
    let video = try #require(grid.gestureRecognizers.compactMap { $0 as? VideoClick }.first)
    for button in [surface.copyButton, surface.favoriteButton, surface.trashButton] {
        if size == .tiny && button !== surface.copyButton {
            #expect(button.isHidden && !button.isCurrent)
            button.performClick(nil)
            continue
        }
        let point = surface.convert(CGPoint(x: button.frame.midX, y: button.frame.midY), to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1,
                windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let down = try event(.leftMouseDown)
        #expect(grid.isTileButton(down))
        video.mouseDown(with: down)
        video.mouseUp(with: try event(.leftMouseUp))
        button.performClick(nil)
    }
    let targets = size == .tiny ? [] : [files[1]]
    #expect(starred == targets && trashed == targets)
    #expect(grid.selectedFiles == Array(files.prefix(2)))
    #expect(surface.copyButton.toolTip == "ファイルをコピー")
    let deadline = ContinuousClock.now + .seconds(2)
    while transfer.message == nil && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    #expect(board.string(forType: .fileURL) == files[1].absoluteString)
    // The old slot must not forward an action while dragging or after a rebind.
    grid.beginReorder(number: 11, indices: [1])
    surface.trashButton.performClick(nil)
    grid.endReorder()
    tile.show(files[2], square: true) { _, _ in }
    surface.trashButton.performClick(nil)
    #expect(trashed == targets)
}

@Test func trashRejectsReplacementsDirectoriesAndLinks() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let file = root.appendingPathComponent("one.png")
    let other = root.appendingPathComponent("other.png")
    let link = root.appendingPathComponent("link.png")
    try Data([1]).write(to: file)
    try fm.createSymbolicLink(at: link, withDestinationURL: file)
    await #expect(throws: CocoaError.self) { try await TrashItem.inspect(link) }
    await #expect(throws: CocoaError.self) { try await TrashItem.inspect(root) }
    let pending = try await TrashItem.inspect(file)
    try fm.moveItem(at: file, to: other)
    try Data([2]).write(to: file)
    await #expect(throws: TrashItem.ChangedFile.self) {
        try await pending.move { _ in Issue.record("Recycled another file") }
    }
    let fresh = try await TrashItem.inspect(file)
    await #expect(throws: CocoaError.self) {
        try await fresh.move { _ in throw CocoaError(.fileWriteNoPermission) }
    }
    #expect(try Data(contentsOf: file) == Data([2]))
    #expect(try Data(contentsOf: other) == Data([1]))
}
