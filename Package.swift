// swift-tools-version:6.0
import PackageDescription

/*
  Redshift is split into a library (RedshiftCore) so the engine can be driven by
  the GUI, the CLI and the test suite without duplicating code.

  Swift 5 language mode is deliberate: AVFoundation's AVAssetReader / AVAssetWriter
  types are not Sendable, so Swift 6 strict concurrency would force unsafe
  workarounds around them. The engine runs without concurrent reader/writer tasks,
  which removes the data races the original warnings were pointing at.
*/
let package = Package(
    name: "Redshift",
    platforms: [.macOS("15.4")],
    targets: [
        .target(name: "RedshiftCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Redshift", dependencies: ["RedshiftCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "redshift-cli", dependencies: ["RedshiftCore"],
                          path: "Sources/RedshiftCLI",
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "RedshiftTests", dependencies: ["RedshiftCore"],
                    path: "Tests/RedshiftTests",
                    swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
