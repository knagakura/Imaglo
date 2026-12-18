import Foundation
import GalleryCore
import Testing

@Test func shuffleIsStableUntilExplicitRedraw() throws {
    let files = (0..<9).map { URL.temporaryDirectory.appendingPathComponent("\($0).png") }
    let initial = Array(files.prefix(8))
    #expect(ShuffleSession([]) == nil)
    #expect(ShuffleSession([files[0]]) == nil)
    var session = try #require(ShuffleSession(initial))
    let draw = session.files
    #expect(Set(draw) == Set(initial))
    #expect(draw != initial)
    session.keepOnly(Set(files))
    #expect(session.files == draw)
    session.keepOnly(Set(files.dropFirst()))
    #expect(session.files == draw.filter { $0 != files[0] })
    let redraw = try #require(ShuffleSession(initial, avoiding: draw))
    #expect(redraw.files != draw)
    session.keepOnly([])
    #expect(session.files.isEmpty)
}
