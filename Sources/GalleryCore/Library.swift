import Foundation
import UniformTypeIdentifiers

public enum FolderMedia: Sendable {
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

    public init() {}
    public var isEmpty: Bool { days.isEmpty && chats.isEmpty }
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

    public func snapshot(from source: MediaSource, media: FolderMedia) throws
        -> (files: [URL], rows: GalleryRows, modified: [URL: Date]) {
        var entries = [Entry]()
        let roots = source.folderURL.map { [$0] } ?? [generatedRoot, downloadsRoot]
        var scanned = Set<URL>()
        for root in roots {
            try Task.checkCancellation()
            if source == .combined && !scanned.insert(root.resolvingSymlinksInPath()).inserted { continue }
            do {
                entries += try files(in: root, media: media)
            } catch let error as CocoaError where source == .combined &&
                (error.code == .fileReadNoSuchFile || error.code == .fileNoSuchFile) {
                // Generated Images may not exist on this Mac.
                continue
            }
            if supportsChats(in: root) {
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
        let groupDays = media == .images && source.folderURL != nil
        let groupChats = groupDays && supportsChats(in: source.folderURL)
        var chatIndices: [URL: Int] = [:]
        var currentDay: Date?
        for entry in entries {
            try Task.checkCancellation()
            sorted.append(entry.url)
            modified[entry.url] = entry.modified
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

            if groupChats {
                let chat = entry.url.deletingLastPathComponent()
                if let index = chatIndices[chat] {
                    rows.chats[index].images.append(entry.url)
                } else {
                    chatIndices[chat] = rows.chats.count
                    rows.chats.append(GalleryRow(id: .chat(chat), images: [entry.url]))
                }
            }
        }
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
    }

    private func files(in folder: URL, media: FolderMedia) throws -> [Entry] {
        try Task.checkCancellation()
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .creationDateKey, .contentModificationDateKey]
        let files = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        var types = [String: Bool]()
        return try files.compactMap { url in
            try Task.checkCancellation()
            let ext = url.pathExtension
            if types[ext] == nil { types[ext] = media.includes(url) }
            guard types[ext] == true else { return nil }
            let info = try url.resourceValues(forKeys: keys)
            guard info.isRegularFile == true else { return nil }
            return Entry(url: url, date: info.creationDate ?? info.contentModificationDate ?? .distantPast,
                         modified: info.contentModificationDate)
        }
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
