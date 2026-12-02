// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ToneLab",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ToneLab", targets: ["ToneLab"]),
        .library(name: "ToneLabCore", targets: ["ToneLabCore"]),
    ],
    targets: [
        // Pure logic: parsing, device client, sync, storage and analysis. No UI.
        .target(name: "ToneLabCore"),
        // SwiftUI macOS app.
        .executableTarget(
            name: "ToneLab",
            dependencies: ["ToneLabCore"],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "ToneLabCoreTests",
            dependencies: ["ToneLabCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
