// swift-tools-version: 6.0
// FreightKit: what every Apple app on Freight shares (sources, downloads,
// and fetching from them), on FerryKit, for whichever app.
import PackageDescription

let package = Package(
    name: "FreightKit",
    platforms: [.macOS(.v15), .iOS(.v18), .tvOS(.v18)],
    products: [.library(name: "FreightKit", targets: ["FreightKit"])],
    dependencies: [.package(path: "../../../ferry/apple/FerryKit")],
    targets: [
        .target(name: "FreightKit", dependencies: [.product(name: "FerryKit", package: "FerryKit")]),
        .testTarget(name: "FreightKitTests", dependencies: ["FreightKit"]),
    ]
)
