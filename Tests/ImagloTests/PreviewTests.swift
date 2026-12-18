import ImageIO
import Foundation
import Testing
@testable import Imaglo

@Test func previewUsesOriginalOrientationAndBoundsWithoutModifyingFile() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
    defer { try? FileManager.default.removeItem(at: url) }
    let image = try #require(CGContext(data: nil, width: 320, height: 160, bitsPerComponent: 8,
        bytesPerRow: 1280, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.jpeg" as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, [kCGImagePropertyOrientation: 6] as CFDictionary)
    try #require(CGImageDestinationFinalize(destination))
    let original = try Data(contentsOf: url)
    let result = await PreviewDecoder.load(url, maxPixels: 120)
    let preview = try #require(result)
    #expect(preview.width == 60)
    #expect(preview.height == 120)
    #expect(try Data(contentsOf: url) == original)
}

@Test func previewFailsGracefullyForMissingImage() async {
    let missing = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    let result = await PreviewDecoder.load(missing, maxPixels: 120)
    #expect(result == nil)
}
