import Foundation
import GalleryCore
import Testing

@Test func searchUsesOnlyFileNamesAndSortingIsNatural() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent("portrait-folder")
    let files = ["Image10.png", "image2.png", "portrait.jpg"].map { root.appendingPathComponent($0) }
    let matched = try await GalleryQuery("  PORTRAIT ", files: files).matches()
    #expect(matched == [files[2]])
    #expect(try await GalleryQuery(" ", files: files).matches() == nil)
    #expect(try await GalleryQuery("missing", files: files).matches() == [])
    let sorted = await GalleryQuery.byName(files)
    #expect(sorted == [files[1], files[0], files[2]])
}
