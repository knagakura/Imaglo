import Foundation
import Testing
@testable import Imaglo

@Test @MainActor func startupRequiresExplicitFolder() throws {
    let suite = "ImagloTests.\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(Gallery.initialFolder(from: defaults) == nil)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Example", isDirectory: true)
    defaults.set(dir.path, forKey: "startupFolder")
    #expect(Gallery.initialFolder(from: defaults) == dir)
    defaults.set("", forKey: "startupFolder")
    #expect(Gallery.initialFolder(from: defaults) == nil)
    defaults.set("relative", forKey: "startupFolder")
    #expect(Gallery.initialFolder(from: defaults) == nil)
}
