// swift-tools-version: 6.0
// FerryKit: what every Apple app on Ferry shares (Ferry's typed
// interface, setup, pairing, and settings), for whichever app and suite.
import PackageDescription

let package = Package(
    name: "FerryKit",
    platforms: [.macOS(.v15), .iOS(.v18), .tvOS(.v18)],
    products: [.library(name: "FerryKit", targets: ["FerryKit"])],
    targets: [
        .target(name: "FerryKit"),
        .testTarget(name: "FerryKitTests", dependencies: ["FerryKit"]),
    ]
)
