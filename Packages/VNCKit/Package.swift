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
        .library(name: "RFBDemoServer", targets: ["RFBDemoServer"]),
        .library(name: "VoiceInput", targets: ["VoiceInput"]),
        .executable(name: "vnc-demo-server", targets: ["vnc-demo-server"]),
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
        .target(name: "VoiceInput"),
        .target(
            name: "RFBDemoServer",
            dependencies: ["RFB"]
        ),
        .executableTarget(
            name: "vnc-demo-server",
            dependencies: ["RFBDemoServer"]
        ),
        .testTarget(
            name: "RFBTests",
            dependencies: ["RFB", "RFBDemoServer"]
        ),
        .testTarget(
            name: "VoiceInputTests",
            dependencies: ["VoiceInput"]
        ),
        .testTarget(
            name: "ScreenAgentTests",
            dependencies: ["ScreenAgent", "RFB", "RFBDemoServer"]
        ),
    ],
    swiftLanguageModes: [.v6]
)
