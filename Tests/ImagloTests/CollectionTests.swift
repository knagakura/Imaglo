import AppKit
import GalleryCore
import ImageIO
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
@Test(arguments: [false, true], [false, true])
func shiftClickSelectsTheDisplayedRangeWithinOneGrid(horizontal: Bool, square: Bool) throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = (0..<36).map { root.appendingPathComponent("\($0).png") }
    func model(_ urls: [URL]) -> CollectionGrid {
        CollectionGrid(files: urls, size: .tiny, square: square, horizontal: horizontal,
                       preview: { _ in Issue.record("Selection opened a preview") },
                       commit: { _ in Issue.record("Selection reordered files") })
    }
    let initial = model(files)
    let source = initial.makeCoordinator()
    let scroll = initial.makeScrollView(source: source)
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 600, height: 300),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = scroll
    defer {
        CollectionGrid.dismantleNSView(scroll, coordinator: source)
        window.contentView = nil
    }
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    func click(_ index: Int, flags: NSEvent.ModifierFlags = .shift) throws {
        let path = IndexPath(item: index, section: 0)
        grid.scrollToItems(at: [path], scrollPosition: horizontal ? .centeredHorizontally : .centeredVertically)
        grid.layoutSubtreeIfNeeded()
        let view = try #require(grid.item(at: path)?.view)
        let point = view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        func mouse(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        grid.mouseDown(with: try mouse(.leftMouseDown))
        grid.mouseUp(with: try mouse(.leftMouseUp))
    }

    try click(3, flags: [])
    try #require(grid.selectedFiles == [files[3]])
    try click(5)
    #expect(grid.selectedFiles == Array(files[3...5]))
    try click(1)
    #expect(grid.selectedFiles == Array(files[1...3]))
    try click(2)
    #expect(grid.selectedFiles == Array(files[2...3]))
    try click(5, flags: [.command, .shift])
    #expect(grid.selectedFiles == Array(files[2...5]))
    try click(33)
    #expect(grid.selectedFiles == Array(files[3...33]))
    grid.beginReorder(number: 7, indices: IndexSet(integersIn: 3...33))
    try click(32)
    grid.cancelOperation(nil)
    #expect(grid.selectedFiles == Array(files[3...33]))
    let reordered = Array(files.reversed())
    source.update(model(reordered), in: scroll)
    grid.layoutSubtreeIfNeeded()
    try click(30)
    #expect(grid.selectedFiles == Array(reordered[30...32]))
    grid.cancelOperation(nil)
    try click(1)
    #expect(grid.selectedFiles == [reordered[1]])
    try click(3, flags: .command)
    #expect(grid.selectedFiles == [reordered[1], reordered[3]])
    try click(5, flags: [.command, .shift])
    #expect(grid.selectedFiles == [reordered[1]] + Array(reordered[3...5]))
    let inserted = [root.appendingPathComponent("new.png")] + reordered
    source.update(model(inserted), in: scroll)
    grid.layoutSubtreeIfNeeded()
    try click(2)
    #expect(grid.selectedFiles == Array(inserted[2...4]))
    #expect(!window.isVisible)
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
@Test func shuffledGridEscapesOneLayerAtATime() throws {
    _ = NSApplication.shared
    let files = (0..<10).map { URL.temporaryDirectory.appendingPathComponent("\($0).png") }
    var exits = 0
    var actions = ImageActions()
    actions.exitShuffle = { exits += 1 }
    let model = CollectionGrid(files: files, size: .tiny, square: true,
                               actions: actions, canReorder: false, commit: { _ in Issue.record("Unexpected drop") })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame = CGRect(x: 0, y: 0, width: 480, height: 360)
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    model.position.focus(files[3])
    #expect(grid.selectedFiles == [files[3]])
    grid.cancelOperation(nil)
    #expect(exits == 0)
    #expect(grid.selectedFiles.isEmpty)
    grid.cancelOperation(nil)
    #expect(exits == 1)
}

@MainActor
@Test func chatRowResizesAfterThumbnailLoads() async throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    let bitmap = try #require(CGContext(data: nil, width: 300, height: 600, bitsPerComponent: 8,
        bytesPerRow: 1200, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    bitmap.setFillColor(NSColor.red.cgColor)
    bitmap.fill(CGRect(x: 0, y: 0, width: 300, height: 600))
    let image = try #require(bitmap.makeImage())
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))

    let model = CollectionGrid(files: [url], size: .medium, square: false, horizontal: true, commit: { _ in })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame = CGRect(x: 0, y: 0, width: 520, height: 352)
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    scroll.layoutSubtreeIfNeeded()
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    let path = IndexPath(item: 0, section: 0)
    let tile = try #require(grid.item(at: path) as? Tile)
    #expect(tile.view.frame.width == 168)
    let deadline = ContinuousClock.now + .seconds(5)
    while tile.view.frame.height == 168 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
        grid.layoutSubtreeIfNeeded()
    }
    #expect(source.ratios[url] == 2)
    #expect(grid.item(at: path) === tile)
    #expect(tile.view.frame.size == CGSize(width: 168, height: 336))
}

@MainActor
@Test(arguments: [CGFloat(2), CGFloat(0.5)])
func lateRowHeightKeepsTheCurrentImageStillWhileScrollingLeft(ratio: CGFloat) async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = (0..<24).map { root.appendingPathComponent("\($0).gif", isDirectory: false) }
    let image = try #require(CGContext(data: nil, width: 64, height: Int(64 * ratio), bitsPerComponent: 8,
        bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let out = try #require(CGImageDestinationCreateWithURL(files[8] as CFURL, "com.compuserve.gif" as CFString, 1, nil))
    CGImageDestinationAddImage(out, image, nil)
    try #require(CGImageDestinationFinalize(out))

    let model = CollectionGrid(files: files, size: .medium, square: false, horizontal: true,
                               allowsPlayback: false, commit: { _ in })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 696, height: 352),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = scroll
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source); window.contentView = nil }
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    let layout = try #require(grid.collectionViewLayout)
    let changed = IndexPath(item: 8, section: 0)
    let center = IndexPath(item: 10, section: 0)
    func move(to x: CGFloat) {
        scroll.contentView.scroll(to: NSPoint(x: x, y: 0))
        scroll.reflectScrolledClipView(scroll.contentView)
        grid.layoutSubtreeIfNeeded()
    }
    func screenX() throws -> CGFloat {
        let tile = try #require(grid.item(at: center) as? Tile)
        #expect(tile.url == files[10])
        return tile.view.convert(tile.view.bounds, to: scroll).midX
    }
    let start = try #require(layout.layoutAttributesForItem(at: changed)).frame.minX
    #expect(abs(start - CGFloat(8 * (168 + 8))) <= 0.5)
    move(to: start + 440)
    move(to: start + 80)
    #expect(layout.layoutAttributesForItem(at: changed)?.frame.width == 168)
    let before = try screenX()
    move(to: start + 64)
    let moved = try screenX()
    #expect(moved == before + 16)
    let deadline = ContinuousClock.now + .seconds(5)
    while layout.layoutAttributesForItem(at: changed)?.frame.height == 168 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
        grid.layoutSubtreeIfNeeded()
    }
    #expect(layout.layoutAttributesForItem(at: changed)?.frame.size == CGSize(width: 168, height: 168 * ratio))
    #expect(scroll.contentView.bounds.minX == start + 64)
    let after = try screenX()
    #expect(abs(after - (before + 16)) <= 0.5)
    #expect(!window.isVisible)
}

@MainActor
@Test func rowHeightBatchesPreserveMotionInBothDirectionsAndRespectTheEdges() throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let files = (0..<80).map { root.appendingPathComponent("\($0).gif", isDirectory: false) }
    let model = CollectionGrid(files: files, size: .medium, square: false, horizontal: true, commit: { _ in })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 184),
                          styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = scroll
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source); window.contentView = nil }
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    let layout = try #require(grid.collectionViewLayout)
    let clip = scroll.contentView
    func move(to x: CGFloat) {
        clip.scroll(to: NSPoint(x: x, y: 0))
        scroll.reflectScrolledClipView(clip)
        grid.layoutSubtreeIfNeeded()
    }
    func applyBatch(_ ratio: CGFloat) {
        source.ratios[files[12]] = ratio
        source.ratios[files[13]] = ratio
        layout.invalidateLayout()
        grid.layoutSubtreeIfNeeded()
    }
    #expect(scroll.horizontalScrollElasticity == .none)
    #expect(grid.frame.width >= layout.collectionViewContentSize.width)
    applyBatch(2)
    #expect(clip.bounds.minX == 0)
    let path = IndexPath(item: 36, section: 0)
    func centerX() throws -> CGFloat {
        let frame = try #require(layout.layoutAttributesForItem(at: path)).frame
        return frame.midX - clip.bounds.minX
    }
    move(to: try centerX() - clip.bounds.width / 2)
    grid.selectionIndexPaths = [path]
    for step in 0..<24 {
        let dx: CGFloat = step < 12 ? -12 : 12
        let previous = try centerX()
        move(to: clip.bounds.minX + dx)
        applyBatch(step.isMultiple(of: 2) ? 0.5 : 2)
        #expect(try centerX() == previous - dx)
        #expect(grid.selectedFiles == [files[36]])
    }
    move(to: layout.collectionViewContentSize.width - clip.bounds.width)
    source.ratios[files[79]] = 2
    layout.invalidateLayout()
    grid.layoutSubtreeIfNeeded()
    #expect(clip.bounds.maxX == layout.collectionViewContentSize.width)
    #expect(!window.isVisible)
}

@MainActor
@Test(arguments: TileSize.allCases)
func chatRowFitsEachImageAndKeepsOneGap(size: TileSize) throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = ["portrait", "wide", "square"].map { root.appendingPathComponent($0 + ".png") }
    func row(_ urls: [URL], square: Bool = false) -> CollectionGrid {
        CollectionGrid(files: urls, size: size, square: square, horizontal: true, commit: { _ in })
    }
    let model = row(files)
    let source = model.makeCoordinator()
    source.ratios = [files[0]: 2, files[1]: 0.5, files[2]: 1]
    let scroll = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    let side = CGFloat(size.rawValue)
    let width = 4 * side + 64
    scroll.frame = CGRect(x: 0, y: 0, width: width, height: 2 * side + 64)
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    scroll.layoutSubtreeIfNeeded()
    grid.reloadData()
    func frames() throws -> [CGRect] {
        grid.layoutSubtreeIfNeeded()
        return try files.indices.map { index in
            let tile = try #require(grid.item(at: IndexPath(item: index, section: 0)))
            return tile.view.frame
        }
    }

    let first = try frames()
    let reference = Masonry(width: width, side: side, ratios: [2, 0.5, 1]).frames
    #expect(first == reference)
    #expect(first[1].minX - first[0].maxX == 8)
    #expect(first[2].minX - first[1].maxX == 8)
    source.update(row(files, square: true), in: scroll)
    let squares = try frames()
    #expect(squares.map(\.minX) == first.map(\.minX))
    #expect(squares.allSatisfy { $0.width == reference[0].width && $0.height == $0.width })
    source.update(model, in: scroll)
    #expect(try frames() == first)

    source.update(row([files[2], files[0], files[1]]), in: scroll)
    #expect(try frames().map(\.size) == [reference[2].size, reference[0].size, reference[1].size])
    scroll.frame.size.width = 3 * side + 16
    scroll.layoutSubtreeIfNeeded()
    #expect(try frames().map(\.size) == [CGSize(width: side, height: side),
                                        CGSize(width: side, height: 2 * side),
                                        CGSize(width: side, height: side / 2)])
}

@MainActor
@Test(arguments: TileSize.allCases)
func squareColumnsKeepTheMasonryGapsWhenResized(size: TileSize) throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = (0..<24).map { root.appendingPathComponent("\($0).gif") }
    let model = CollectionGrid(files: files, size: size, square: true, commit: { _ in })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    let layout = try #require(grid.collectionViewLayout)
    let twoColumns = CGFloat(2 * size.rawValue + 8)
    for width: CGFloat in [264, 480, 696, 900, 1264, 1440, 1721, twoColumns - 1, twoColumns] {
        scroll.frame.size = CGSize(width: width, height: 400)
        scroll.layoutSubtreeIfNeeded()
        grid.layoutSubtreeIfNeeded()
        let columns = Masonry.columns(width: width, side: CGFloat(size.rawValue))
        for item in 0..<columns.count {
            let path = IndexPath(item: item, section: 0)
            let frame = try #require(layout.layoutAttributesForItem(at: path)?.frame)
            #expect(frame.minY == 0)
            #expect(abs(frame.minX - CGFloat(item) * (columns.width + 8)) < 1)
            #expect(abs(frame.width - columns.width) < 1)
        }
        let last = IndexPath(item: files.count - 1, section: 0)
        let frame = try #require(layout.layoutAttributesForItem(at: last)?.frame)
        #expect(abs(frame.maxY - layout.collectionViewContentSize.height) < 0.5)
        #expect(layout.layoutAttributesForElements(in: frame).map(\.indexPath) == [last])
    }
}

@MainActor
@Test func masonryTracksRatiosByFileAfterReorderingAndInsertion() throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = (0..<4).map { root.appendingPathComponent("\($0).gif") }
    let position = ScrollOffset()
    func model(_ urls: [URL]) -> CollectionGrid {
        CollectionGrid(files: urls, size: .tiny, square: false, position: position, commit: { _ in })
    }
    let initial = model(Array(files.prefix(3)))
    let source = initial.makeCoordinator()
    source.ratios = [files[0]: 2, files[1]: 0.5, files[2]: 1]
    let scroll = initial.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame = CGRect(x: 0, y: 0, width: 620, height: 480)
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    func ratios() throws -> [CGFloat] {
        grid.layoutSubtreeIfNeeded()
        return try source.model.files.indices.map { i in
            let path = IndexPath(item: i, section: 0)
            let rect = try #require(grid.collectionViewLayout?.layoutAttributesForItem(at: path)?.frame)
            return rect.height / rect.width
        }
    }
    #expect(try ratios() == [2, 0.5, 1])
    source.update(model([files[1], files[0], files[2]]), in: scroll)
    #expect(try ratios() == [0.5, 2, 1])
    source.update(model([files[3], files[1], files[0], files[2]]), in: scroll)
    #expect(try ratios() == [1, 0.5, 2, 1])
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
    let frameSize = NSRect(x: 0, y: 0, width: 620, height: horizontal ? 100 : 480)
    let window = NSWindow(contentRect: frameSize, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = scroll
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source); window.contentView = nil }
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
                           horizontal: horizontal, preview: { opened.append($0.url) }, commit: { _ in })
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
