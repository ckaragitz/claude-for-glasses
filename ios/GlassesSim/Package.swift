// swift-tools-version: 6.0
import PackageDescription

// Renders the iPhone app's real glasses screens (ClaudeGlasses/Sources/Glasses) to PNGs on any
// machine, using an HTML stand-in for Meta's Display DSL. See simulate.sh.
let package = Package(
  name: "GlassesSim",
  platforms: [.macOS(.v14)],
  dependencies: [.package(path: "../ClaudeKit")],
  targets: [
    .target(name: "UIKit"),
    .target(name: "MWDATDisplay", dependencies: ["UIKit"]),
    .executableTarget(name: "GlassesSim", dependencies: ["UIKit", "MWDATDisplay", "ClaudeKit"]),
  ]
)
