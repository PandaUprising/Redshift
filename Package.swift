// swift-tools-version:6.0
import PackageDescription

/*
  Inbetween is split into a library (InbetweenCore) so the engine can be driven by
  the GUI, the CLI and the test suite without duplicating code.

  Swift 5 language mode is deliberate: AVFoundation's AVAssetReader / AVAssetWriter
  types are not Sendable, so Swift 6 strict concurrency would force unsafe
  workarounds around them. The engine runs without concurrent reader/writer tasks,
  which removes the data races the original warnings were pointing at.
*/
let package = Package(
    name: "Inbetween",
    platforms: [.macOS("15.4")],
    targets: [
        .target(name: "InbetweenCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Inbetween", dependencies: ["InbetweenCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "inbetween-cli", dependencies: ["InbetweenCore"],
                          path: "Sources/InbetweenCLI",
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "InbetweenTests", dependencies: ["InbetweenCore"],
                    path: "Tests/InbetweenTests",
                    swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
