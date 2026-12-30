import Foundation
import ImageIO
import QuartzCore

// Read each delay only when playback reaches it. Keep timing, never a bitmap array.
struct GIFTimeline {
    let count: Int
    private var ends: [Duration] = []

    init(count: Int) { self.count = count }

    static func duration(_ seconds: Double) -> Duration {
        // One centisecond is a valid GIF delay. Only replace invalid timings.
        guard seconds.isFinite, seconds >= 0.01, seconds <= 655.35 else { return .milliseconds(100) }
        return .milliseconds(Int((seconds * 100).rounded()) * 10)
    }

    mutating func frame(at elapsed: Duration, delay: (Int) -> Double) -> (index: Int, remaining: Duration)? {
        while ends.count < count && (ends.last ?? .zero) <= elapsed {
            guard !Task.isCancelled else { return nil }
            ends.append((ends.last ?? .zero) + Self.duration(delay(ends.count)))
        }
        guard let end = ends.last else { return nil }
        let position = elapsed < end ? elapsed : elapsed - end * Int(elapsed / end)
        var low = 0, high = ends.count - 1
        while low < high {
            let mid = (low + high) / 2
            if ends[mid] <= position { low = mid + 1 } else { high = mid }
        }
        return (low, ends[low] - position)
    }
}

enum GIFSource {
    static func open(_ url: URL) -> CGImageSource? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        return CGImageSourceCreateWithURL(url as CFURL, options)
    }

    static func delay(_ source: CGImageSource, _ index: Int) -> Double {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        return gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
            ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
    }
}

private actor GIFDecoder {
    struct Frame {
        let image: CGImage?
        let remaining: Duration?
        let buffered: Bool
    }

    private let url: URL
    private var source: CGImageSource?
    private var timeline = GIFTimeline(count: 0)
    private var loop: [Int: CGImage] = [:]
    private static let loopBudget = 16 * 1024 * 1024
    private var last: (index: Int, pixels: Int)?

    init(_ url: URL) { self.url = url }

    func frame(at elapsed: Duration, pixels: Int, poster: CGImage?, keepLoop: Bool) -> Frame? {
        guard !Task.isCancelled else { return nil }
        if source == nil {
            guard let opened = GIFSource.open(url) else { return nil }
            source = opened
            timeline = GIFTimeline(count: CGImageSourceGetCount(opened))
        }
        guard let source else { return nil }
        if !keepLoop || last?.pixels != pixels { loop.removeAll() }
        guard let frame = timeline.frame(at: elapsed, delay: { index in
            autoreleasepool { GIFSource.delay(source, index) }
        }), !Task.isCancelled else { return nil }
        if last?.index == frame.index && last?.pixels == pixels {
            return Frame(image: nil, remaining: frame.remaining, buffered: loop.count == timeline.count)
        }
        let image: CGImage?
        if let cached = loop[frame.index] {
            image = cached
        } else if frame.index == 0, let poster, max(poster.width, poster.height) >= pixels {
            image = poster
        } else {
            image = autoreleasepool {
                PreviewDecoder.frame(source, index: frame.index, maxPixels: pixels)
            }
        }
        guard let image else { return nil }
        // Keep a short loop only while visible. Long animations stream one frame ahead.
        if keepLoop, loop[frame.index] == nil,
           image.bytesPerRow * image.height <= Self.loopBudget / timeline.count {
            loop[frame.index] = image
        }
        last = (frame.index, pixels)
        return Frame(image: image, remaining: timeline.count == 1 ? nil : frame.remaining,
                     buffered: loop.count == timeline.count)
    }

    nonisolated static func poster(_ url: URL, maxPixels: Int) async -> CGImage? {
        guard !Task.isCancelled, let source = GIFSource.open(url) else { return nil }
        // An animated tile replaces the poster with display-sized frames once visible.
        let pixels = CGImageSourceGetCount(source) > 1 ? min(256, maxPixels) : maxPixels
        return autoreleasepool {
            PreviewDecoder.frame(source, index: 0, maxPixels: pixels)
        }
    }
}

@MainActor
enum GIFPlayback {
    enum Target {
        case preview(Int)
        case tile(@MainActor () -> Int?)

        var isPreview: Bool {
            if case .preview = self { return true }
            return false
        }

        @MainActor var pixels: Int? {
            switch self {
            case .preview(let pixels): pixels
            case .tile(let size): size()
            }
        }

        @MainActor func wait(until due: ContinuousClock.Instant, at size: Int) async -> Bool {
            // A clipped row can outlive its viewport. Don't retain a long-delay GIF there.
            while !Task.isCancelled, pixels == size {
                let now = ContinuousClock.now
                if now >= due { return true }
                let wake = isPreview ? due : min(due, now + .milliseconds(100))
                do { try await Task.sleep(until: wake, clock: .continuous) } catch { return false }
            }
            return false
        }
    }

    static func poster(_ url: URL) async -> CGImage? {
        let pool = GIFDecodePool.shared
        guard await pool.acquire(preview: false) else { return nil }
        defer { pool.release() }
        return await GIFDecoder.poster(url, maxPixels: 640)
    }

    static func play(_ url: URL, target: Target, poster: CGImage? = nil, pool: GIFDecodePool = .shared,
                     layer: CALayer? = nil,
                     display: (CGImage) -> Void) async -> Bool {
        while !Task.isCancelled {
            guard let pixels = target.pixels else {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
                continue
            }
            if let layer, await playLoop(url, target: target, pixels: pixels, pool: pool, layer: layer) {
                continue
            }
            if let result = await playVisible(url, target: target, poster: poster, pool: pool,
                                              streamingSize: layer == nil ? nil : pixels, display: display) {
                return result
            }
        }
        return false
    }

    // Leaving this scope drops the decoder, buffered frames and pending presentation together.
    private static func playVisible(_ url: URL, target: Target, poster: CGImage?,
                                    pool: GIFDecodePool, streamingSize: Int?,
                                    display: (CGImage) -> Void) async -> Bool? {
        let decoder = GIFDecoder(url)
        var origin: ContinuousClock.Instant?
        var due: ContinuousClock.Instant?
        var bufferedPixels: Int?
        while !Task.isCancelled {
            guard let pixels = target.pixels else { return nil }
            if let streamingSize, streamingSize != pixels { return nil }
            let scheduled: ContinuousClock.Instant
            let frame: GIFDecoder.Frame?
            do {
                let needsSlot = bufferedPixels != pixels || pool.pressure != .normal
                if needsSlot {
                    guard await pool.acquire(preview: target.isPreview) else { return false }
                }
                defer { if needsSlot { pool.release() } }
                guard !Task.isCancelled else { return false }
                if needsSlot && target.pixels != pixels { continue }
                // Prepare the next frame during the current one. After a stall, sample
                // the original timeline instead of slowing playback or replaying a backlog.
                let now = ContinuousClock.now
                scheduled = max(due ?? now, now)
                frame = await decoder.frame(at: origin.map { scheduled - $0 } ?? .zero, pixels: pixels,
                                            poster: poster, keepLoop: streamingSize == nil && pool.pressure == .normal)
            }
            guard let frame, !Task.isCancelled else { return false }
            bufferedPixels = frame.buffered ? pixels : nil
            guard await target.wait(until: scheduled, at: pixels) else { continue }
            if let image = frame.image { display(image) }
            guard let remaining = frame.remaining else { return true }
            let presented = origin == nil ? ContinuousClock.now : scheduled
            if origin == nil { origin = presented }
            due = presented + remaining
        }
        return false
    }
}
