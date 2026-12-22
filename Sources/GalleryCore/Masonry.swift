import Foundation
import CoreGraphics

public struct Masonry {
    public static let gap: CGFloat = 8
    private static let blockSize = 128
    public private(set) var frames: [CGRect]
    public var height: CGFloat { bottoms.last ?? 0 }
    private var bottoms: [CGFloat]
    private var ratios: [CGFloat]
    private var columns = 0
    private var tile: CGFloat = 0
    private var columnEnds: [[CGFloat]]
    private var firstDirtyBlock: Int?

    public init(width: CGFloat, side: CGFloat, ratios: [CGFloat]) {
        self.ratios = ratios
        frames = Array(repeating: .zero, count: ratios.count)
        bottoms = Array(repeating: 0, count: ratios.count)
        columnEnds = Array(repeating: [], count: (ratios.count + Self.blockSize - 1) / Self.blockSize)
        resize(width: width, side: side)
        prepare()
    }

    public static func columns(width: CGFloat, side: CGFloat) -> (count: Int, width: CGFloat) {
        let count = max(1, Int((width + gap) / (side + gap)))
        return (count, max(1, (width - CGFloat(count - 1) * gap) / CGFloat(count)))
    }

    public mutating func resize(width: CGFloat, side: CGFloat) {
        let (count, next) = Self.columns(width: width, side: side)
        guard count != columns || next != tile else { return }
        columns = count
        tile = next
        firstDirtyBlock = 0
    }

    public mutating func setRatio(_ ratio: CGFloat, at index: Int) {
        guard ratios[index] != ratio else { return }
        ratios[index] = ratio
        let block = index / Self.blockSize
        firstDirtyBlock = min(firstDirtyBlock ?? block, block)
    }

    /// Each placement depends only on the preceding column heights. Resume from the
    /// last clean checkpoint, even when several measurements arrive out of order.
    public mutating func prepare() {
        guard let start = firstDirtyBlock else { return }
        firstDirtyBlock = nil
        var heights = start == 0 ? Array(repeating: CGFloat.zero, count: columns) : columnEnds[start - 1]
        var bottom: CGFloat = start == 0 ? 0 : bottoms[start * Self.blockSize - 1]
        for block in start..<columnEnds.count {
            let first = block * Self.blockSize
            for index in first..<min(first + Self.blockSize, ratios.count) {
                var col = 0
                for i in 1..<columns where heights[i] < heights[col] { col = i }
                let ratio = ratios[index]
                let rect = CGRect(x: CGFloat(col) * (tile + Self.gap), y: heights[col],
                                  width: tile, height: tile * (ratio > 0 ? ratio : 1))
                frames[index] = rect
                heights[col] = rect.maxY + Self.gap
                bottom = max(bottom, rect.maxY)
                bottoms[index] = bottom
            }
            columnEnds[block] = heights
        }
    }

    public func visible(in rect: CGRect) -> [Int] {
        // Tops are ordered, but a tall tile can extend past many later tiles.
        var low = 0, high = bottoms.count
        while low < high {
            let mid = (low + high) / 2
            if bottoms[mid] < rect.minY { low = mid + 1 } else { high = mid }
        }
        var result = [Int]()
        while low < frames.count && frames[low].minY <= rect.maxY {
            if frames[low].intersects(rect) { result.append(low) }
            low += 1
        }
        return result
    }
}
