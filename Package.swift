// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Port86",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Port86", targets: ["Port86"]),
        .executable(name: "WineActivator", targets: ["WineActivator"])
    ],
    targets: [
        .target(
            name: "Port86Kit",
            path: "Sources/Port86Kit"
        ),
        .executableTarget(
            name: "Port86",
            dependencies: ["Port86Kit"],
            path: "Sources/Port86"
        ),
        .executableTarget(
            name: "WineActivator",
            dependencies: ["Port86Kit"],
            path: "Sources/WineActivator",
            linkerSettings: [
                .linkedFramework("AppKit")
            ]
        ),
        .testTarget(
            name: "Port86KitTests",
            dependencies: ["Port86Kit"],
            path: "Tests/Port86KitTests"
        )
    ]
)
