import Foundation

/// A fixed draw. Refreshes can remove missing files but never insert new ones.
public struct ShuffleSession: Identifiable, Sendable {
    public let id = UUID()
    public private(set) var files: [URL]

    public init?(_ candidates: [URL], avoiding previous: [URL]? = nil) {
        guard candidates.count > 1 else { return nil }
        files = candidates.shuffled()
        if files == (previous ?? candidates) { files.swapAt(0, 1) }
    }

    public mutating func keepOnly(_ available: Set<URL>) {
        files.removeAll { !available.contains($0) }
    }
}
