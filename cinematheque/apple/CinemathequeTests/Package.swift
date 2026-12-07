// swift-tools-version: 6.2
// The app's logic tested on its own: the folder the app compiles in
// (../Cinematheque/Shared/Logic, linked as this package's source, as a
// target's sources must lie within its package), needing no core,
// AVFoundation, or UI, with the app's settings (on the main actor by
// default), as the root's `zig build test -Dapple` runs each part's
// packages' tests.
import PackageDescription

let settings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let package = Package(
    name: "CinemathequeTests",
    platforms: [.macOS(.v15)],
    dependencies: [.package(path: "../../../freight/apple/FreightKit")],
    targets: [
        .target(name: "Logic", dependencies: [.product(name: "FreightKit", package: "FreightKit")], swiftSettings: settings),
        .testTarget(name: "LogicTests", dependencies: ["Logic"], swiftSettings: settings),
    ]
)
