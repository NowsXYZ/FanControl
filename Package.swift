// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "FanControl",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "fanctl", targets: ["fanctl"]),
        .executable(name: "FanControlApp", targets: ["FanControlApp"]),
        .library(name: "FanControlCore", targets: ["FanControlCore"]),
    ],
    targets: [
        .target(
            name: "FanControlCore",
            linkerSettings: [.linkedFramework("IOKit")]
        ),
        .executableTarget(name: "fanctl", dependencies: ["FanControlCore"]),
        .executableTarget(
            name: "FanControlApp",
            dependencies: ["FanControlCore"],
            linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("WebKit"), .linkedFramework("ServiceManagement")]
        ),
        .testTarget(name: "FanControlCoreTests", dependencies: ["FanControlCore"]),
    ]
)
