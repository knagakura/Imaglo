import Foundation
import ImageIO

struct GIFQuality {
    let pixels: Int
    let minimumInterval: Duration

    static func tile(pixels: Int, pressure: DispatchSource.MemoryPressureEvent) -> Self {
        if pressure.contains(.critical) {
            return Self(pixels: min(192, pixels), minimumInterval: .milliseconds(100))
        }
        if pressure.contains(.warning) {
            return Self(pixels: min(320, pixels), minimumInterval: .seconds(1.0 / 15))
        }
        return Self(pixels: min(640, pixels), minimumInterval: .zero)
    }
}

// Read each delay only when playback reaches it. Keep timing, never a bitmap array.
struct GIFTimeline {
    let count: Int
    private var ends: [Duration] = []

    init(count: Int) { self.count = count }

    func nextPosition(after index: Int?) -> Duration {
        guard let index, index + 1 < count else { return .zero }
        return ends[index]
    }

    mutating func frame(at elapsed: Duration, delay: (Int) -> Double) -> (index: Int, remaining: Duration)? {
        while ends.count < count && (ends.last ?? .zero) <= elapsed {
            guard !Task.isCancelled else { return nil }
            let seconds = delay(ends.count)
            let duration = seconds.isFinite && seconds >= 0.011 && seconds <= 655.35 ? seconds : 0.1
            ends.append((ends.last ?? .zero) + .seconds(duration))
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

private actor GIFDecoder {
    struct Frame {
        let image: CGImage?
        let sampled: ContinuousClock.Instant
        let duration: Duration?
    }

    private let url: URL
    private var source: CGImageSource?
    private var timeline = GIFTimeline(count: 0)
    private var start: ContinuousClock.Instant?
    private var last: (index: Int, pixels: Int)?

    init(_ url: URL) { self.url = url }

    func next(_ quality: GIFQuality, preview: Bool, poster: CGImage?) -> Frame? {
        guard !Task.isCancelled else { return nil }
        if source == nil {
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let opened = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
            source = opened
            timeline = GIFTimeline(count: CGImageSourceGetCount(opened))
        }
        guard let source else { return nil }
        // Preview follows the clock. Tiles advance by one frame even when queued.
        let now = ContinuousClock.now
        let elapsed = preview ? (start ?? now).duration(to: now) : timeline.nextPosition(after: last?.index)
        if start == nil { start = now }
        guard let frame = timeline.frame(at: elapsed, delay: { index in
            autoreleasepool {
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
                let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                return gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                    ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
            }
        }), !Task.isCancelled else { return nil }
        if last?.index == frame.index && last?.pixels == quality.pixels {
            return Frame(image: nil, sampled: now, duration: frame.remaining)
        }
        let reusable = frame.index == 0 && !preview ? poster : nil
        let image: CGImage?
        if let reusable, max(reusable.width, reusable.height) >= quality.pixels {
            image = reusable
        } else {
            image = autoreleasepool {
                PreviewDecoder.frame(source, index: frame.index, maxPixels: quality.pixels)
            }
        }
        guard let image else { return nil }
        last = (frame.index, quality.pixels)
        return Frame(image: image, sampled: now, duration: timeline.count == 1 ? nil : frame.remaining)
    }

    nonisolated static func poster(_ url: URL, maxPixels: Int) async -> CGImage? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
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

        @MainActor func quality(pressure: DispatchSource.MemoryPressureEvent) -> GIFQuality? {
            switch self {
            case .preview(let pixels): GIFQuality(pixels: pixels, minimumInterval: .zero)
            case .tile(let size): size().map { .tile(pixels: $0, pressure: pressure) }
            }
        }
    }

    static func poster(_ url: URL) async -> CGImage? {
        let pool = GIFDecodePool.shared
        guard await pool.acquire(preview: false) else { return nil }
        defer { pool.release() }
        let quality = GIFQuality.tile(pixels: 640, pressure: pool.pressure)
        return await GIFDecoder.poster(url, maxPixels: quality.pixels)
    }

    static func play(_ url: URL, target: Target, poster: CGImage? = nil, pool: GIFDecodePool = .shared,
                     display: (CGImage) -> Void) async -> Bool {
        var decoder: GIFDecoder?
        while !Task.isCancelled {
            if decoder == nil && target.quality(pressure: pool.pressure) == nil {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
                continue
            }
            let requested = ContinuousClock.now
            let admitted: ContinuousClock.Instant
            let frame: GIFDecoder.Frame?
            do {
                guard await pool.acquire(preview: target.isPreview) else { return false }
                defer { pool.release() }
                admitted = .now
                guard !Task.isCancelled, let quality = target.quality(pressure: pool.pressure) else {
                    decoder = nil
                    continue
                }
                let stream = decoder ?? GIFDecoder(url)
                decoder = stream
                frame = await stream.next(quality, preview: target.isPreview, poster: poster)
            }
            guard let frame, !Task.isCancelled else { return false }
            guard let current = target.quality(pressure: pool.pressure) else {
                decoder = nil
                continue
            }
            if let image = frame.image { display(image) }
            guard let duration = frame.duration else { return true }
            let deadline: ContinuousClock.Instant
            if target.isPreview {
                deadline = frame.sampled + duration
            } else {
                let now = ContinuousClock.now
                let interval = pool.load.interval(requested: requested, admitted: admitted, finished: now,
                                                  native: duration, minimum: current.minimumInterval)
                // Never rush through a backlog of overdue frames.
                deadline = max(requested + interval, now + interval / 3)
            }
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { break }
        }
        return false
    }
}
