import Foundation
import GalleryCore
import Testing
@testable import Imaglo

@Test @MainActor func hiddenItemsKeepTheirPlaceAndFlagsAcrossAlbums() async throws {
    let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let files = (0..<3).map { root.appendingPathComponent("\($0).png") }
    let store = MarkStore(directory: root)
    _ = try await store.toggle(.favorite, for: files)
    _ = try await store.toggle(.uploaded, for: [files[1]])
    let snapshot = try await store.toggle(.hidden, for: [files[1]])
    #expect(Set(GallerySection.favorites.members(snapshot)) == Set(files))
    #expect(GallerySection.hidden.members(snapshot) == [files[1]])
    for section in [GallerySection.folder, .gifs, .videos, .favorites, .uploaded] {
        #expect(!section.includes(snapshot.flags[files[1]] ?? []))
    }
    let shown = try await store.toggle(.hidden, for: [files[1]])
    #expect(GallerySection.favorites.includes(shown.flags[files[1]] ?? []))
    #expect(GallerySection.uploaded.includes(shown.flags[files[1]] ?? []))
    var target: [URL] = []
    let actions = ImageActions(marks: shown, mark: { _, urls in target = urls })
    let command = try #require(actions.commands(for: files).first)
    command.perform()
    #expect(target == files)
}

@Test func mediaTabsUseIndependentPerFolderOrders() {
    let a = URL.temporaryDirectory.appendingPathComponent("a")
    let b = URL.temporaryDirectory.appendingPathComponent("b")
    let tabs = [GallerySection.folder, .gifs, .videos]
    #expect(tabs.map(\.media) == [.images, .gifs, .videos])
    #expect(tabs.allSatisfy { $0.includes([]) })
    let scopes: [String] = [a, b].flatMap { folder in tabs.map { $0.orderScope(folder: folder) } }
    #expect(Set(scopes).count == 6)
    #expect(GallerySection.folder.orderScope(folder: a) == "folder:" + a.path)
    #expect(GallerySection.favorites.orderScope(folder: b) == "album:star")
}
