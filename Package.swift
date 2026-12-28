// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "DonutDock",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "DonutDock", swiftSettings: settings),
        .testTarget(name: "DonutDockTests", dependencies: ["DonutDock"]),
    ]
)
