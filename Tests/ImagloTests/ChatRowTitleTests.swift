import SwiftUI
import GalleryCore
import Testing
@testable import Imaglo

@MainActor
@Test(arguments: [true, false])
func controlsLeaveRoomForNavigationAtMinimumWindowWidth(showingRows: Bool) {
    _ = NSApplication.shared
    for size in TileSize.allCases {
        let compact = NSHostingView(rootView: ViewControls(size: .constant(size), square: .constant(false),
                                                           showingRows: showingRows, compact: true))
        let width = compact.fittingSize.width
        #expect(width > 0 && width <= 160)
    }
}

@MainActor
@Test(arguments: [240, 480])
func chatTitleShowsBothEndsAndMiddleOfUUID(width: Int) throws {
    // 240 pt leaves room for margins and a scrollbar in the narrowest window.
    let title = "00000000-0000-4000-8000-000000000000"
    func render(_ text: String) throws -> Data {
        let view = ChatRowTitle(title: text).frame(width: CGFloat(width))
            .foregroundStyle(.black).background(.white)
        let renderer = ImageRenderer(content: view)
        let image = try #require(renderer.cgImage)
        #expect(image.width == width)
        let bitmap = NSBitmapImageRep(cgImage: image)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
    let original = try render(title)
    for digit in [0, 17, 35] {
        var changed = Array(title)
        changed[digit] = "f"
        let variant = try render(String(changed))
        #expect(variant != original, "UUID digit \(digit) was not visible at \(width) pt")
    }
}
