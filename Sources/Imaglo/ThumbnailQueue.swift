import GalleryCore
import QuickLookThumbnailing

/// Limit total work and serialize requests for the same URL, even across grids.
@MainActor final class ThumbnailQueue {
    static let shared = ThumbnailQueue()
    private static let limit = 4

    private struct Job {
        let request: ImageRequest
        let snapshotID: UUID?
        let deliver: (CGImage?) -> Void
    }

    private final class Cached {
        let snapshotID: UUID
        let image: CGImage

        init(_ image: CGImage, snapshotID: UUID) {
            self.snapshotID = snapshotID
            self.image = image
        }
    }

    private let cache = NSCache<NSURL, Cached>()
    private let decode: @Sendable (URL) async -> CGImage?
    private var pending: [Job] = []
    private var running: [URL: (request: ImageRequest, task: Task<Void, Never>)] = [:]

    var isIdle: Bool { running.isEmpty && pending.isEmpty }

    init(cacheBytes: Int = 96 * 1024 * 1024,
         decode: @escaping @Sendable (URL) async -> CGImage? = ThumbnailQueue.thumbnail) {
        self.decode = decode
        cache.totalCostLimit = cacheBytes
        cache.countLimit = 192
    }

    func enqueue(_ request: ImageRequest, snapshotID: UUID? = nil, deliver: @escaping (CGImage?) -> Void) {
        let job = Job(request: request, snapshotID: snapshotID, deliver: deliver)
        if deliverCached(job) { return }
        pending.append(job)
        start()
    }

    // A successful refresh replaces the snapshot, including in albums without file dates.
    private func deliverCached(_ job: Job) -> Bool {
        guard let id = job.snapshotID, let entry = cache.object(forKey: job.request.url as NSURL),
              entry.snapshotID == id else { return false }
        job.deliver(entry.image)
        return true
    }

    func cancel(_ request: ImageRequest) {
        pending.removeAll { $0.request == request }
        if let active = running[request.url], active.request == request { active.task.cancel() }
    }

    private func start() {
        while running.count < Self.limit,
              let index = pending.firstIndex(where: { running[$0.request.url] == nil }) {
            let job = pending.remove(at: index)
            // Another grid may have finished the same request while this one was waiting.
            if deliverCached(job) { continue }
            let url = job.request.url
            let task = Task { [weak self, decode] in
                // A decoder may complete successfully after cancellation. Keep its
                // slot until it returns, but never deliver the cancelled result.
                let image = Task.isCancelled ? nil : await decode(url)
                guard let self else { return }
                running[url] = nil
                if !Task.isCancelled {
                    if let image, let id = job.snapshotID {
                        let cost = image.bytesPerRow * image.height
                        if cost <= cache.totalCostLimit {
                            cache.setObject(Cached(image, snapshotID: id), forKey: url as NSURL, cost: cost)
                        }
                    }
                    job.deliver(image)
                }
                start()
            }
            running[url] = (job.request, task)
        }
    }

    nonisolated private static func thumbnail(_ url: URL) async -> CGImage? {
        if FolderMedia.videos.includes(url) {
            return await MoviePlayback.poster(url, maxPixels: 640)
        }
        if FolderMedia.gifs.includes(url) {
            return await PreviewDecoder.load(url, maxPixels: 640)
        }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 320, height: 320),
                                                   scale: 2, representationTypes: .thumbnail)
        let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        return result?.cgImage
    }
}
