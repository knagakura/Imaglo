import GalleryCore
import QuickLookThumbnailing

@MainActor final class ThumbnailQueue {
    static let shared = ThumbnailQueue()
    private struct Job {
        let request: ImageRequest
        let deliver: (CGImage?) -> Void
    }
    private var pending: [Job] = []
    private var running: [URL: (ImageRequest, Task<Void, Never>)] = [:]

    func enqueue(_ request: ImageRequest, deliver: @escaping (CGImage?) -> Void) {
        pending.append(Job(request: request, deliver: deliver))
        start()
    }

    func cancel(_ request: ImageRequest) {
        pending.removeAll { $0.request == request }
        if let active = running[request.url], active.0 == request { active.1.cancel() }
    }

    private func start() {
        while running.count < 4,
              let index = pending.firstIndex(where: { running[$0.request.url] == nil }) {
            let job = pending.remove(at: index)
            let url = job.request.url
            let task = Task {
                let image: CGImage?
                if FolderMedia.videos.includes(url) {
                    image = await MoviePlayback.poster(url, maxPixels: 640)
                } else if FolderMedia.gifs.includes(url) {
                    image = await PreviewDecoder.load(url, maxPixels: 640)
                } else {
                    let request = QLThumbnailGenerator.Request(fileAt: url,
                        size: CGSize(width: 320, height: 320), scale: 2, representationTypes: .thumbnail)
                    let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
                    image = result?.cgImage
                }
                job.deliver(image)
                running[url] = nil
                start()
            }
            running[url] = (job.request, task)
        }
    }
}
