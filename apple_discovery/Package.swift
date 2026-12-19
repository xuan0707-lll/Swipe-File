// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "InboxDiscovery",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "InboxDiscovery", targets: ["InboxDiscovery"])],
    targets: [
        .target(name: "InboxDiscovery"),
        .testTarget(name: "InboxDiscoveryTests", dependencies: ["InboxDiscovery"])
    ]
)
