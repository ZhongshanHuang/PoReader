// swift-tools-version: 6.2
import PackageDescription

let settings: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("StrictConcurrency=complete"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "PoText",
    platforms: [.iOS(.v15)],
    products: [.library(name: "PoText", targets: ["PoText"])],
    targets: [
        .target(name: "PoText", swiftSettings: settings),
        .testTarget(name: "PoTextTests", dependencies: ["PoText"])
    ]
)
