import GalleryCore
import QuickLookThumbnailing

/// Limit total work and serialize requests for the same URL, even across grids.
@MainActor final class ThumbnailQueue {
    static let shared = ThumbnailQueue()
    private static let limit = 4

    private struct Job {
        let request: ImageRequest
        let deliver: (CGImage?) -> Void
    }

    private let decode: @Sendable (URL) async -> CGImage?
    private var pending: [Job] = []
    private var running: [URL: (request: ImageRequest, task: Task<Void, Never>)] = [:]

    var isIdle: Bool { running.isEmpty && pending.isEmpty }

    init(decode: @escaping @Sendable (URL) async -> CGImage? = ThumbnailQueue.thumbnail) {
        self.decode = decode
    }

    func enqueue(_ request: ImageRequest, deliver: @escaping (CGImage?) -> Void) {
        pending.append(Job(request: request, deliver: deliver))
        start()
    }

    func cancel(_ request: ImageRequest) {
        pending.removeAll { $0.request == request }
        if let active = running[request.url], active.request == request { active.task.cancel() }
    }

    private func start() {
        while running.count < Self.limit,
              let index = pending.firstIndex(where: { running[$0.request.url] == nil }) {
            let job = pending.remove(at: index)
            let url = job.request.url
            let task = Task { [weak self, decode] in
                // A decoder may complete successfully after cancellation. Keep its
                // slot until it returns, but never deliver the cancelled result.
                let image = Task.isCancelled ? nil : await decode(url)
                guard let self else { return }
                running[url] = nil
                if !Task.isCancelled { job.deliver(image) }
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
