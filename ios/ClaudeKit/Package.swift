// swift-tools-version: 6.0
import PackageDescription

// ClaudeKit: everything the iPhone app needs to talk to Claude directly
// (Messages API chat and Managed Agents), plus the HUD model the glasses
// render. Pure Foundation, so it builds and tests on macOS, iOS and Linux.
let package = Package(
  name: "ClaudeKit",
  platforms: [.iOS(.v17), .macOS(.v14)],
  products: [.library(name: "ClaudeKit", targets: ["ClaudeKit"])],
  targets: [
    // Studio is the design skill agents use for slides, documents and flyers.
    .target(name: "ClaudeKit", resources: [.copy("Studio")]),
    .testTarget(name: "ClaudeKitTests", dependencies: ["ClaudeKit"]),
  ]
)
