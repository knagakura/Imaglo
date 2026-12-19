import GalleryCore
import SwiftUI

enum GallerySection: String, CaseIterable {
    case folder = "フォルダ"
    case gifs = "GIF"
    case videos = "動画"
    case favorites = "お気に入り"
    case uploaded = "アップロード済み"
    case hidden = "非表示"

    var symbol: String {
        switch self {
        case .folder: "folder"
        case .gifs: "square.stack.3d.forward.dottedline"
        case .videos: "film"
        case .favorites: "star"
        case .uploaded: "checkmark.circle"
        case .hidden: "eye.slash"
        }
    }

    var media: FolderMedia? {
        switch self {
        case .folder: .images
        case .gifs: .gifs
        case .videos: .videos
        case .favorites, .uploaded, .hidden: nil
        }
    }

    var hasSourcePicker: Bool { self == .gifs || self == .videos }

    func source(browsing folder: URL?, choices: [GallerySection: MediaSource]) -> MediaSource? {
        if hasSourcePicker { return choices[self] ?? .combined }
        return self == .folder ? folder.map(MediaSource.folder) : nil
    }

    func orderScope(folder: URL?) -> String {
        let path = folder?.path ?? ""
        switch self {
        case .folder: return "folder:" + path
        case .gifs: return "gifs:" + (folder?.path ?? "combined")
        case .videos: return "videos:" + (folder?.path ?? "combined")
        default: return "album:" + symbol
        }
    }

    func emptyMessage(filtered: Bool) -> String {
        let noun = self == .videos ? "動画" : self == .gifs ? "GIF" : media == nil ? "項目" : "画像"
        return (filtered ? "該当する" : "") + noun + "がありません"
    }

    func includes(_ flags: ImageFlags) -> Bool {
        if self == .hidden { return flags.contains(.hidden) }
        guard !flags.contains(.hidden) else { return false }
        return media != nil || (self == .favorites ? flags.contains(.favorite) : flags.contains(.uploaded))
    }

    func visibleFiles(_ files: [URL], marks: MarkSnapshot, matching matches: Set<URL>? = nil) -> [URL] {
        if media != nil && !marks.hasHidden && matches == nil { return files }
        return files.filter { includes(marks.flags[$0] ?? []) && matches?.contains($0) != false }
    }

    func members(_ marks: MarkSnapshot) -> [URL] {
        marks.newest.filter { url in
            let flags = marks.flags[url] ?? []
            switch self {
            case .folder, .gifs, .videos: return false
            case .favorites: return flags.contains(.favorite)
            case .uploaded: return flags.contains(.uploaded)
            case .hidden: return flags.contains(.hidden)
            }
        }
    }
}

@MainActor @Observable
final class GalleryCatalog {
    static let shared = GalleryCatalog(store: MarkStore(directory: URL.applicationSupportDirectory.appending(path:
        Bundle.main.bundleIdentifier == "local.imaglo.viewer.preview" ? "Imaglo Preview" : "Imaglo")))
    private let store: MarkStore
    private(set) var marks = MarkSnapshot.empty
    var error: String?

    init(store: MarkStore) { self.store = store }

    func refresh() async throws {
        let loaded = try await store.load()
        if loaded.revision > marks.revision { marks = loaded }
    }

    func toggle(_ flag: ImageFlags, files: [URL]) {
        Task {
            do {
                let updated = try await store.toggle(flag, for: files)
                if updated.revision > marks.revision { marks = updated }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct ImageCommand {
    let title: String
    let symbol: String
    var dismissPreview = false
    let perform: @MainActor () -> Void
}

@MainActor
struct ImageActions {
    var marks = MarkSnapshot.empty
    var transfer: ImageTransfer?
    var showInGallery: ((URL) -> Void)?
    var exitShuffle: (() -> Void)?
    var mark: (ImageFlags, [URL]) -> Void = { _, _ in }

    func commands(for urls: [URL]) -> [ImageCommand] {
        guard !urls.isEmpty else { return [] }
        func toggle(_ flag: ImageFlags, _ add: String, _ remove: String, _ symbol: String, _ off: String) -> ImageCommand {
            let all = urls.allSatisfy { marks.flags[$0]?.contains(flag) == true }
            return ImageCommand(title: all ? remove : add, symbol: all ? off : symbol,
                                dismissPreview: flag == .hidden) { mark(flag, urls) }
        }
        var commands = [
            toggle(.favorite, "お気に入りに追加", "お気に入りから削除", "star", "star.slash"),
            toggle(.uploaded, "アップロード済みにする", "アップロード済みを解除", "checkmark.circle", "circle"),
            toggle(.hidden, "非表示にする", "再表示する", "eye.slash", "eye")
        ]
        if let showInGallery, let url = urls.first, urls.count == 1 {
            commands.insert(ImageCommand(title: "元の一覧で表示", symbol: "rectangle.grid.2x2",
                                         dismissPreview: true) { showInGallery(url) }, at: 0)
        }
        if let transfer {
            let isImage = urls.count == 1 && !FolderMedia.videos.includes(urls[0])
            commands.append(ImageCommand(title: isImage ? "画像をコピー" : "ファイルをコピー",
                                         symbol: "doc.on.doc") { transfer.copy(urls) })
        }
        commands.append(ImageCommand(title: "Finderに表示", symbol: "folder") {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        })
        return commands
    }
}
