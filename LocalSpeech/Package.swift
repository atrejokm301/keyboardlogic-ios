// swift-tools-version: 6.2
// Offline speech engine for the keyboard (build 12): Parakeet (FluidAudio). Whisper (WhisperKit) was taken out
// on 2026-12-15.
// Kept apart from SpikeKit so SpikeKit stays dependency-free and fast to test.
import PackageDescription

let package = Package(
    name: "LocalSpeech",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "LocalSpeech", targets: ["LocalSpeech"])],
    dependencies: [
        // traits: [] leaves out FluidAudio's text-to-speech, speaker diarization and the NeMo
        // text-normalization binary: the keyboard only needs speech to text.
        .package(url: "https://github.com/FluidInference/FluidAudio.git", exact: "0.18.5", traits: []),
        .package(path: "../SpikeKit"),
    ],
    targets: [
        .target(
            name: "LocalSpeech",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
                .product(name: "SpikeKit", package: "SpikeKit"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
