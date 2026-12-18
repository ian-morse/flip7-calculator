// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CardTallyCore",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "CardTallyCore", targets: ["CardTallyCore"]),
    ],
    targets: [
        .target(name: "CardTallyCore"),
        // Mac command-line tool for measuring recognition accuracy on real photos.
        .executableTarget(name: "recognize-cards", dependencies: ["CardTallyCore"]),
        .testTarget(name: "CardTallyCoreTests", dependencies: ["CardTallyCore"]),
    ]
)
