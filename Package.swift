// swift-tools-version:5.9
import PackageDescription

var products: [Product] = [
    .library(name: "DeliveryHubCore", targets: ["DeliveryHubCore"]),
]

var targets: [Target] = [
    // Pure Foundation: deliveries, carriers, tracking links, the tracking service's messages.
    .target(name: "DeliveryHubCore"),
    .testTarget(name: "DeliveryHubCoreTests", dependencies: ["DeliveryHubCore"]),
]

#if os(macOS)
// The menu bar app itself (SwiftUI, AppKit). macOS only.
products.append(.executable(name: "DeliveryHub", targets: ["DeliveryHub"]))
targets.append(.executableTarget(name: "DeliveryHub", dependencies: ["DeliveryHubCore"]))
#endif

let package = Package(
    name: "DeliveryHub",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
