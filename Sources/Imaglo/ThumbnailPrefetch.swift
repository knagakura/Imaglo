import Foundation
import GalleryCore

/// A viewport owns interest in a small moving window, never the decoded pixels.
@MainActor final class ThumbnailPrefetch {
    static let limit = 40
    private let queue: ThumbnailQueue
    private var snapshotID: UUID?
    private var requests: [URL: ImageRequest] = [:]
    private var previousOffset: CGFloat?
    private var backwards = false

    init(queue: ThumbnailQueue = .shared) { self.queue = queue }

    private func release(_ request: ImageRequest) {
        queue.cancel(request)
        if let snapshotID, FolderMedia.gifs.includes(request.url),
           let image = queue.cached(request.url, snapshotID: snapshotID) {
            queue.discardGIFPoster(request.url, matching: image)
        }
    }

    func cancel() {
        for request in requests.values { release(request) }
        requests.removeAll()
        snapshotID = nil
        previousOffset = nil
        backwards = false
    }

    func updateGrid(_ files: [URL], visible: [Int], offset: CGFloat, horizontal: Bool,
                    snapshotID: UUID, measured: @escaping (Int, URL, CGFloat) -> Void) {
        guard let first = visible.min(), let last = visible.max(),
              first >= 0, last < files.count else { cancel(); return }
        if let previousOffset, offset != previousOffset { backwards = offset < previousOffset }
        previousOffset = offset
        // One viewport at ordinary speeds. At rest, leave most of the budget to
        // upcoming rows rather than reading far to the right of every date.
        let cap = horizontal ? (first == 0 ? 3 : 12) : Self.limit
        let count = min(cap, max(4, visible.count))
        if backwards && first > 0 {
            update(files[max(0, first - count)..<first], snapshotID: snapshotID, reversed: true,
                   measured: horizontal ? measured : nil)
        } else {
            let start = last + 1
            update(files[start..<min(files.count, start + count)], snapshotID: snapshotID, measured: measured)
        }
    }

    func update(_ files: ArraySlice<URL>, snapshotID: UUID, reversed: Bool = false,
                measured: ((Int, URL, CGFloat) -> Void)? = nil) {
        let next = Set(files)
        for (url, request) in requests where self.snapshotID != snapshotID || !next.contains(url) {
            release(request)
            requests[url] = nil
        }
        self.snapshotID = snapshotID
        for step in 0..<files.count {
            let index = reversed ? files.endIndex - 1 - step : files.startIndex + step
            let url = files[index]
            guard requests[url] == nil else { continue }
            let request = ImageRequest(url)
            requests[url] = request
            queue.enqueue(request, snapshotID: snapshotID, prefetch: true) { image in
                if let image { measured?(index, url, CGFloat(image.height) / CGFloat(image.width)) }
            }
        }
    }
}
