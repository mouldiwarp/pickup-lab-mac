// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PickupLab",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "PickupLab", targets: ["PickupLab"]),
        .library(name: "PickupLabCore", targets: ["PickupLabCore"]),
    ],
    targets: [
        // Pure logic: parsing, device client, sync, storage and analysis. No UI.
        .target(name: "PickupLabCore"),
        // SwiftUI macOS app.
        .executableTarget(
            name: "PickupLab",
            dependencies: ["PickupLabCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "PickupLabCoreTests",
            dependencies: ["PickupLabCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
