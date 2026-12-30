import Foundation
import ImageIO
import QuartzCore

// Decode in file order, including frames a busy UI would have skipped.
// Only the layer needs the images after the first pass.
private actor GIFLoopReader {
    struct Frame {
        let image: CGImage
        let duration: Duration
        var bytes: Int { max(image.bytesPerRow, image.width * 4) * image.height }
    }

    private var source: CGImageSource?
    private var thumbnailPixels: Int?

    func start(_ url: URL, pixels: Int, available: Int) -> (first: Frame, count: Int, original: Bool)? {
        guard !Task.isCancelled, let source = GIFSource.open(url) else { return nil }
        let count = CGImageSourceGetCount(source)
        guard (2...4096).contains(count),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              (1...65535).contains(width), (1...65535).contains(height) else { return nil }
        self.source = source
        let perFrame = available / count
        if width * height * 4 > perFrame {
            let scale = Double(pixels) / Double(max(width, height))
            guard scale < 1, Double(width * height * 4) * scale * scale <= Double(perFrame) else { return nil }
            thumbnailPixels = pixels
        }
        guard let first = read(0), first.bytes <= perFrame else { return nil }
        return (first, count, thumbnailPixels == nil)
    }

    func batch(_ indices: Range<Int>, maxBytes: Int) -> [Frame]? {
        var frames: [Frame] = []
        for index in indices {
            guard !Task.isCancelled, let frame = read(index), frame.bytes <= maxBytes else { return nil }
            frames.append(frame)
        }
        if let source, indices.upperBound == CGImageSourceGetCount(source) { self.source = nil }
        return frames
    }

    private func read(_ index: Int) -> Frame? {
        guard let source else { return nil }
        return autoreleasepool {
            let image: CGImage?
            if let thumbnailPixels {
                image = PreviewDecoder.frame(source, index: index, maxPixels: thumbnailPixels)
            } else {
                let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
                image = CGImageSourceCreateImageAtIndex(source, index, options)
            }
            guard let image else { return nil }
            return Frame(image: image, duration: GIFTimeline.duration(GIFSource.delay(source, index)))
        }
    }
}

extension GIFPlayback {
    static let loopKey = "imaglo.gif"

    // Return false only when this tile needs streaming instead of a resident loop.
    static func playLoop(_ url: URL, target: Target, pixels: Int, pool: GIFDecodePool, layer: CALayer) async -> Bool {
        guard pool.availableBytes > 0 else { return false }
        let reader = GIFLoopReader()
        let first: GIFLoopReader.Frame
        let count: Int
        let original: Bool
        do {
            guard await pool.acquire(preview: false) else { return true }
            defer { pool.release() }
            guard target.pixels == pixels else { return true }
            guard let start = await reader.start(url, pixels: pixels, available: pool.availableBytes) else { return false }
            (first, count, original) = start
        }
        func stillVisible() -> Bool {
            guard !Task.isCancelled, let size = target.pixels else { return false }
            return original || size == pixels
        }

        let bytes = first.bytes * count
        guard pool.reserve(bytes) else { return false }
        defer { pool.releaseBytes(bytes) }
        guard stillVisible() else { return true }

        let start = layer.convertTime(CACurrentMediaTime(), from: nil)
        layer.contents = first.image
        var frames = [first.image]
        var ends = [first.duration]
        var elapsed = first.duration
        var showing = 0
        while frames.count < count {
            // Yield slots between small batches so other tiles and previews can start.
            guard await pool.acquire(preview: false) else { return true }
            defer { pool.release() }
            guard stillVisible() else { return true }
            let range = frames.count..<min(frames.count + 4, count)
            guard let next = await reader.batch(range, maxBytes: first.bytes) else { return false }
            guard stillVisible() else { return true }
            for frame in next {
                frames.append(frame.image)
                elapsed += frame.duration
                ends.append(elapsed)
            }
            // If preparation spans multiple frame intervals, show progress immediately.
            let now = Duration.seconds(layer.convertTime(CACurrentMediaTime(), from: nil) - start)
            if ends[showing] <= now {
                while showing + 1 < frames.count, ends[showing] <= now { showing += 1 }
                layer.contents = frames[showing]
            }
        }

        let animation = CAKeyframeAnimation(keyPath: "contents")
        animation.calculationMode = .discrete
        animation.values = frames + [first.image]
        animation.keyTimes = [0] + ends.map { NSNumber(value: $0 / elapsed) }
        animation.duration = elapsed / .seconds(1)
        animation.repeatCount = .infinity
        animation.beginTime = start
        defer {
            // A cancelled task may resume after its cell already has a new animation.
            if layer.animation(forKey: loopKey)?.beginTime == start {
                layer.removeAnimation(forKey: loopKey)
            }
        }
        while stillVisible() {
            // Rehosting a layer can discard animations. Keep the original clock.
            if layer.animation(forKey: loopKey) == nil {
                layer.add(animation, forKey: loopKey)
            }
            do { try await Task.sleep(for: .milliseconds(100)) } catch { break }
        }
        return true
    }
}
