import Foundation

public struct GalleryQuery: Equatable, Sendable {
    public let text: String
    private let files: [URL]

    public init(_ text: String, files: [URL]) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.files = files
    }

    public func matches() async throws -> Set<URL>? {
        guard !text.isEmpty else { return nil }
        var found = Set<URL>()
        for url in files {
            try Task.checkCancellation()
            if url.lastPathComponent.localizedStandardContains(text) { found.insert(url) }
        }
        return found
    }

    public static func byName(_ urls: [URL]) async -> [URL] {
        let entries = urls.map { (url: $0, name: $0.lastPathComponent) }
        return entries.sorted {
            let comparison = $0.name.localizedStandardCompare($1.name)
            return comparison == .orderedSame ? $0.url.path < $1.url.path : comparison == .orderedAscending
        }.map(\.url)
    }
}
