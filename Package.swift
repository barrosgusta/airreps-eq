// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "AirRepsEQ",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "AirRepsEQ"),
        .testTarget(name: "AirRepsEQTests", dependencies: ["AirRepsEQ"])
    ]
)
