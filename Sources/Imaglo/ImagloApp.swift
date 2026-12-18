import SwiftUI

@main
struct ImagloApp: App {
    var body: some Scene {
        WindowGroup {
            Gallery().onAppear {
                if Bundle.main.bundleURL.pathExtension != "app",
                   let url = Bundle.module.url(forResource: "Tuna", withExtension: "icns"),
                   let icon = NSImage(contentsOf: url) {
                    NSApp.applicationIconImage = icon
                }
            }
        }
        Settings { GallerySettings() }
    }
}
