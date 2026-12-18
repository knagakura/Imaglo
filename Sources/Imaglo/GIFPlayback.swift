import Foundation
import ImageIO

enum GIFPlayback {
    // Decode only the next frame. A long animation must not become an array
    // of full-size bitmaps, even when enlarged.
    static func play(_ url: URL, maxPixels: Int,
                     visible: @MainActor () -> Bool = { true },
                     display: @MainActor (CGImage) -> Void) async -> Bool {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard !Task.isCancelled,
              let source = CGImageSourceCreateWithURL(url as CFURL, options) else { return false }
        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return false }
        var index = 0
        while !Task.isCancelled {
            guard await visible() else {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { break }
                continue
            }
            let start = ContinuousClock.now
            guard let frame = PreviewDecoder.frame(source, index: index, maxPixels: maxPixels),
                  !Task.isCancelled else { return false }
            await display(frame)
            if count == 1 { return true }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime] as? Double
                ?? gif?[kCGImagePropertyGIFDelayTime] as? Double ?? 0.1
            let duration = delay.isFinite && delay >= 0.011 ? delay : 0.1
            index = (index + 1) % count
            do { try await Task.sleep(until: start + .seconds(duration), clock: .continuous) }
            catch { break }
        }
        return false
    }
}
