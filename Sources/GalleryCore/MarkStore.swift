import Foundation

public struct ImageFlags: OptionSet, Codable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let favorite = ImageFlags(rawValue: 1)
    public static let hidden = ImageFlags(rawValue: 2)
    public static let uploaded = ImageFlags(rawValue: 4)
}

public struct MarkSnapshot: Sendable {
    public let revision: Int
    public let flags: [URL: ImageFlags]
    public let newest: [URL]
    public let hasHidden: Bool
    public static let empty = MarkSnapshot(revision: 0, flags: [:], newest: [])

    init(revision: Int, flags: [URL: ImageFlags], newest: [URL]) {
        self.revision = revision
        self.flags = flags
        self.newest = newest
        hasHidden = flags.values.contains { $0.contains(.hidden) }
    }
}

public actor MarkStore {
    private struct Record: Codable {
        var url: URL
        var bookmark: Data?
        var flags: ImageFlags
        let created: Date
    }

    private let file: URL
    private var records: [URL: Record]?
    private var unavailable: Set<URL> = []
    private var revision = 0

    public init(directory: URL) {
        file = directory.appendingPathComponent("Marks.plist")
    }

    public func load() throws -> MarkSnapshot {
        var entries: [Record]
        if let records {
            entries = Array(records.values)
        } else {
            do {
                entries = try PropertyListDecoder().decode([Record].self, from: Data(contentsOf: file))
            } catch CocoaError.fileReadNoSuchFile {
                entries = []
            }
        }
        var resolved: [URL: Record] = [:]
        var missing: Set<URL> = []
        for var record in entries {
            try Task.checkCancellation()
            // Resolve locally without prompting or mounting an unavailable volume.
            if let data = record.bookmark {
                var stale = false
                if let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting],
                                      relativeTo: nil, bookmarkDataIsStale: &stale) {
                    let parent = record.url.deletingLastPathComponent()
                    // A bookmark can follow a trashed file. Keep its marks for
                    // Put Back, but never browse the file inside the Trash.
                    if url != record.url, Self.isInTrash(url) {
                        missing.insert(record.url)
                        resolved[record.url] = record
                        continue
                    }
                    let sameFolder = parent.resolvingSymlinksInPath() == url.deletingLastPathComponent().resolvingSymlinksInPath()
                    let resolvedURL = sameFolder ? parent.appendingPathComponent(url.lastPathComponent) : url
                    if stale || record.url != resolvedURL { record.bookmark = (try? url.bookmarkData()) ?? data }
                    record.url = resolvedURL
                }
            }
            record.flags.formUnion(resolved[record.url]?.flags ?? [])
            resolved[record.url] = record
            if !FileManager.default.isReadableFile(atPath: record.url.path) {
                missing.insert(record.url)
            }
        }
        records = resolved
        unavailable = missing
        return snapshot(resolved)
    }

    private static func isInTrash(_ url: URL) -> Bool {
        var relation: FileManager.URLRelationship = .other
        try? FileManager.default.getRelationship(&relation, of: .trashDirectory,
                                                 in: .userDomainMask, toItemAt: url)
        return relation == .contains
    }

    public func toggle(_ flag: ImageFlags, for files: [URL]) throws -> MarkSnapshot {
        if records == nil { _ = try load() }
        var next = records ?? [:]
        let remove = files.allSatisfy { next[$0]?.flags.contains(flag) == true }
        for url in Set(files) {
            var record = next[url] ?? Record(url: url, bookmark: try? url.bookmarkData(), flags: [],
                created: (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date())
            if remove { record.flags.remove(flag) } else { record.flags.insert(flag) }
            next[url] = record.flags.isEmpty ? nil : record
        }
        let data = try PropertyListEncoder().encode(Array(next.values))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
        records = next
        unavailable.subtract(files)
        return snapshot(next)
    }

    private func snapshot(_ items: [URL: Record]) -> MarkSnapshot {
        revision += 1
        let ordered = items.values.filter { !unavailable.contains($0.url) }.sorted {
            $0.created == $1.created ? $0.url.path < $1.url.path : $0.created > $1.created
        }
        return MarkSnapshot(revision: revision, flags: items.mapValues(\.flags), newest: ordered.map(\.url))
    }
}
