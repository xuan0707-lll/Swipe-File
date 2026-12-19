// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "InspirationCapture",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "InspirationCapture", targets: ["InspirationCapture"]),
        .executable(name: "capture-cli", targets: ["CaptureCLI"])
    ],
    targets: [
        .target(name: "InspirationCapture"),
        .executableTarget(name: "CaptureCLI", dependencies: ["InspirationCapture"]),
        .testTarget(name: "InspirationCaptureTests", dependencies: ["InspirationCapture"])
    ]
)
