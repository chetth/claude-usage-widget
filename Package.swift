// swift-tools-version:5.9
// Lets `swift test` exercise the shared model and parser without going through Xcode.
// The app and widget themselves are built from ClaudeUsage.xcodeproj.
import PackageDescription

let package = Package(
    name: "UsageCore",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "UsageCore", path: "Shared"),
        .testTarget(name: "UsageCoreTests", dependencies: ["UsageCore"], path: "Tests/UsageCoreTests"),
    ]
)
