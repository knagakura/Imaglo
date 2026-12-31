import Foundation
import UniformTypeIdentifiers

public enum FolderMedia: String, Sendable {
    case images, gifs, videos

    public func includes(_ url: URL) -> Bool {
        let ext = url.pathExtension
        switch self {
        case .images: return UTType(filenameExtension: ext)?.conforms(to: .image) == true
        case .gifs: return ext.lowercased() == "gif"
        case .videos: return UTType(filenameExtension: ext)?.conforms(to: .movie) == true
        }
    }
}

public enum GalleryRowID: Hashable, Sendable {
    case chat(URL)
    case day(Date?)
    case folder(URL, media: FolderMedia, includesDescendants: Bool = false)
    case tag(String, media: FolderMedia, source: MediaSource)

    public var tagName: String? {
        guard case .tag(let name, _, _) = self else { return nil }
        return name
    }
}

public struct ImageRow<ID: Hashable & Sendable>: Identifiable, Sendable {
    public let id: ID
    public fileprivate(set) var images: [URL]
}

public typealias ChatRow = ImageRow<URL>
public typealias GalleryRow = ImageRow<GalleryRowID>

public struct GalleryRows: Sendable {
    public fileprivate(set) var days: [GalleryRow] = []
    public fileprivate(set) var chats: [GalleryRow] = []
    public fileprivate(set) var folders: [GalleryRow] = []
    public fileprivate(set) var folderTags: [String: GalleryRow] = [:]
    public fileprivate(set) var tagNames: [String] = []

    public init() {}
    public var isEmpty: Bool { days.isEmpty && chats.isEmpty && folders.isEmpty }
}

public enum MediaSource: Hashable, Sendable {
    case combined
    case folder(URL)

    public var folderURL: URL? {
        if case .folder(let url) = self { return url }
        return nil
    }
}

public actor Library {
    public nonisolated let generatedRoot: URL
    public nonisolated let downloadsRoot: URL
    private let calendar: Calendar

    public init(
        generatedRoot: URL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/generated_images", isDirectory: true),
        downloadsRoot: URL = .downloadsDirectory,
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.generatedRoot = generatedRoot.standardizedFileURL
        self.downloadsRoot = downloadsRoot.standardizedFileURL
        self.calendar = calendar
    }

    public nonisolated func supportsChats(in folder: URL?) -> Bool {
        folder?.standardizedFileURL.path == generatedRoot.path
    }

    public nonisolated func isDownloads(_ folder: URL?) -> Bool {
        folder?.standardizedFileURL.path == downloadsRoot.path
    }

    public func snapshot(in folder: URL, media: FolderMedia = .images) throws
        -> (files: [URL], rows: GalleryRows, modified: [URL: Date]) {
        try snapshot(from: .folder(folder), media: media)
    }

    public func snapshot(from source: MediaSource, media: FolderMedia, byFolder: Bool = false,
                         maxFolderDepth: Int? = nil, includeDeeperFolders: Bool = true) throws
        -> (files: [URL], rows: GalleryRows, modified: [URL: Date]) {
        var entries = [Entry]()
        let rowDepth = byFolder ? max(0, maxFolderDepth ?? Int.max) : Int.max
        let scanDepth = includeDeeperFolders ? Int.max : rowDepth
        let foldDepth = includeDeeperFolders ? rowDepth : Int.max
        let roots = source.folderURL.map { [$0] } ?? [generatedRoot, downloadsRoot]
        var scanned = Set<URL>()
        for root in roots {
            try Task.checkCancellation()
            if source == .combined && !scanned.insert(root.resolvingSymlinksInPath()).inserted { continue }
            do {
                entries += try files(in: root, media: media, recursive: byFolder,
                                     maxDepth: scanDepth, foldDepth: foldDepth)
            } catch let error as CocoaError where source == .combined &&
                (error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile) {
                // Generated Images may not exist on this Mac.
                continue
            }
            if !byFolder, supportsChats(in: root) {
                for child in try chatFolders(in: root) {
                    entries += try files(in: child, media: media)
                }
            }
        }
        // A generated-image chat may itself be the other selected root.
        if roots.count > 1 {
            var paths = Set<String>()
            entries = entries.filter { paths.insert($0.url.path).inserted }
        }
        // Compare dates directly. Only ties need a natural path comparison.
        try Task.checkCancellation()
        entries.sort {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.url.path.localizedStandardCompare($1.url.path) == .orderedAscending
        }
        var sorted = [URL]()
        sorted.reserveCapacity(entries.count)
        var modified = [URL: Date](minimumCapacity: entries.count)
        var rows = GalleryRows()
        let groupDays = !byFolder && media == .images && source.folderURL != nil
        let groupChats = groupDays && supportsChats(in: source.folderURL)
        var directoryIndices: [URL: Int] = [:]
        var directories: [GalleryRow] = []
        var currentDay: Date?
        for entry in entries {
            try Task.checkCancellation()
            sorted.append(entry.url)
            modified[entry.url] = entry.modified
            for name in entry.tags {
                let id = GalleryRowID.tag(name, media: media, source: source)
                rows.folderTags[name, default: GalleryRow(id: id, images: [])].images.append(entry.url)
            }
            if byFolder || groupChats {
                let parent = entry.groupedUnder ?? entry.url.deletingLastPathComponent()
                if let index = directoryIndices[parent] {
                    directories[index].images.append(entry.url)
                } else {
                    // Normalize once per folder, just like the configured library roots.
                    let id: GalleryRowID = byFolder
                        ? .folder(parent.standardizedFileURL, media: media, includesDescendants: entry.groupedUnder != nil)
                        : .chat(parent)
                    directoryIndices[parent] = directories.count
                    directories.append(GalleryRow(id: id, images: [entry.url]))
                }
            }
            guard groupDays else { continue }

            // Newest first: a day is contiguous, but a chat can span multiple days.
            if entry.date == .distantPast {
                currentDay = nil
            } else if entry.date < (currentDay ?? .distantFuture) {
                currentDay = calendar.startOfDay(for: entry.date)
            }
            if rows.days.last?.id != .day(currentDay) {
                rows.days.append(GalleryRow(id: .day(currentDay), images: []))
            }
            rows.days[rows.days.count - 1].images.append(entry.url)
        }
        if byFolder {
            rows.folders = directories
            rows.tagNames = rows.folderTags.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        if groupChats { rows.chats = directories }
        try Task.checkCancellation()
        return (sorted, rows, modified)
    }

    public func images(in folder: URL) throws -> [URL] {
        try namedFiles(in: folder, media: .images)
    }

    private struct Entry {
        let url: URL
        let date: Date
        let modified: Date?
        let groupedUnder: URL?
        let tags: Set<String>
    }

    private func files(in folder: URL, media: FolderMedia, recursive: Bool = false,
                       maxDepth: Int = .max, foldDepth: Int = .max) throws -> [Entry] {
        try Task.checkCancellation()
        var keys: Set<URLResourceKey> = [.isRegularFileKey, .creationDateKey, .contentModificationDateKey]
        if recursive { keys.formUnion([.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]) }
        var types = [String: Bool]()
        var entries = [Entry]()
        var pending: [(URL, Int, URL?)] = [(folder, 0, nil)]
        while let (directory, depth, inheritedGroup) = pending.popLast() {
            try Task.checkCancellation()
            // Carry the boundary folder down the tree without shortening any file URL.
            let group = depth == foldDepth ? directory : inheritedGroup
            // The real path below the source supplies tags, even for folded rows.
            // Deduplicate repeated names once per directory, not once per file.
            let tags = depth == 0 ? Set<String>() : Set(directory.pathComponents.suffix(depth))
            let children: [URL]
            do {
                children = try FileManager.default.contentsOfDirectory(
                    at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
            } catch where directory != folder {
                // A protected or vanished subfolder must not hide the rest of the tree.
                continue
            }
            for url in children {
                try Task.checkCancellation()
                let ext = url.pathExtension
                if types[ext] == nil {
                    types[ext] = media.includes(url) || (recursive && media == .images && FolderMedia.videos.includes(url))
                }
                guard recursive || types[ext] == true else { continue }
                let info = try url.resourceValues(forKeys: keys)
                if recursive {
                    guard info.isSymbolicLink != true else { continue }
                    if info.isDirectory == true {
                        if depth < maxDepth, info.isPackage != true { pending.append((url, depth + 1, group)) }
                        continue
                    }
                }
                guard types[ext] == true, info.isRegularFile == true else { continue }
                entries.append(Entry(url: url, date: info.creationDate ?? info.contentModificationDate ?? .distantPast,
                                     modified: info.contentModificationDate, groupedUnder: group, tags: tags))
            }
        }
        return entries
    }

    private func namedFiles(in folder: URL, media: FolderMedia) throws -> [URL] {
        try files(in: folder, media: media).map(\.url).sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
    }

    public func chats(in folder: URL, direct: [URL], media: FolderMedia = .images) throws -> [ChatRow] {
        try Task.checkCancellation()
        guard supportsChats(in: folder) else { return [] }
        var rows = direct.isEmpty ? [] : [ChatRow(id: folder, images: direct)]
        let directories = try chatFolders(in: folder).sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        for child in directories {
            let files = try namedFiles(in: child, media: media)
            if !files.isEmpty { rows.append(ChatRow(id: child, images: files)) }
        }
        try Task.checkCancellation()
        return rows
    }

    private func chatFolders(in folder: URL) throws -> [URL] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        let children = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        return try children.filter { child in
            try Task.checkCancellation()
            let info = try child.resourceValues(forKeys: keys)
            return info.isDirectory == true && info.isSymbolicLink != true && info.isPackage != true
        }
    }
}
