// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Hideous",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Hideous",
            path: "Sources/Hideous",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
            ]
        ),
    ]
)
