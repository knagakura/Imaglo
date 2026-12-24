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
        let deadline: ContinuousClock.Instant?
    }

    private let url: URL
    private var source: CGImageSource?
    private var timeline = GIFTimeline(count: 0)
    private var start: ContinuousClock.Instant?
    private var last: (index: Int, pixels: Int)?

    init(_ url: URL) { self.url = url }

    func next(_ quality: GIFQuality) -> Frame? {
        guard !Task.isCancelled else { return nil }
        if source == nil {
            let options = [kCGImageSourceShouldCache: false] as CFDictionary
            guard let opened = CGImageSourceCreateWithURL(url as CFURL, options) else { return nil }
            source = opened
            timeline = GIFTimeline(count: CGImageSourceGetCount(opened))
        }
        guard let source else { return nil }
        // Sample time after queueing. A late decode must not shift the rest of the loop.
        let now = ContinuousClock.now
        let elapsed = (start ?? now).duration(to: now)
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
            // A throttled tick can land on the same frame, even a whole loop later.
            return Frame(image: nil, deadline: now + frame.remaining)
        }
        guard let image = autoreleasepool(invoking: {
            PreviewDecoder.frame(source, index: frame.index, maxPixels: quality.pixels)
        }) else { return nil }
        last = (frame.index, quality.pixels)
        let deadline = now + max(frame.remaining, quality.minimumInterval)
        return Frame(image: image, deadline: timeline.count == 1 ? nil : deadline)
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
        return await PreviewDecoder.load(url, maxPixels: quality.pixels)
    }

    static func play(_ url: URL, target: Target, pool: GIFDecodePool = .shared,
                     display: (CGImage) -> Void) async -> Bool {
        var decoder: GIFDecoder?
        while !Task.isCancelled {
            if decoder == nil && target.quality(pressure: pool.pressure) == nil {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
                continue
            }
            let frame: GIFDecoder.Frame?
            do {
                guard await pool.acquire(preview: target.isPreview) else { return false }
                defer { pool.release() }
                guard !Task.isCancelled, let quality = target.quality(pressure: pool.pressure) else {
                    decoder = nil
                    continue
                }
                let stream = decoder ?? GIFDecoder(url)
                decoder = stream
                frame = await stream.next(quality)
            }
            guard let frame, !Task.isCancelled else { return false }
            guard target.quality(pressure: pool.pressure) != nil else {
                decoder = nil
                continue
            }
            if let image = frame.image { display(image) }
            guard let deadline = frame.deadline else { return true }
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { break }
        }
        return false
    }
}
