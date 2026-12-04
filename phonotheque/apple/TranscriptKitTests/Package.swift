// swift-tools-version: 6.0
// TranscriptKit's tests: the folder the app and Transcribe compile in
// (../TranscriptKit, linked as this package's source, as a target's sources
// must lie within its package), tested on its own, as the root's
// `zig build test -Dapple` runs each part's packages' tests.
import PackageDescription

let package = Package(
    name: "TranscriptKitTests",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "TranscriptKit"),
        .testTarget(name: "TranscriptKitTests", dependencies: ["TranscriptKit"]),
    ]
)
