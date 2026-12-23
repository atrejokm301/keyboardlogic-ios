// swift-tools-version: 6.2
// Beta 21: FUTO Swipe's network, which reads a swipe's path, run on the phone by ExecuTorch 1.5.0.
// The network itself is a file the keyboard ships (Keyboard/futo-swipe.pte: FUTO's own int8 export of
// honorable_sturgeon, unchanged, under the FUTO Model Weights License 1.0 next to it; the app must say the
// keyboard is powered by "FUTO Swipe"). ExecuTorch's prebuilt libraries (BSD licence) come from Meta's
// download site, and SwiftPM checks each against the checksum ExecuTorch's own 1.5.0 package lists
// (github.com/pytorch/executorch, branch swiftpm-1.5.0).
// Kept apart from SpikeKit so SpikeKit stays dependency-free and fast to test.
import PackageDescription

let executorch = "https://ossci-ios.s3.amazonaws.com/executorch/"

let package = Package(
    name: "SwipeNet",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "SwipeNet", targets: ["SwipeNet"])],
    dependencies: [.package(path: "../SpikeKit")],
    targets: [
        .binaryTarget(name: "executorch", url: executorch + "executorch-1.5.0.zip",
                      checksum: "3a861b6f6afd4264033a592309564932d96af758042b5c75574069fc0893313f"),
        .binaryTarget(name: "backend_xnnpack", url: executorch + "backend_xnnpack-1.5.0.zip",
                      checksum: "df8de2e5fd8134446a10c1e6ad2170d6d3f99658244ce8d6dab977307474009b"),
        .binaryTarget(name: "kernels_optimized", url: executorch + "kernels_optimized-1.5.0.zip",
                      checksum: "57016af23701a3d1a05883a9ed882e30e86c2365bafcc638be6d6754e9e943fe"),
        .binaryTarget(name: "threadpool", url: executorch + "threadpool-1.5.0.zip",
                      checksum: "e036395eadd549dba201e5a9660976cabf978d54e8972d5c37d799d3859e5f4f"),
        .target(name: "ETShim", dependencies: ["threadpool"]),
        .target(
            name: "SwipeNet",
            dependencies: [
                "executorch", "backend_xnnpack", "kernels_optimized", "threadpool", "ETShim",
                .product(name: "SpikeKit", package: "SpikeKit"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("Accelerate"), .linkedFramework("CoreGraphics"), .linkedFramework("CoreImage"),
                .linkedFramework("CoreVideo"), .linkedLibrary("c++"),
                // The kernels and XNNPACK sign themselves up from static constructors nothing calls by
                // name: without this the linker leaves them out and the model can't load.
                .unsafeFlags(["-Xlinker", "-all_load"]),
            ]
        ),
    ]
)
