import GalleryCore
import QuickLookThumbnailing

/// Limit total work and serialize requests for the same URL, even across grids.
@MainActor final class ThumbnailQueue {
    static let shared = ThumbnailQueue()
    private static let limit = 4
    private static let speculativeLimit = 2

    private struct Client {
        let request: ImageRequest
        let prefetch: Bool
        let deliver: (CGImage?) -> Void
    }

    // Once a tile joins a speculative read, dropping the prefetch must not cancel the tile.
    private final class Job {
        let url: URL
        let snapshotID: UUID?
        var clients: [Client]
        var speculative: Bool { clients.allSatisfy(\.prefetch) }

        init(_ client: Client, snapshotID: UUID?) {
            url = client.request.url
            self.snapshotID = snapshotID
            clients = [client]
        }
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
    private var pendingByURL: [URL: [Job]] = [:]
    private var running: [URL: (job: Job, task: Task<Void, Never>)] = [:]

    var isIdle: Bool { running.isEmpty && pending.isEmpty }

    init(cacheBytes: Int = 96 * 1024 * 1024,
         decode: @escaping @Sendable (URL) async -> CGImage? = ThumbnailQueue.thumbnail) {
        self.decode = decode
        cache.totalCostLimit = cacheBytes
        cache.countLimit = 192
    }

    func cached(_ url: URL, snapshotID: UUID) -> CGImage? {
        guard let entry = cache.object(forKey: url as NSURL), entry.snapshotID == snapshotID else { return nil }
        return entry.image
    }

    func discardGIFPoster(_ url: URL, matching image: CGImage) {
        guard FolderMedia.gifs.includes(url), cache.object(forKey: url as NSURL)?.image === image else { return }
        cache.removeObject(forKey: url as NSURL)
    }

    func enqueue(_ request: ImageRequest, snapshotID: UUID? = nil, prefetch: Bool = false,
                 deliver: @escaping (CGImage?) -> Void) {
        let url = request.url
        let client = Client(request: request, prefetch: prefetch, deliver: deliver)
        if let id = snapshotID {
            if let image = cached(url, snapshotID: id) {
                deliver(image)
                return
            }
            if let active = running[url], active.job.snapshotID == id, !active.task.isCancelled {
                active.job.clients.append(client)
                return
            }
            if let job = pendingByURL[url]?.first(where: { $0.snapshotID == id }) {
                job.clients.append(client)
                if !prefetch { start() }
                return
            }
        }
        let job = Job(client, snapshotID: snapshotID)
        pending.append(job)
        pendingByURL[url, default: []].append(job)
        if !prefetch || running.count < Self.speculativeLimit { start() }
    }

    func cancel(_ request: ImageRequest) {
        if let active = running[request.url] {
            active.job.clients.removeAll { $0.request == request }
            if active.job.clients.isEmpty { active.task.cancel() }
        }
        guard let waiting = pendingByURL[request.url] else { return }
        for job in waiting {
            job.clients.removeAll { $0.request == request }
            if job.clients.isEmpty, let index = pending.firstIndex(where: { $0 === job }) {
                _ = dequeue(at: index)
            }
        }
    }

    private func dequeue(at index: Int) -> Job {
        let job = pending.remove(at: index)
        pendingByURL[job.url]?.removeAll { $0 === job }
        if pendingByURL[job.url]?.isEmpty == true { pendingByURL[job.url] = nil }
        return job
    }

    private func start() {
        while running.count < Self.limit {
            // Keep two slots available for tiles even if the decoder ignores cancellation.
            let visible = pending.firstIndex { !$0.speculative && running[$0.url] == nil }
            let warm = running.count < Self.speculativeLimit
                ? pending.firstIndex { running[$0.url] == nil } : nil
            guard let index = visible ?? warm else { return }
            let job = dequeue(at: index)
            let url = job.url
            let task = Task(priority: job.speculative ? .utility : .userInitiated) { [weak self, decode] in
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
                    for client in job.clients { client.deliver(image) }
                }
                start()
            }
            running[url] = (job, task)
        }
    }

    nonisolated private static func thumbnail(_ url: URL) async -> CGImage? {
        if FolderMedia.videos.includes(url) {
            return await MoviePlayback.poster(url, maxPixels: 640)
        }
        if FolderMedia.gifs.includes(url) {
            return await GIFPlayback.poster(url)
        }
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 320, height: 320),
                                                   scale: 2, representationTypes: .thumbnail)
        let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        return result?.cgImage
    }
}
