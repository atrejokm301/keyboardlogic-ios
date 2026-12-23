// swift-tools-version: 5.9
// The shared, testable logic: layout, autocorrect, swipe typing, next words, dictation.
// Run the tests on the Mac with:  swift test
import PackageDescription

let package = Package(
    name: "SpikeKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "SpikeKit", targets: ["SpikeKit"])],
    targets: [
        .target(name: "SpikeKit"),
        .testTarget(name: "SpikeKitTests", dependencies: ["SpikeKit"]),
    ]
)
