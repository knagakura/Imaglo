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
@Test func chatLinksAcceptOnlyThreadIDs() {
    let id = "abcdef00-0000-4000-8000-000000000001"
    #expect(ChatRowTitle(title: id.uppercased()).chatURL?.absoluteString == "codex://threads/" + id)
    for title in ["直下の画像", "new", "photos", id + "?path=other", id + "/more", ""] {
        #expect(ChatRowTitle(title: title).chatURL == nil)
    }
}

// Trigger the native link action inside this view only, without foregrounding a window.
private struct ActivateLink: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onAppear { configuration.trigger() }
    }
}

@MainActor
@Test func chatHeadersOpenOnlyTheirOwnThreads() async throws {
    _ = NSApplication.shared
    let ids = ["00000000-0000-4000-8000-000000000001", "00000000-0000-4000-8000-000000000002"]
    var opened = [URL]()
    let view = VStack {
        ForEach(ids + ["直下の画像", "other"], id: \.self) { ChatRowTitle(title: $0) }
    }
    .buttonStyle(ActivateLink())
    .environment(\.openURL, OpenURLAction { url in
        opened.append(url)
        return .handled
    })
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 120),
                          styleMask: .borderless, backing: .buffered, defer: false)
    let host = NSHostingView(rootView: view)
    window.contentView = host
    defer { window.contentView = nil }
    let deadline = ContinuousClock.now + .seconds(2)
    while opened.count < ids.count && ContinuousClock.now < deadline {
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(!window.isVisible)
    #expect(opened.map(\.absoluteString).sorted() == ids.map { "codex://threads/" + $0 })
}

@MainActor
@Test(arguments: [240, 480])
func chatTitleShowsBothEndsAndMiddleOfUUID(width: Int) throws {
    // 240 pt leaves room for margins and a scrollbar in the narrowest window.
    let title = "00000000-0000-4000-8000-000000000000"
    func render(_ text: String) throws -> Data {
        let view = ChatRowTitle(title: text).buttonStyle(.plain).frame(width: CGFloat(width))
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
