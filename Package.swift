// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JoyBridge",
    platforms: [.iOS(.v15)],
    products: [.library(name: "JoyBridge", targets: ["JoyBridge"])],
    dependencies: [.package(path: "Core")],
    targets: [
        .target(
            name: "JoyBridge",
            dependencies: [.product(name: "JoyBridgeCore", package: "Core")],
            path: "Sources/JoyBridge"
        )
    ]
)
