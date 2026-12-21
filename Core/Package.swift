// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JoyBridgeCore",
    platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "JoyBridgeCore", targets: ["JoyBridgeCore"])],
    targets: [
        .target(name: "JoyBridgeCore"),
        .testTarget(name: "JoyBridgeCoreTests", dependencies: ["JoyBridgeCore"])
    ]
)
