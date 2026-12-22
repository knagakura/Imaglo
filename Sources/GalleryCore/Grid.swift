import Foundation

public enum TileSize: Int, CaseIterable, Sendable {
    case tiny = 88, small = 128, medium = 168, large = 224, huge = 320

    public func side(available: CGFloat) -> CGFloat {
        Masonry.columns(width: available, side: CGFloat(rawValue)).width
    }
}

public struct ImageRequest: Equatable, Sendable {
    public let url: URL
    private let generation = UUID()

    public init(_ url: URL) { self.url = url }

    public func accepts(_ result: Self, cancelled: Bool) -> Bool {
        !cancelled && self == result
    }
}
