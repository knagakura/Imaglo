import AppKit
import GalleryCore
import Testing
@testable import Imaglo

@Test func onlyTheFirstLoadReplacesGalleryContent() throws {
    var load = GalleryLoad()
    #expect(load.initial && load.loading)
    let original = load.request
    load.finish(original)
    #expect(!load.initial && !load.loading)
    load.refresh()
    let refresh = load.request
    #expect(refresh != original)
    #expect(!load.initial && load.loading && load.displayed?.id == original)
    load.refresh()
    #expect(load.request == refresh)
    load.finish(refresh, error: "offline")
    #expect(!load.initial && !load.loading && load.failure == "offline")
    #expect(load.displayed?.id == original)
    load.refresh()
    let retry = load.request
    #expect(load.loading && load.failure == nil && !load.initial)
    load.finish(retry)
    #expect(load.displayed?.id == retry && !load.loading)

    load.refresh()
    let stale = load.request
    load = GalleryLoad()
    load.finish(stale)
    load.finish(stale, error: "late failure")
    #expect(load.initial && load.loading && load.failure == nil)
    load.finish(load.request, error: "unavailable")
    #expect(load.initial && !load.loading && load.failure == "unavailable")
}

@MainActor
@Test(arguments: [(false, false), (false, true), (true, false)])
func refreshCarriesVisibleThumbnailsAndSelectionToNewSlots(horizontal: Bool, square: Bool) throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let files = (0..<3).map { root.appendingPathComponent("\($0).png") }
    let new = root.appendingPathComponent("new.png")
    let dates = Dictionary(uniqueKeysWithValues: files.map { ($0, Date.distantPast) })
    var load = GalleryLoad()
    load.finish(load.request, modified: dates)
    func model(_ list: [URL]) -> CollectionGrid {
        CollectionGrid(files: list, size: .tiny, square: square, horizontal: horizontal,
                       snapshot: load.displayed, commit: { _ in })
    }
    let initial = model(files)
    let source = initial.makeCoordinator()
    let scroll = initial.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame = CGRect(x: 0, y: 0, width: 640, height: horizontal ? 104 : 400)
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    func path(_ index: Int) -> IndexPath { IndexPath(item: index, section: 0) }
    let canvas = try #require(CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8,
        bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let first = try #require(grid.item(at: path(0)) as? Tile)
    let image = try #require(canvas.makeImage())
    first.show(files[0], square: square, thumbnail: image) { _, _ in }
    grid.selectionIndexPaths = [path(0)]
    load.refresh()
    source.update(model(files), in: scroll)
    #expect(grid.item(at: path(0)) === first && first.thumbnail === image)
    load.finish(load.request, modified: dates)
    source.update(model(files), in: scroll)
    #expect(grid.item(at: path(0)) === first && first.thumbnail === image)
    source.update(model([new] + files), in: scroll)
    grid.layoutSubtreeIfNeeded()
    let shifted = try #require(grid.item(at: path(1)) as? Tile)
    #expect(shifted.url == files[0] && shifted.thumbnail === image)
    #expect(grid.selectedFiles == [files[0]])
    #expect((grid.item(at: path(0)) as? Tile)?.thumbnail == nil)
}

@MainActor
@Test func samePathEditsReplacePixelsOnlyAfterTheNewThumbnailArrives() async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let file = root.appendingPathComponent("file.gif")
    let library = Library()
    func write(width: Int) throws {
        let canvas = try #require(CGContext(data: nil, width: width, height: 32, bitsPerComponent: 8,
            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try #require(canvas.makeImage())
        let out = try #require(CGImageDestinationCreateWithURL(file as CFURL, "com.compuserve.gif" as CFString, 1, nil))
        CGImageDestinationAddImage(out, image, nil)
        try #require(CGImageDestinationFinalize(out))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(1700000000 + width))],
                                               ofItemAtPath: file.path)
    }
    try write(width: 32)
    var load = GalleryLoad()
    let before = try await library.snapshot(in: root)
    let listed = try #require(before.files.first)
    let originalDate = try #require(before.modified[listed])
    load.finish(load.request, modified: before.modified)
    let initial = CollectionGrid(files: before.files, size: .tiny, square: false,
                                 allowsPlayback: false, snapshot: load.displayed, commit: { _ in })
    let source = initial.makeCoordinator()
    let scroll = initial.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame = CGRect(x: 0, y: 0, width: 320, height: 320)
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    let tile = try #require(grid.item(at: IndexPath(item: 0, section: 0)) as? Tile)
    func waitForThumbnail() async throws -> CGImage {
        let deadline = ContinuousClock.now + .seconds(3)
        while tile.thumbnail == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        return try #require(tile.thumbnail)
    }
    let original = try await waitForThumbnail()
    try write(width: 64)
    load.refresh()
    let after = try await library.snapshot(in: root)
    #expect(before.files == after.files)
    let updatedDate = try #require(after.modified[listed])
    #expect(originalDate != updatedDate)
    load.finish(load.request, modified: after.modified)
    var next = initial
    next.snapshot = load.displayed
    source.update(next, in: scroll)
    let photo = try #require(tile.view.layer?.sublayers?.first)
    #expect((photo.contents as AnyObject?) === original)
    let replacement = try await waitForThumbnail()
    #expect(replacement.width == 2 * replacement.height)
    #expect((photo.contents as AnyObject?) === replacement)
    let deadline = ContinuousClock.now + .seconds(3)
    while tile.view.frame.height == tile.view.frame.width && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
        grid.layoutSubtreeIfNeeded()
    }
    #expect(tile.view.frame.width == 2 * tile.view.frame.height)
}

@MainActor
@Test func feedbackFiresOnceAndSmallReversalsDoNotDisarmThePull() {
    let pull = PullToRefresh()
    var feedback = 0
    var updates = 0
    func move(_ phase: PullToRefresh.Phase, x: CGFloat = 0, y: CGFloat = 0) {
        pull.receive(phase, dx: x, dy: y, atTop: true, feedback: { feedback += 1 }) { updates += 1 }
    }
    move(.began)
    var last = pull.offset
    for _ in 0..<72 {
        move(.changed, y: 1)
        #expect(pull.offset > last)
        last = pull.offset
    }
    #expect(feedback == 1 && pull.armed && updates == 0)
    move(.changed, x: 3, y: -1)
    #expect(pull.armed)
    move(.changed, y: -11)
    #expect(!pull.armed)
    move(.changed, y: 100)
    #expect(pull.armed && feedback == 1 && pull.offset <= 5)
    move(.changed, y: -24)
    move(.ended)
    #expect(updates == 1)
    move(.began, y: 75)
    move(.changed, y: -20)
    move(.ended)
    #expect(updates == 1 && feedback == 2)
    move(.wheel, y: 80)
    pull.cancel()
    #expect(feedback == 2)
}

@MainActor
@Test func aPullRefreshesOnlyOnceOnRelease() {
    let pull = PullToRefresh()
    var updates = 0
    func send(_ phase: PullToRefresh.Phase, _ y: CGFloat = 0) {
        pull.receive(phase, dy: y, atTop: true) { updates += 1 }
    }
    send(.began)
    send(.changed, 71)
    send(.ended)
    #expect(updates == 0)
    send(.began, 10)
    send(.changed, 62)
    #expect(pull.progress == 1)
    #expect(updates == 0)
    send(.changed, 30)
    send(.ended)
    send(.ended)
    send(.changed, 100)
    send(.ended)
    #expect(updates == 1)
    #expect(pull.progress == 0)
    send(.began, 72)
    send(.ended)
    #expect(updates == 2)
}

@MainActor
@Test func reachingTopReversingAndHorizontalSwipesDoNotRefresh() {
    let pull = PullToRefresh()
    func send(_ phase: PullToRefresh.Phase, x: CGFloat = 0, y: CGFloat = 0, top: Bool = true) {
        pull.receive(phase, dx: x, dy: y, atTop: top) { Issue.record("Unexpected reload") }
    }
    send(.began, y: 15, top: false)
    send(.changed, y: 100)
    send(.ended)
    send(.began, x: -50, y: 4)
    send(.changed, y: 100)
    send(.ended)
    send(.began, y: 90)
    send(.changed, y: -30)
    send(.ended)
    send(.began, y: 90)
    send(.cancelled)
    send(.ended)
    send(.began, y: 90)
    send(.ended, top: false)
    #expect(pull.progress == 0)
}

@MainActor
@Test func wheelBurstsWaitForIdleAndCancelWhenLeavingTheGallery() async throws {
    let pull = PullToRefresh()
    var updates = 0
    func tick(top: Bool = true) {
        pull.receive(.wheel, dy: 24, atTop: top) { updates += 1 }
    }
    tick(top: false)
    for _ in 0..<4 { tick() }
    #expect(pull.progress == 0)
    pull.cancel()
    for _ in 0..<5 { tick() }
    #expect(pull.progress == 1)
    pull.cancel()
    try await Task.sleep(for: .milliseconds(250))
    #expect(updates == 0)
    for _ in 0..<5 { tick() }
    #expect(updates == 0)
    let deadline = ContinuousClock.now + .seconds(2)
    while updates == 0 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(updates == 1)
    #expect(pull.progress == 0)
}
