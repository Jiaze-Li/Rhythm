// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "Rhythm", platforms: [.macOS(.v14)], targets: [
    .executableTarget(name: "Rhythm"),
    .testTarget(name: "RhythmTests", dependencies: ["Rhythm"])
])
