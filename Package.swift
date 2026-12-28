// swift-tools-version:6.0
import PackageDescription
let package = Package(name: "GeoTag", platforms: [.macOS(.v15)], targets: [
    .target(name: "GeoTagCore"),
    .testTarget(name: "GeoTagCoreTests", dependencies: ["GeoTagCore"]),
    .executableTarget(name: "GeoTagApp", dependencies: ["GeoTagCore"]),
    .executableTarget(name: "geotag", dependencies: ["GeoTagCore"]),
], swiftLanguageModes: [.v5])
