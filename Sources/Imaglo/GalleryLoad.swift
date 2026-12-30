import Foundation
import GalleryCore

// A new location starts empty. A refresh keeps the last successful view mounted.
struct GalleryLoad {
    struct Snapshot {
        let id: UUID
        let files: [URL]
        let rows: GalleryRows
        let modified: [URL: Date]

        func needsUpdate(_ url: URL, since previous: Snapshot?) -> Bool {
            guard let previous, id != previous.id else { return false }
            // Cross-folder albums don't scan file metadata. Recheck their visible tiles.
            guard let date = modified[url] else { return true }
            return previous.modified[url] != date
        }
    }

    private(set) var request = UUID()
    private(set) var displayed: Snapshot?
    private(set) var failure: String?

    var loading: Bool { request != displayed?.id && failure == nil }
    var initial: Bool { displayed == nil }

    func accepts(_ id: UUID) -> Bool { request == id && loading }

    mutating func refresh(replacingPending: Bool = false) {
        guard !loading || replacingPending else { return }
        failure = nil
        request = UUID()
    }

    mutating func finish(_ id: UUID, files: [URL] = [], rows: GalleryRows = GalleryRows(),
                         modified: [URL: Date] = [:], error: String? = nil) {
        guard accepts(id) else { return }
        failure = error
        if error == nil { displayed = Snapshot(id: id, files: files, rows: rows, modified: modified) }
    }
}
