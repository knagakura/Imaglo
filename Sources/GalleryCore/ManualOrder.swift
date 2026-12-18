import Foundation
import CryptoKit

public enum ManualOrder {
    public static func move<T>(_ items: [T], selected: IndexSet, before boundary: Int) -> [T] {
        guard (0...items.count).contains(boundary), let last = selected.last,
              last < items.count else { return items }
        var result = items
        let moving = selected.map { items[$0] }
        for range in selected.rangeView.reversed() { result.removeSubrange(range) }
        result.insert(contentsOf: moving, at: boundary - selected.count(in: 0..<boundary))
        return result
    }

    public static func replacingVisible(in files: [URL], with visible: [URL]) -> [URL] {
        let changed = Set(visible)
        guard changed.count == visible.count, changed.isSubset(of: files) else { return files }
        var iterator = visible.makeIterator()
        return files.map { changed.contains($0) ? (iterator.next() ?? $0) : $0 }
    }

    public static func merge(_ files: [URL], saved: [String]) -> [URL] {
        var remaining = Dictionary(uniqueKeysWithValues: files.map { ($0.path, $0) })
        let ordered = saved.compactMap { remaining.removeValue(forKey: $0) }
        return files.filter { remaining[$0.path] != nil } + ordered
    }
}

public actor OrderStore {
    public static let shared = OrderStore()
    private let directory: URL

    public init(directory: URL = URL.applicationSupportDirectory.appending(path: "Imaglo/Orders")) {
        self.directory = directory
    }

    private func file(_ scope: String) -> URL {
        let key = SHA256.hash(data: Data(scope.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(key + ".plist")
    }

    public func save(_ files: [URL], scope: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try PropertyListEncoder().encode(files.map(\.path))
        try data.write(to: file(scope), options: .atomic)
    }

    public func restore(_ files: [URL], scope: String) -> [URL] {
        guard let data = try? Data(contentsOf: file(scope)),
              let saved = try? PropertyListDecoder().decode([String].self, from: data) else { return files }
        return ManualOrder.merge(files, saved: saved)
    }
}
