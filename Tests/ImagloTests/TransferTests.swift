import AppKit
import ImageIO
import Testing
@testable import Imaglo

@Test @MainActor func copyUsesOriginalPixelsAndRespectsNewerClipboardWrites() async throws {
    let url = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
    defer { try? FileManager.default.removeItem(at: url) }
    let image = try #require(CGContext(data: nil, width: 900, height: 1200, bitsPerComponent: 8,
        bytesPerRow: 3600, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage())
    let out = try #require(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(out, image, nil)
    try #require(CGImageDestinationFinalize(out))
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let transfer = ImageTransfer(board: board)
    func waitForFeedback() async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while transfer.message == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
    }
    transfer.copy([url])
    try await waitForFeedback()
    #expect(transfer.message == "コピーしました")
    #expect(try board.data(forType: .png) == Data(contentsOf: url))
    let tiff = try #require(board.data(forType: .tiff))
    let decoded = try #require(NSBitmapImageRep(data: tiff))
    #expect(decoded.pixelsWide == 900 && decoded.pixelsHigh == 1200)
    transfer.copy([url.appendingPathExtension("missing")])
    try await waitForFeedback()
    #expect(transfer.message == "コピーできませんでした")
    #expect(board.data(forType: .tiff) == tiff)
    transfer.copy([url])
    board.clearContents()
    board.setString("newer", forType: .string)
    try await Task.sleep(for: .milliseconds(200))
    #expect(transfer.message == nil)
    #expect(board.string(forType: .string) == "newer")
}
