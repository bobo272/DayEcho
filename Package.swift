// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DayEchoCore", platforms: [.macOS(.v13), .iOS(.v17), .watchOS(.v10)],
    products: [.library(name: "DayEchoCore", targets: ["DayEchoCore"])],
    targets: [
        .target(name: "DayEchoCore", path: "Shared"),
        .testTarget(name: "DayEchoTests", dependencies: ["DayEchoCore"], path: "Tests")
    ]
)
