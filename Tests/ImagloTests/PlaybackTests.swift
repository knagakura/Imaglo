import AppKit
import AVFoundation
import AVKit
import ImageIO
import SwiftUI
import Testing
@testable import Imaglo

private func makeGIF(_ url: URL) throws {
    let canvas = try #require(CGContext(data: nil, width: 40, height: 80, bitsPerComponent: 8,
        bytesPerRow: 160, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 2, nil))
    for red in [CGFloat(0), 1] {
        canvas.setFillColor(red: red, green: 0, blue: 1 - red, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 40, height: 80))
        let image = try #require(canvas.makeImage())
        let delay = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.06]]
        CGImageDestinationAddImage(destination, image, delay as CFDictionary)
    }
    try #require(CGImageDestinationFinalize(destination))
}

@MainActor
@Test func animatedGIFLoopsAtOriginalAspectAndStopsWhenCancelled() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
    defer { try? FileManager.default.removeItem(at: url) }
    try makeGIF(url)
    var frames: [CGImage] = []
    let playback = Task {
        await GIFPlayback.play(url, maxPixels: 32) { frames.append($0) }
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
@Test func moviePreviewHostsNativePlayerAndAdvancesVideoOffscreen() async throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await makeVideo(url)
    let frame = NSRect(x: 0, y: 0, width: 480, height: 640)
    let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
    defer { window.contentView = nil }
    let host = NSHostingView(rootView: AnyView(ImagePreview(url: url, actions: ImageActions())))
    host.frame = frame
    window.contentView = host

    func findPlayer(_ view: NSView) -> AVPlayerView? {
        if let player = view as? AVPlayerView { return player }
        for child in view.subviews {
            if let player = findPlayer(child) { return player }
        }
        return nil
    }
    let deadline = ContinuousClock.now + .seconds(5)
    while ContinuousClock.now < deadline {
        host.layoutSubtreeIfNeeded()
        if let view = findPlayer(host), view.isReadyForDisplay,
           let time = view.player?.currentTime().seconds, time > 0.12 { break }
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
@Test func movieTileUsesSameFileForPosterPreviewAndDrag() async throws {
    _ = NSApplication.shared
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
    defer { try? FileManager.default.removeItem(at: url) }
    try await makeVideo(url)
    var preview: URL?
    let model = CollectionGrid(files: [url], size: .small, square: false, preview: { preview = $0 }, commit: { _ in })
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
