// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "VNCKit",
    platforms: [
        .iOS("27.0"),
        .macOS("27.0"),
    ],
    products: [
        .library(name: "RFB", targets: ["RFB"]),
        .library(name: "ScreenAgent", targets: ["ScreenAgent"]),
    ],
    targets: [
        .target(
            name: "RFB",
            linkerSettings: [.linkedLibrary("z")]
        ),
        .target(
            name: "ScreenAgent",
            dependencies: ["RFB"]
        ),
        .testTarget(
            name: "RFBTests",
            dependencies: ["RFB"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
