import Foundation
import CoreGraphics

public struct Masonry {
    public let frames: [CGRect]
    public let height: CGFloat
    private let bottoms: [CGFloat]

    public init(width: CGFloat, side: CGFloat, ratios: [CGFloat]) {
        let gap: CGFloat = 8
        let count = max(1, Int((width + gap) / (side + gap)))
        let tile = max(1, (width - CGFloat(count - 1) * gap) / CGFloat(count))
        var heights = Array(repeating: CGFloat.zero, count: count)
        var rects = [CGRect]()
        var limits = [CGFloat]()
        for ratio in ratios {
            var col = 0
            for i in 1..<count where heights[i] < heights[col] { col = i }
            let rect = CGRect(x: CGFloat(col) * (tile + gap), y: heights[col],
                              width: tile, height: tile * (ratio > 0 ? ratio : 1))
            rects.append(rect)
            heights[col] = rect.maxY + gap
            limits.append(max(limits.last ?? 0, rect.maxY))
        }
        frames = rects
        bottoms = limits
        height = limits.last ?? 0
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
