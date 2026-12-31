import AppKit
import AVFoundation
import AVKit
import ImageIO
import Metal
import SwiftUI
import Testing
@testable import Imaglo

private func makeGIF(_ url: URL, width: Int = 40, height: Int = 80, delays: [Double] = [0.06, 0.06]) throws {
    let canvas = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, delays.count, nil))
    for (index, seconds) in delays.enumerated() {
        canvas.setFillColor(red: index % 3 == 1 ? 1 : 0, green: index % 3 == 2 ? 1 : 0,
                            blue: index % 3 == 0 ? 1 : 0, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(canvas.makeImage())
        let delay = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: seconds,
                                                      kCGImagePropertyGIFUnclampedDelayTime: seconds]]
        CGImageDestinationAddImage(destination, image, delay as CFDictionary)
    }
    try #require(CGImageDestinationFinalize(destination))
}

@Test func gifPreviewTimelineSkipsLateFramesAndReadsEachDelayOnce() throws {
    var timeline = GIFTimeline(count: 4)
    var reads = [Int]()
    func delay(_ index: Int) -> Double {
        reads.append(index)
        return [0.06, 0.02, .nan, 0][index]
    }
    #expect(timeline.frame(at: .zero, delay: delay)?.index == 0)
    #expect(reads == [0])
    // The last two delays fall back to 100 ms, so the loop lasts 280 ms.
    for (ms, index) in [(59, 0), (60, 1), (80, 2), (210, 3), (280, 0), (28_000_076, 1)] {
        let result = timeline.frame(at: .milliseconds(ms), delay: delay)
        let frame = try #require(result)
        #expect(frame.index == index)
        #expect(frame.remaining > .zero)
    }
    #expect(reads == [0, 1, 2, 3])
}

@Test func gifHonorsOneCentisecondFramesAcrossLoopBoundaries() throws {
    var timeline = GIFTimeline(count: 3)
    for (ms, index, remaining) in [(0, 0, 10), (10, 1, 30), (40, 2, 60), (100, 0, 10), (10_010, 1, 30)] {
        let result = timeline.frame(at: .milliseconds(ms)) { [0.01, 0.03, 0.06][$0] }
        let frame = try #require(result)
        #expect(frame.index == index)
        #expect(frame.remaining == .milliseconds(remaining))
    }
}

@MainActor
private func awaitGIF(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(5))
    }
    try #require(condition())
}

// Unhosted layers lose their animations when the transaction commits.
@MainActor
private struct GIFCanvas {
    let queue: MTLCommandQueue
    let texture: MTLTexture
    let renderer: CARenderer
    let root = CALayer()

    init(_ device: MTLDevice) throws {
        queue = try #require(device.makeCommandQueue())
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 16, height: 16,
                                                                mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.renderTarget, .shaderRead]
        texture = try #require(device.makeTexture(descriptor: descriptor))
        renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
        root.frame = CGRect(x: 0, y: 0, width: 16, height: 16)
        renderer.layer = root
        renderer.bounds = root.bounds
    }

    func makeLayer() -> CALayer {
        let layer = CALayer()
        layer.frame = root.bounds
        layer.actions = ["contents": NSNull()]
        root.addSublayer(layer)
        return layer
    }

    func pixel(at time: CFTimeInterval) async throws -> [UInt8] {
        renderer.beginFrame(atTime: time, timeStamp: nil)
        renderer.addUpdate(root.bounds)
        renderer.render()
        renderer.endFrame()
        let fence = try #require(queue.makeCommandBuffer())
        await withCheckedContinuation { continuation in
            fence.addCompletedHandler { _ in continuation.resume() }
            fence.commit()
        }
        var pixel = [UInt8](repeating: 0, count: 4)
        texture.getBytes(&pixel, bytesPerRow: 4, from: MTLRegionMake2D(8, 8, 1, 1), mipmapLevel: 0)
        return pixel
    }
}

@MainActor
@Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
func gifLayersPlayOriginalFramesAndReleaseTheirSlots() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGIF(url, delays: [0.01, 0.03, 0.06])
    let pool = GIFDecodePool()
    let canvas = try GIFCanvas(#require(MTLCreateSystemDefaultDevice()))
    defer { canvas.renderer.layer = nil }
    let layers = (0..<36).map { _ in canvas.makeLayer() }
    var visible = Set(layers.indices)
    let tasks = layers.enumerated().map { i, layer in
        Task {
            await GIFPlayback.play(url, target: .tile { visible.contains(i) ? 32 : nil },
                                   pool: pool, layer: layer) { _ in Issue.record("Unexpected streaming") }
        }
    }
    defer { tasks.forEach { $0.cancel() } }
    let key = GIFPlayback.loopKey
    try await awaitGIF { layers.allSatisfy { $0.animation(forKey: key) != nil } }
    for layer in layers {
        let animation = try #require(layer.animation(forKey: key) as? CAKeyframeAnimation)
        #expect(animation.calculationMode == .discrete)
        #expect(animation.keyTimes?.map(\.doubleValue) == [0, 0.1, 0.4, 1])
        #expect(animation.duration == 0.1 && animation.speed == 1 && animation.repeatCount == .infinity)
        let images = try #require(animation.values as? [CGImage])
        #expect(images.map(\.height) == [80, 80, 80, 80])
        #expect(images.first === images.last)
    }
    let bytes = pool.reservedBytes
    #expect(bytes >= 36 * 3 * 40 * 80 * 4)
    let start = try #require(layers[0].animation(forKey: key)?.beginTime)
    layers[0].removeAnimation(forKey: key)
    try await awaitGIF { layers[0].animation(forKey: key)?.beginTime == start }
    // Resident loops do not hold any of the four ImageIO slots.
    for _ in 0..<4 { try #require(await pool.acquire(preview: false)) }
    #expect(pool.waitingCount == 0)
    for _ in 0..<4 { pool.release() }
    visible = Set(18..<36)
    try await awaitGIF { pool.reservedBytes == bytes / 2 }
    #expect(layers.prefix(18).allSatisfy { $0.animation(forKey: key) == nil })
    #expect(layers.suffix(18).allSatisfy { $0.animation(forKey: key) != nil })
    visible = Set(layers.indices)
    try await awaitGIF { layers.allSatisfy { $0.animation(forKey: key) != nil } }
    tasks.forEach { $0.cancel() }
    for task in tasks { _ = await task.value }
    #expect(pool.reservedBytes == 0)
    #expect(layers.allSatisfy { $0.animation(forKey: key) == nil })
}

@MainActor
@Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
func gifLayerRendersVariableDelaysAcrossLoops() async throws {
    let canvas = try GIFCanvas(#require(MTLCreateSystemDefaultDevice()))
    let layer = canvas.makeLayer()
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGIF(url, delays: [0.01, 0.03, 0.06])
    let playback = Task {
        await GIFPlayback.play(url, target: .tile { 32 }, pool: GIFDecodePool(), layer: layer) { _ in }
    }
    defer { playback.cancel() }
    try await awaitGIF { layer.animation(forKey: GIFPlayback.loopKey) != nil }
    let animation = try #require(layer.animation(forKey: GIFPlayback.loopKey))
    CATransaction.flush()
    for (ms, channel) in [(5, 0), (15, 2), (35, 2), (45, 1), (95, 1), (105, 0), (515, 2), (995, 1)] {
        let pixel = try await canvas.pixel(at: animation.beginTime + Double(ms) / 1000)
        #expect(pixel[channel] > 220, "At \(ms) ms: BGRA \(pixel)")
        #expect(pixel[(channel + 1) % 3] < 50 && pixel[(channel + 2) % 3] < 50)
    }
    playback.cancel()
    _ = await playback.value
}

@MainActor
@Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
func gifLargeLoopSurvivesResizeAndDoesNotRemoveANewerAnimation() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try await Task.detached {
        try makeGIF(url, width: 384, height: 384, delays: Array(repeating: 0.04, count: 32))
    }.value
    let pool = GIFDecodePool()
    let canvas = try GIFCanvas(#require(MTLCreateSystemDefaultDevice()))
    defer { canvas.renderer.layer = nil }
    let layer = canvas.makeLayer()
    let key = GIFPlayback.loopKey
    var pixels = 320
    let playback = Task {
        await GIFPlayback.play(url, target: .tile { pixels }, pool: pool, layer: layer) { _ in
            Issue.record("Expected the full loop")
        }
    }
    defer { playback.cancel() }
    try await awaitGIF { layer.animation(forKey: key) != nil }
    let start = try #require(layer.animation(forKey: key)?.beginTime)
    #expect(pool.reservedBytes >= 18 * 1024 * 1024)
    pixels = 640
    layer.removeAnimation(forKey: key)
    try await awaitGIF { layer.animation(forKey: key)?.beginTime == start }
    let replacement = CABasicAnimation(keyPath: "opacity")
    replacement.duration = 10
    replacement.beginTime = start + 1
    layer.add(replacement, forKey: key)
    playback.cancel()
    _ = await playback.value
    #expect(layer.animation(forKey: key)?.beginTime == replacement.beginTime)
    #expect(pool.reservedBytes == 0)
}

@MainActor
@Test(.enabled(if: MTLCreateSystemDefaultDevice() != nil))
func gifUsesDisplayPixelsThenStreamsWhenTheLoopDoesNotFit() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGIF(url, width: 256, height: 512)
    let pool = GIFDecodePool(loopBudget: 64 * 1024)
    let canvas = try GIFCanvas(#require(MTLCreateSystemDefaultDevice()))
    defer { canvas.renderer.layer = nil }
    let layer = canvas.makeLayer()
    var pixels = 64
    var heights = [Int]()
    let playback = Task {
        await GIFPlayback.play(url, target: .tile { pixels }, pool: pool, layer: layer) { image in
            heights.append(image.height)
        }
    }
    defer { playback.cancel() }
    let key = GIFPlayback.loopKey
    try await awaitGIF { layer.animation(forKey: key) != nil }
    let contents = try #require((layer.animation(forKey: key) as? CAKeyframeAnimation)?.values as? [CGImage])
    #expect(contents.map(\.height) == [64, 64, 64])
    #expect(pool.reservedBytes > 0 && pool.reservedBytes <= 64 * 1024)
    pixels = 400
    try await awaitGIF { heights.count >= 3 }
    #expect(heights.allSatisfy { $0 == 400 })
    #expect(layer.animation(forKey: key) == nil && pool.reservedBytes == 0)
    playback.cancel()
    _ = await playback.value
}

@MainActor
@Test func gifReusesShortLoopsOnlyWhileVisible() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGIF(url)
    var visible = true
    weak var first: CGImage?
    var reused = false
    var count = 0
    let pool = GIFDecodePool()
    let playback = Task {
        await GIFPlayback.play(url, target: .tile { visible ? 80 : nil }, pool: pool) { image in
            count += 1
            if count == 1 { first = image }
            if count == 3 {
                reused = image === first
                visible = false
            }
        }
    }
    defer { playback.cancel() }
    let deadline = ContinuousClock.now + .seconds(3)
    while (count < 3 || first != nil) && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(count == 3 && reused && first == nil)
    visible = true
    while count < 5 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(count >= 5)
    playback.cancel()
    _ = await playback.value
}

@MainActor
@Test func gifEveryVisibleTileKeepsAnimatingInOrderUnderPressure() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGIF(url)
    let poster = try #require(await GIFPlayback.poster(url))
    let pool = GIFDecodePool()
    pool.pressure = .critical
    var frames = Array(repeating: [Bool](), count: 36)
    let tasks = frames.indices.map { i in
        Task {
            await GIFPlayback.play(url, target: .tile { 32 }, poster: poster, pool: pool) { image in
                frames[i].append(image === poster)
            }
        }
    }
    let deadline = ContinuousClock.now + .seconds(3)
    while frames.contains(where: { $0.count < 4 }) && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    for task in tasks { task.cancel() }
    for task in tasks { _ = await task.value }
    #expect(frames.allSatisfy { $0.prefix(4) == [true, false, true, false] })
    #expect(pool.waitingCount == 0)
}

@MainActor
@Test func gifPoolPrioritizesPreviewAndDropsCancelledWaiters() async throws {
    let pool = GIFDecodePool()
    for _ in 0..<4 { try #require(await pool.acquire(preview: false)) }
    var order: [Int] = []
    func enqueue(_ id: Int, preview: Bool = false) -> Task<Void, Never> {
        Task {
            guard await pool.acquire(preview: preview) else { return }
            order.append(id)
            pool.release()
        }
    }
    func waitForCount(_ n: Int) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while pool.waitingCount != n && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(pool.waitingCount == n)
    }
    let first = enqueue(1)
    defer { first.cancel() }
    try await waitForCount(1)
    let cancelled = enqueue(2)
    let preview = enqueue(3, preview: true)
    defer { cancelled.cancel(); preview.cancel() }
    try await waitForCount(3)
    cancelled.cancel()
    try await waitForCount(2)
    #expect(order.isEmpty)
    pool.release()
    try await waitForCount(0)
    await first.value
    await preview.value
    #expect(order == [3, 1])
    for _ in 0..<3 { pool.release() }
}

@MainActor
@Test func gifPlaybackKeepsDisplayResolutionUnderPressureAndAdaptsToResize() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try await Task.detached { try makeGIF(url, width: 512, height: 1024) }.value
    let pool = GIFDecodePool()
    let poster = try #require(await GIFPlayback.poster(url))
    #expect(poster.height <= 256)
    let size = CGSize(width: 80, height: 80)
    #expect(Tile.gifPixels(size: size, scale: 2, image: poster, square: true) == 320)
    #expect(Tile.gifPixels(size: size, scale: 2, image: poster, square: false) == 160)
    #expect(GIFPlayback.Target.preview(1024).pixels == 1024)

    var pixels = 800
    var heights: [Int] = []
    var times: [ContinuousClock.Instant] = []
    let playback = Task {
        await GIFPlayback.play(url, target: .tile { pixels }, pool: pool) { frame in
            heights.append(frame.height)
            times.append(.now)
            switch heights.count {
            case 1: pool.pressure = .warning
            case 2: pool.pressure = .critical
            case 3: pool.pressure = .normal
            case 4: pixels = 160
            default: break
            }
        }
    }
    let deadline = ContinuousClock.now + .seconds(3)
    while heights.count < 5 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    playback.cancel()
    _ = await playback.value
    try #require(heights.prefix(5) == [800, 800, 800, 800, 160])
    #expect(times[3] - times[0] >= .milliseconds(175))
}

@MainActor
@Test func gifPostersLeaveCacheOnScrollAndPrefetchCancellationButNotOnOldResults() async throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGIF(url)
    let queue = ThumbnailQueue()
    let tile = Tile(thumbnails: queue)
    let prefetch = ThumbnailPrefetch(queue: queue)
    let id = UUID()
    func wait() async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !queue.isIdle && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(queue.isIdle)
    }
    prefetch.update([url][...], snapshotID: id)
    try await wait()
    let old = try #require(queue.cached(url, snapshotID: id))
    prefetch.cancel()
    #expect(queue.cached(url, snapshotID: id) == nil)
    let next = UUID()
    tile.show(url, square: false, snapshotID: next) { _, _ in }
    try await wait()
    let current = try #require(tile.thumbnail)
    queue.discardGIFPoster(url, matching: old)
    #expect(queue.cached(url, snapshotID: next) === current)
    tile.prepareForReuse()
    #expect(tile.thumbnail == nil && tile.animation == nil)
    #expect(queue.cached(url, snapshotID: next) == nil)
}

@MainActor
@Test func gifBurstSkipsOffscreenAndCancelledTilesThenResumesVisibleOnes() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGIF(url)
    let pool = GIFDecodePool()
    for _ in 0..<4 { try #require(await pool.acquire(preview: false)) }
    var visible = Set(0..<24)
    var displayed = Set<Int>()
    let tasks = (0..<24).map { index in
        Task {
            await GIFPlayback.play(url, target: .tile { visible.contains(index) ? 32 : nil }, pool: pool) { _ in
                displayed.insert(index)
            }
        }
    }
    defer { for task in tasks { task.cancel() } }
    func wait(until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready() && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(ready())
    }
    try await wait { pool.waitingCount == 24 }
    for task in tasks.prefix(8) { task.cancel() }
    visible = Set(16..<24)
    try await wait { pool.waitingCount == 16 }
    for _ in 0..<4 { pool.release() }
    try await wait { displayed.isSuperset(of: visible) }
    #expect(displayed == visible)
    visible = Set(0..<24)
    try await wait { displayed.count >= 16 }
    for task in tasks { task.cancel() }
    for task in tasks { _ = await task.value }
    #expect(displayed == Set(8..<24))
    #expect(pool.waitingCount == 0)
}

@MainActor
@Test func animatedGIFLoopsAtOriginalAspectAndStopsWhenCancelled() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGIF(url)
    var frames: [CGImage] = []
    let playback = Task {
        await GIFPlayback.play(url, target: .preview(32)) { frames.append($0) }
    }
    let deadline = ContinuousClock.now + .seconds(3)
    while frames.count < 3 && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    playback.cancel()
    _ = await playback.value
    try #require(frames.count >= 3)
    #expect(frames.allSatisfy { $0.width == 16 && $0.height == 32 })
    let pixels = try frames.prefix(3).map { image in
        try #require(NSBitmapImageRep(cgImage: image).colorAt(x: 2, y: 2)?.usingColorSpace(.deviceRGB))
    }
    #expect(pixels[0].blueComponent > 0.9)
    #expect(pixels[1].redComponent > 0.9)
    #expect(pixels[2].blueComponent > 0.9)
    let count = frames.count
    try await Task.sleep(for: .milliseconds(100))
    #expect(frames.count == count)
}

@MainActor
@Test func hidingOrRebindingATileCancelsItsGIF() async throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGIF(url)
    let frame = await PreviewDecoder.load(url, maxPixels: 100)
    let thumbnail = try #require(frame)
    let tile = Tile()
    tile.show(url, square: false, thumbnail: thumbnail) { _, _ in }
    let first = try #require(tile.animation)
    tile.setAnimation(false)
    #expect(first.isCancelled)
    #expect(tile.animation == nil)
    tile.setAnimation(true)
    let second = try #require(tile.animation)
    tile.show(url.appendingPathExtension("jpg"), square: true, thumbnail: thumbnail) { _, _ in }
    #expect(second.isCancelled)
    #expect(tile.animation == nil)
    tile.clear()
    await second.value
    #expect(tile.thumbnail == nil)
}

private func makeVideo(_ url: URL) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.jpeg, AVVideoWidthKey: 96, AVVideoHeightKey: 48
    ])
    input.transform = CGAffineTransform(rotationAngle: .pi / 2)
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: 96, kCVPixelBufferHeightKey as String: 48
    ])
    writer.add(input)
    try #require(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    let pool = try #require(adaptor.pixelBufferPool)
    let deadline = ContinuousClock.now + .seconds(4)
    for index in 0..<4 {
        while !input.isReadyForMoreMediaData && writer.status == .writing && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(input.isReadyForMoreMediaData)
        var pixels: CVPixelBuffer?
        try #require(CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixels) == kCVReturnSuccess)
        let buffer = try #require(pixels)
        CVPixelBufferLockBaseAddress(buffer, [])
        memset(CVPixelBufferGetBaseAddress(buffer), Int32(255 - index * 60), CVPixelBufferGetBytesPerRow(buffer) * 48)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        try #require(adaptor.append(buffer, withPresentationTime: CMTime(value: Int64(index), timescale: 8)))
    }
    writer.endSession(atSourceTime: CMTime(value: 1, timescale: 2))
    input.markAsFinished()
    await writer.finishWriting()
    try #require(writer.status == .completed)
}

@MainActor
private func findPlayer(_ view: NSView) -> AVPlayerView? {
    if let player = view as? AVPlayerView { return player }
    for child in view.subviews {
        if let player = findPlayer(child) { return player }
    }
    return nil
}

@MainActor
@Test func moviePreviewHostsNativePlayerAndAdvancesVideoOffscreen() async throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await makeVideo(url)
    let frame = NSRect(x: 0, y: 0, width: 480, height: 640)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    defer { window.contentView = nil }
    let host = NSHostingView(rootView: AnyView(ImagePreview(target: PreviewTarget(url: url), actions: ImageActions())))
    host.frame = frame
    window.contentView = host

    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        host.layoutSubtreeIfNeeded()
        if let view = findPlayer(host), view.isReadyForDisplay, let player = view.player,
           player.timeControlStatus == .playing, player.currentTime().seconds > 0.12 { break }
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!window.isVisible)
    let view = try #require(findPlayer(host))
    let player = try #require(view.player)
    #expect(view.bounds.size == frame.size)
    #expect(view.isReadyForDisplay)
    #expect(player.timeControlStatus == .playing)
    #expect(player.currentTime().seconds > 0)

    host.rootView = AnyView(EmptyView())
    let closing = ContinuousClock.now + .seconds(2)
    while (view.player != nil || player.currentItem != nil) && ContinuousClock.now < closing {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(view.player == nil)
    #expect(player.rate == 0)
    #expect(player.currentItem == nil)
}

@MainActor
@Test func previewArrowsReplaceRenderedPixelsAndStopThePreviousMovie() async throws {
    _ = NSApplication.shared
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let still = root.appendingPathComponent("still.png")
    let gif = root.appendingPathComponent("moving.gif")
    let movie = root.appendingPathComponent("movie.mov")
    let canvas = try #require(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
        bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    canvas.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    let writer = try #require(CGImageDestinationCreateWithURL(still as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(writer, try #require(canvas.makeImage()), nil)
    try #require(CGImageDestinationFinalize(writer))
    try makeGIF(gif)
    try await makeVideo(movie)
    var preview: PreviewTarget?
    let model = CollectionGrid(files: [still, gif, movie], size: .tiny, square: true,
                               preview: { preview = $0 }, commit: { _ in })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    let frame = NSRect(x: 0, y: 0, width: 360, height: 260)
    scroll.frame = frame
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    try #require(grid.preview(at: IndexPath(item: 0, section: 0)))
    let target = try #require(preview)
    let sheet = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    defer { sheet.contentView = nil }
    let host = NSHostingView(rootView: ImagePreview(target: target, actions: ImageActions()))
    sheet.contentView = host
    func center() -> NSColor? {
        let rect = NSRect(x: host.bounds.midX - 1, y: host.bounds.midY - 1, width: 2, height: 2)
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        host.cacheDisplay(in: rect, to: bitmap)
        return bitmap.colorAt(x: 0, y: 0)?.usingColorSpace(.deviceRGB)
    }
    func wait(until ready: () -> Bool) async throws {
        let limit = ContinuousClock.now + .seconds(3)
        repeat {
            host.layoutSubtreeIfNeeded()
            if ready() { return }
            try await Task.sleep(for: .milliseconds(15))
        } while ContinuousClock.now < limit
        try #require(ready())
    }
    try await wait { (center()?.greenComponent ?? 0) > 0.85 }
    NSApp.sendEvent(try previewArrow(in: sheet, forward: true))
    try await wait { (center()?.blueComponent ?? 0) > 0.85 }
    try await wait { (center()?.redComponent ?? 0) > 0.85 }
    NSApp.sendEvent(try previewArrow(in: sheet, forward: true))
    try await wait { findPlayer(host)?.player?.timeControlStatus == .playing }
    let old = try #require(findPlayer(host)?.player)
    NSApp.sendEvent(try previewArrow(in: sheet, forward: false))
    host.layoutSubtreeIfNeeded()
    NSApp.sendEvent(try previewArrow(in: sheet, forward: false))
    try await wait { old.currentItem == nil && (center()?.greenComponent ?? 0) > 0.85 }
    try await Task.sleep(for: .milliseconds(150))
    #expect(target.url == still)
    #expect((center()?.greenComponent ?? 0) > 0.85)
    #expect(old.rate == 0 && !sheet.isVisible)
}

@MainActor
@Test func movieTileUsesSameFileForPosterPreviewAndDrag() async throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await makeVideo(url)
    var preview: URL?
    let model = CollectionGrid(files: [url], size: .small, square: false, preview: { preview = $0.url }, commit: { _ in })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame = CGRect(x: 0, y: 0, width: 400, height: 480)
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    let path = IndexPath(item: 0, section: 0)
    let tile = try #require(grid.item(at: path) as? Tile)
    let deadline = ContinuousClock.now + .seconds(5)
    while tile.thumbnail == nil && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(source.ratios[url] == 2)
    #expect(grid.preview(at: path))
    #expect(preview == url)
    let writer = source.collectionView(grid, pasteboardWriterForItemAt: path)
    #expect(writer as? NSURL == url as NSURL)
}

@MainActor
@Test(.serialized, arguments: [false, true])
func videoClicksPlayIndependentlyAndDoubleClickOpensPreview(horizontal: Bool) async throws {
    _ = NSApplication.shared
    let urls = (0..<2).map { _ in URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov") }
    defer { for url in urls { try? FileManager.default.removeItem(at: url) } }
    for url in urls { try await makeVideo(url) }
    var previews: [PreviewTarget] = []
    var model = CollectionGrid(files: urls, size: .small, square: true, horizontal: horizontal,
                               preview: { previews.append($0) },
                               commit: { _ in Issue.record("A click must not reorder files") })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    let frame = NSRect(x: 0, y: 0, width: 480, height: 360)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = scroll
    defer {
        CollectionGrid.dismantleNSView(scroll, coordinator: source)
        window.contentView = nil
    }
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    let tiles = try urls.indices.map { index in
        try #require(grid.item(at: IndexPath(item: index, section: 0)) as? Tile)
    }
    func layer(_ index: Int) -> AVPlayerLayer? {
        tiles[index].view.layer?.sublayers?.compactMap { $0 as? AVPlayerLayer }.first
    }
    let gesture = try #require(grid.gestureRecognizers.compactMap { $0 as? VideoClick }.first)
    func click(_ index: Int, count: Int = 1, flags: NSEvent.ModifierFlags = []) throws {
        let view = tiles[index].view
        let point = view.convert(NSPoint(x: view.bounds.midX, y: view.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: count, pressure: 1))
            if type == .leftMouseDown {
                gesture.mouseDown(with: event)
                if count == 2 || flags.contains(.shift) { grid.mouseDown(with: event) }
            } else {
                gesture.mouseUp(with: event)
                if flags.contains(.shift) { grid.mouseUp(with: event) }
            }
        }
    }
    #expect(layer(0) == nil && layer(1) == nil)
    try click(0)
    try click(1, flags: .shift)
    #expect(grid.selectedFiles == urls)
    #expect(layer(0) != nil && layer(1) == nil)
    try click(1)
    #expect(previews.isEmpty)
    #expect(grid.selectedFiles == [urls[1]])
    let layers = try urls.indices.map { index in try #require(layer(index)) }
    let players = try layers.map { layer in try #require(layer.player) }
    #expect(players[0] !== players[1])
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        if layers.allSatisfy({ $0.isReadyForDisplay }) &&
           players.allSatisfy({ $0.timeControlStatus == .playing && $0.currentTime().seconds > 0 }) { break }
        try await Task.sleep(for: .milliseconds(15))
    }
    #expect(layers.allSatisfy { $0.isReadyForDisplay && $0.videoGravity == .resizeAspectFill })
    for index in urls.indices {
        #expect(!layers[index].bounds.isEmpty)
        #expect(layers[index].frame == tiles[index].view.bounds)
    }
    #expect(players.allSatisfy { $0.isMuted && $0.timeControlStatus == .playing && $0.currentTime().seconds > 0 })
    try click(0)
    #expect(players[0].rate == 0 && players[1].rate > 0)
    model.allowsPlayback = false
    source.update(model, in: scroll)
    model.allowsPlayback = true
    source.update(model, in: scroll)
    #expect(players[0].rate == 0 && players[1].rate > 0)
    grid.selectionIndexPaths = [IndexPath(item: 0, section: 0), IndexPath(item: 1, section: 0)]
    try click(0)
    #expect(players[0].rate > 0 && players[1].rate > 0)
    try click(0, count: 2)
    #expect(previews.map(\.url) == [urls[0]])
    #expect(grid.selectedFiles == urls)
    let target = try #require(previews.first)
    #expect(layers[0].player == nil && target.movie?.player === players[0])
    #expect(players[0].currentItem != nil && players[0].rate == 0)
    model.allowsPlayback = false
    source.update(model, in: scroll)
    #expect(players[1].rate == 0)
    let sheet = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    let host = NSHostingView(rootView: AnyView(ImagePreview(target: target, actions: ImageActions())))
    sheet.contentView = host
    defer { sheet.contentView = nil }
    let opened = ContinuousClock.now + .seconds(3)
    while players[0].timeControlStatus != .playing && ContinuousClock.now < opened {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(15))
    }
    #expect(players[0].rate > 0 && !players[0].isMuted)
    #expect(players[1].rate == 0)
    host.rootView = AnyView(EmptyView())
    let closed = ContinuousClock.now + .seconds(2)
    while players[0].currentItem != nil && ContinuousClock.now < closed {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(15))
    }
    #expect(players[0].currentItem == nil && players[0].rate == 0)
    model.allowsPlayback = true
    source.update(model, in: scroll)
    #expect(players[1].rate > 0)
    tiles[1].prepareForReuse()
    #expect(layers[1].player == nil && players[1].currentItem == nil)
    #expect(!window.isVisible)
}

@MainActor
@Test func videoClickRejectsDragsModifiersAndReusedTiles() throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    let model = CollectionGrid(files: [url], size: .small, square: false, commit: { _ in })
    let source = model.makeCoordinator()
    let scroll = model.makeScrollView(source: source)
    defer { CollectionGrid.dismantleNSView(scroll, coordinator: source) }
    scroll.frame = CGRect(x: 0, y: 0, width: 400, height: 480)
    scroll.layoutSubtreeIfNeeded()
    let grid = try #require(scroll.documentView as? GalleryCollectionView)
    grid.reloadData()
    grid.layoutSubtreeIfNeeded()
    let tile = try #require(grid.item(at: IndexPath(item: 0, section: 0)) as? Tile)
    let gesture = try #require(grid.gestureRecognizers.compactMap { $0 as? VideoClick }.first)
    #expect(gesture.delaysPrimaryMouseButtonEvents)
    let point = tile.view.convert(NSPoint(x: 40, y: 40), to: nil)
    func mouse(_ type: NSEvent.EventType, flags: NSEvent.ModifierFlags = [], dx: CGFloat = 0) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: point.x + dx, y: point.y),
            modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    }
    let down = try mouse(.leftMouseDown)
    let up = try mouse(.leftMouseUp)
    for flags: NSEvent.ModifierFlags in [.command, .shift, .option, .control] {
        gesture.mouseDown(with: try mouse(.leftMouseDown, flags: flags))
        gesture.mouseUp(with: up)
        #expect(grid.selectedFiles.isEmpty)
    }
    gesture.mouseDown(with: down)
    gesture.mouseDragged(with: try mouse(.leftMouseDragged, dx: 10))
    gesture.mouseUp(with: up)
    #expect(grid.selectedFiles.isEmpty)
    gesture.mouseDown(with: down)
    tile.refresh { _, _ in }
    gesture.mouseUp(with: up)
    #expect(grid.selectedFiles.isEmpty)
    gesture.mouseDown(with: down)
    gesture.mouseUp(with: up)
    #expect(grid.selectedFiles == [url])
    let layer = try #require(tile.view.layer?.sublayers?.compactMap { $0 as? AVPlayerLayer }.first)
    #expect(layer.videoGravity == .resizeAspect)
    tile.crop(true)
    #expect(layer.videoGravity == .resizeAspectFill)
    tile.clear()
    #expect(layer.superlayer == nil && layer.player == nil)
}

@MainActor
@Test func pausingBeforeVideoLoadsAndRebindingDoesNotStartPlayback() async throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await makeVideo(url)
    let tile = Tile()
    defer { tile.clear() }
    tile.show(url, square: false) { _, _ in }
    tile.toggleVideo()
    tile.toggleVideo()
    let player = try #require(tile.view.layer?.sublayers?.compactMap { $0 as? AVPlayerLayer }.first?.player)
    let deadline = ContinuousClock.now + .seconds(3)
    while player.currentItem == nil && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(player.currentItem != nil && player.rate == 0)
    tile.toggleVideo()
    #expect(player.rate > 0)
    tile.refresh { _, _ in }
    #expect(player.currentItem == nil)
    tile.toggleVideo()
    let pending = try #require(tile.view.layer?.sublayers?.compactMap { $0 as? AVPlayerLayer }.first?.player)
    tile.show(url.appendingPathExtension("jpg"), square: true) { _, _ in }
    try await Task.sleep(for: .milliseconds(100))
    #expect(pending.currentItem == nil && pending.rate == 0)
    #expect(tile.videoRequest == nil)
}

@MainActor
@Test func portraitVideoUsesRotatedPosterAndReleasesPlaybackOnClose() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await makeVideo(url)
    let image = await MoviePlayback.poster(url, maxPixels: 64)
    let poster = try #require(image)
    #expect(poster.height == 64 && poster.width == 32)
    let playback = MoviePlayback()
    playback.player.isMuted = true
    defer { playback.stop() }
    await playback.start(url)
    #expect(!playback.failed)
    let first = try #require(playback.player.currentItem)
    let deadline = ContinuousClock.now + .seconds(5)
    while playback.player.currentItem === first && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(25))
    }
    #expect(playback.player.currentItem != nil && playback.player.currentItem !== first)
    #expect(playback.player.rate > 0)
    playback.stop()
    #expect(playback.player.rate == 0)
    #expect(playback.player.items().isEmpty)
    let cancelled = Task { await playback.start(url) }
    cancelled.cancel()
    await cancelled.value
    #expect(playback.player.items().isEmpty)
    #expect(!playback.failed)
    await playback.start(url.appendingPathExtension("missing"))
    #expect(playback.failed)
    #expect(playback.player.items().isEmpty)
}

@Test @MainActor func videoCopyPreservesFileURLInsteadOfCopyingAPoster() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp4")
    defer { try? FileManager.default.removeItem(at: url) }
    try Data().write(to: url)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let transfer = ImageTransfer(board: board)
    let command = try #require(ImageActions(transfer: transfer).commands(for: [url]).first { $0.symbol == "doc.on.doc" })
    #expect(command.title == "ファイルをコピー")
    command.perform()
    let deadline = ContinuousClock.now + .seconds(2)
    while transfer.message == nil && ContinuousClock.now < deadline {
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(board.string(forType: .fileURL) == url.absoluteString)
    #expect(board.data(forType: .tiff) == nil)
}
