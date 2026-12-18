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

public struct ChatRow: Identifiable, Sendable {
    public let id: URL
    public let images: [URL]
}

public actor Library {
    public nonisolated let generatedRoot: URL

    public init(generatedRoot: URL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".codex/generated_images", isDirectory: true)) {
        self.generatedRoot = generatedRoot.standardizedFileURL
    }

    public nonisolated func supportsChats(in folder: URL?) -> Bool {
        folder?.standardizedFileURL.path == generatedRoot.path
    }

    public func snapshot(in folder: URL, media: FolderMedia = .images) throws
        -> (files: [URL], rows: [ChatRow], modified: [URL: Date]) {
        let direct = try files(in: folder, media: media)
        let groups = try chats(in: folder, direct: direct, media: media)
        let all = supportsChats(in: folder) ? groups.flatMap(\.images) : direct
        var dates = [URL: Date]()
        var modified = [URL: Date]()
        for url in all {
            try Task.checkCancellation()
            let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            dates[url] = values?.creationDate ?? values?.contentModificationDate ?? .distantPast
            modified[url] = values?.contentModificationDate
        }
        let sorted = all.sorted { a, b in
            let left = dates[a] ?? .distantPast
            let right = dates[b] ?? .distantPast
            return left == right ? a.path.localizedStandardCompare(b.path) == .orderedAscending : left > right
        }
        try Task.checkCancellation()
        guard media == .images, supportsChats(in: folder) else { return (sorted, [], modified) }
        // The first occurrence of each chat is its newest image.
        var order = [URL]()
        var buckets = [URL: [URL]]()
        for url in sorted {
            let parent = url.deletingLastPathComponent()
            if buckets[parent] == nil { order.append(parent) }
            buckets[parent, default: []].append(url)
        }
        return (sorted, order.map { ChatRow(id: $0, images: buckets[$0] ?? []) }, modified)
    }

    public func images(in folder: URL) throws -> [URL] {
        try files(in: folder, media: .images)
    }

    private func files(in folder: URL, media: FolderMedia) throws -> [URL] {
        try Task.checkCancellation()
        let files = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .creationDateKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles])
        return try files.filter { url in
            try Task.checkCancellation()
            guard media.includes(url) else { return false }
            return try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    public func chats(in folder: URL, direct: [URL], media: FolderMedia = .images) throws -> [ChatRow] {
        try Task.checkCancellation()
        guard supportsChats(in: folder) else { return [] }
        var rows = direct.isEmpty ? [] : [ChatRow(id: folder, images: direct)]
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        let children = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        let directories = try children.filter { child in
            try Task.checkCancellation()
            let info = try child.resourceValues(forKeys: keys)
            return info.isDirectory == true && info.isSymbolicLink != true && info.isPackage != true
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        for child in directories {
            let files = try files(in: child, media: media)
            if !files.isEmpty { rows.append(ChatRow(id: child, images: files)) }
        }
        try Task.checkCancellation()
        return rows
    }
}
