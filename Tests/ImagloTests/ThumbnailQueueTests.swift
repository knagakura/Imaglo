import AppKit
import GalleryCore
import Testing
@testable import Imaglo

/// A deliberately uncooperative decoder. Only the test decides when each read finishes.
@MainActor
private final class ControlledDecoder {
    private var reads: [URL: CheckedContinuation<CGImage?, Never>] = [:]
    private(set) var started: [URL] = []

    func read(_ url: URL) async -> CGImage? {
        guard reads[url] == nil else {
            Issue.record("Concurrent reads of the same file")
            return nil
        }
        started.append(url)
        return await withCheckedContinuation { reads[url] = $0 }
    }

    func finish(_ url: URL, with image: CGImage? = nil) throws {
        let read = reads.removeValue(forKey: url)
        try #require(read).resume(returning: image)
    }

    func releaseAll() {
        for read in reads.values { read.resume(returning: nil) }
        reads.removeAll()
    }
}

@MainActor
private func waitFor(_ ready: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(3)
    while !ready() && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(ready())
}

private func testThumbnail() throws -> CGImage {
    let canvas = try #require(CGContext(data: nil, width: 40, height: 80, bitsPerComponent: 8,
        bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    return try #require(canvas.makeImage())
}

@Test @MainActor func simultaneousGridsAndReusedTilesShareOnlyTheCurrentSnapshot() async throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    let decoder = ControlledDecoder()
    let queue = ThumbnailQueue { await decoder.read($0) }
    let first = Tile(thumbnails: queue)
    let second = Tile(thumbnails: queue)
    defer {
        first.clear()
        second.clear()
        decoder.releaseAll()
    }
    let id = UUID()
    let image = try testThumbnail()
    var ratios = [CGFloat]()
    first.show(url, square: false, snapshotID: id) { _, ratio in ratios.append(ratio) }
    second.show(url, square: false, snapshotID: id) { _, ratio in ratios.append(ratio) }
    try await waitFor { decoder.started == [url] }
    try decoder.finish(url, with: image)
    try await waitFor { queue.isIdle }
    #expect(first.thumbnail === image && second.thumbnail === image)
    first.prepareForReuse()
    first.show(url, square: false, snapshotID: id) { _, ratio in ratios.append(ratio) }
    #expect(first.thumbnail === image && ratios == [2, 2, 2])
    #expect(decoder.started == [url])

    let refreshed = UUID()
    first.refresh(snapshotID: refreshed) { _, ratio in ratios.append(ratio) }
    #expect(first.thumbnail == nil)
    try await waitFor { decoder.started.count == 2 }
    let replacement = try testThumbnail()
    try decoder.finish(url, with: replacement)
    try await waitFor { queue.isIdle }
    second.prepareForReuse()
    second.show(url, square: false, snapshotID: refreshed) { _, ratio in ratios.append(ratio) }
    #expect(first.thumbnail === replacement && second.thumbnail === replacement)
    #expect(decoder.started.count == 2 && ratios.count == 5)
}

@Test @MainActor func cancelledFailedAndOversizedThumbnailsAreNeverReused() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    let id = UUID()
    let decoder = ControlledDecoder()
    defer { decoder.releaseAll() }
    let queue = ThumbnailQueue { await decoder.read($0) }
    let request = ImageRequest(url)
    let image = try testThumbnail()
    queue.enqueue(request, snapshotID: id) { _ in Issue.record("Cancelled request delivered") }
    try await waitFor { decoder.started.count == 1 }
    queue.cancel(request)
    try decoder.finish(url, with: image)
    try await waitFor { queue.isIdle }
    queue.enqueue(ImageRequest(url), snapshotID: id) { result in #expect(result == nil) }
    try await waitFor { decoder.started.count == 2 }
    try decoder.finish(url)
    try await waitFor { queue.isIdle }
    queue.enqueue(ImageRequest(url), snapshotID: id) { result in #expect(result === image) }
    try await waitFor { decoder.started.count == 3 }
    try decoder.finish(url, with: image)
    try await waitFor { queue.isIdle }

    let tiny = ThumbnailQueue(cacheBytes: 1024) { await decoder.read($0) }
    for expected in 4...5 {
        tiny.enqueue(ImageRequest(url), snapshotID: id) { result in #expect(result === image) }
        try await waitFor { decoder.started.count == expected }
        try decoder.finish(url, with: image)
        try await waitFor { tiny.isIdle }
    }
}

@Test @MainActor func visibleTilesJoinRunningAndQueuedPrefetchWithoutWaitingBehindIt() async throws {
    let files = (0..<8).map { URL.temporaryDirectory.appendingPathComponent("\($0).png") }
    let decoder = ControlledDecoder()
    let queue = ThumbnailQueue { await decoder.read($0) }
    let prefetch = ThumbnailPrefetch(queue: queue)
    defer { prefetch.cancel(); decoder.releaseAll() }
    let id = UUID()
    let image = try testThumbnail()
    prefetch.update(files[0..<6], snapshotID: id)
    try await waitFor { decoder.started.count >= 2 }
    #expect(Set(decoder.started) == Set(files.prefix(2)))

    var delivered = [URL]()
    for i in [0, 4, 7] {
        queue.enqueue(ImageRequest(files[i]), snapshotID: id) { result in
            #expect(result === image)
            delivered.append(files[i])
        }
    }
    try await waitFor { decoder.started.count == 4 }
    #expect(Set(decoder.started) == Set([0, 1, 4, 7].map { files[$0] }))
    prefetch.cancel()
    for i in [7, 1, 4, 0] { try decoder.finish(files[i], with: image) }
    try await waitFor { queue.isIdle }
    #expect(Set(delivered) == Set([0, 4, 7].map { files[$0] }))
    #expect(decoder.started.count == 4)
}

@Test @MainActor func lookaheadIsBoundedAndAdvancesWithoutRepeatingTheOverlappingRange() async throws {
    let files = await Task.detached {
        let root = URL.temporaryDirectory
        return (0..<10_000).map { root.appendingPathComponent("\($0).png", isDirectory: false) }
    }.value
    let image = try testThumbnail()
    let queue = ThumbnailQueue(cacheBytes: 1) { _ in image }
    let prefetch = ThumbnailPrefetch(queue: queue)
    defer { prefetch.cancel() }
    let id = UUID()
    var measured = [Int]()
    func advance(_ start: Int) {
        prefetch.updateGrid(files, visible: Array(start..<(start + 100)), offset: CGFloat(start),
                            horizontal: false, snapshotID: id) { index, _, _ in measured.append(index) }
    }
    advance(0)
    try await waitFor { queue.isIdle }
    #expect(measured.sorted() == Array(100..<140))
    advance(5)
    try await waitFor { queue.isIdle }
    #expect(measured.sorted() == Array(100..<145))
    advance(9_898)
    try await waitFor { queue.isIdle }
    #expect(measured.sorted().suffix(2) == [9_998, 9_999] && measured.count == 47)
}

@Test @MainActor func rowPrefetchMeasuresOnTheLeftAndIgnoresLayoutCompensation() async throws {
    let files = (0..<20).map { URL.temporaryDirectory.appendingPathComponent("\($0).png") }
    let image = try testThumbnail()
    let queue = ThumbnailQueue { _ in image }
    let prefetch = ThumbnailPrefetch(queue: queue)
    defer { prefetch.cancel() }
    let id = UUID()
    var measured = Set<Int>()
    func advance(_ first: Int, x: CGFloat) {
        prefetch.updateGrid(files, visible: Array(first..<(first + 4)), offset: x,
                            horizontal: true, snapshotID: id) { index, url, ratio in
            #expect(files[index] == url && ratio == 2)
            measured.insert(index)
        }
    }
    advance(8, x: 400)
    try await waitFor { queue.isIdle }
    measured.removeAll()
    advance(7, x: 365)
    try await waitFor { queue.isIdle }
    #expect(measured == [3, 4, 5, 6])
    prefetch.adjustOffset(by: 168)
    advance(6, x: 365 + 168 - 16)
    try await waitFor { queue.isIdle }
    #expect(measured == [2, 3, 4, 5, 6])
}

@Test @MainActor func reversingAndRefreshingDiscardStaleLookahead() async throws {
    let files = (0..<100).map { URL.temporaryDirectory.appendingPathComponent("\($0).png") }
    let decoder = ControlledDecoder()
    let queue = ThumbnailQueue { await decoder.read($0) }
    let prefetch = ThumbnailPrefetch(queue: queue)
    defer { prefetch.cancel(); decoder.releaseAll() }
    let original = UUID()
    let image = try testThumbnail()
    prefetch.updateGrid(files, visible: [10, 11, 12, 13], offset: 200, horizontal: false,
                        snapshotID: original) { _, _, _ in Issue.record("Stale measurement") }
    try await waitFor { decoder.started.count == 2 }
    #expect(Set(decoder.started) == Set(files[14...15]))
    prefetch.updateGrid(files, visible: [8, 9, 10, 11], offset: 100, horizontal: false,
                        snapshotID: original) { _, _, _ in Issue.record("Measured behind viewport") }
    for i in [14, 15] { try decoder.finish(files[i], with: image) }
    try await waitFor { decoder.started.count == 4 }
    #expect(Set(decoder.started.suffix(2)) == Set(files[6...7]))
    let refreshed = UUID()
    prefetch.update(files[7...7], snapshotID: refreshed)
    try decoder.finish(files[6], with: image)
    try decoder.finish(files[7], with: image)
    try await waitFor { decoder.started.count == 5 }
    #expect(decoder.started.last == files[7])
    let replacement = try testThumbnail()
    try decoder.finish(files[7], with: replacement)
    try await waitFor { queue.isIdle }
    var hit: CGImage?
    queue.enqueue(ImageRequest(files[7]), snapshotID: refreshed) { hit = $0 }
    #expect(hit === replacement && queue.isIdle)
}

@Test @MainActor func thumbnailQueueCancelsBothQueuedAndRunningJobs() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let requests = (0..<6).map { ImageRequest(root.appendingPathComponent("\($0).png")) }
    let decoder = ControlledDecoder()
    defer { decoder.releaseAll() }
    let queue = ThumbnailQueue { await decoder.read($0) }
    var delivered: Set<URL> = []
    for request in requests {
        queue.enqueue(request) { _ in delivered.insert(request.url) }
    }
    try await waitFor { decoder.started.count >= 4 }
    #expect(Set(decoder.started) == Set(requests.prefix(4).map(\.url)))
    queue.cancel(requests[0])
    queue.cancel(requests[4])
    try decoder.finish(requests[0].url)
    try await waitFor { decoder.started.count == 5 }
    #expect(decoder.started.last == requests[5].url)
    decoder.releaseAll()
    try await waitFor { queue.isIdle }
    #expect(delivered == Set([1, 2, 3, 5].map { requests[$0].url }))
}

@Test @MainActor func reusedTileRejectsAnOlderReadThatFinishesLast() async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let old = root.appendingPathComponent("old.png")
    let new = root.appendingPathComponent("new.png")
    let decoder = ControlledDecoder()
    let queue = ThumbnailQueue { await decoder.read($0) }
    let tile = Tile(thumbnails: queue)
    defer {
        tile.clear()
        decoder.releaseAll()
    }
    let image = try testThumbnail()
    var measured: [URL] = []
    tile.show(old, square: false) { url, _ in measured.append(url) }
    try await waitFor { decoder.started == [old] }
    tile.show(new, square: false) { url, _ in measured.append(url) }
    try await waitFor { decoder.started == [old, new] }
    try decoder.finish(new, with: image)
    try await waitFor { tile.thumbnail === image }
    try decoder.finish(old)
    try await waitFor { queue.isIdle }
    #expect(measured == [new])
    #expect(tile.url == new && tile.thumbnail === image)

    tile.refresh { _, _ in Issue.record("Superseded refresh delivered pixels") }
    try await waitFor { decoder.started.count == 3 }
    tile.refresh { _, _ in Issue.record("Reused tile delivered pixels") }
    #expect(tile.thumbnail == nil)
    try decoder.finish(new, with: image)
    try await waitFor { decoder.started.count == 4 }
    #expect(tile.thumbnail == nil)
    tile.prepareForReuse()
    try decoder.finish(new, with: image)
    try await waitFor { queue.isIdle }
    #expect(tile.url == nil && tile.thumbnail == nil)
    #expect(tile.view.layer?.sublayers?.first?.contents == nil)
}
