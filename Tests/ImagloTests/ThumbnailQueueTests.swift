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
    let canvas = try #require(CGContext(data: nil, width: 40, height: 80, bitsPerComponent: 8,
        bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let image = try #require(canvas.makeImage())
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
