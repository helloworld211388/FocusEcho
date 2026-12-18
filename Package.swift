// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FocusEcho",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "FocusEcho"),
        .testTarget(name: "FocusEchoTests", dependencies: ["FocusEcho"], path: "MacTests")
    ]
)
