// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Imaglo",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "GalleryCore"),
        .executableTarget(name: "Imaglo", dependencies: ["GalleryCore"],
                          resources: [.copy("Tuna.icns")]),
        .testTarget(name: "GalleryCoreTests", dependencies: ["GalleryCore"]),
        .testTarget(name: "ImagloTests", dependencies: ["Imaglo"])
    ]
)
