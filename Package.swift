// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Filer",
    platforms: [
        .macOS(.v13),
        .iOS(.v16)
    ],
    products: [
        .executable(
            name: "Filer",
            targets: ["Filer"]
        )
    ],
    targets: [
        .executableTarget(
            name: "Filer",
            dependencies: [],
            swiftSettings: [
                .enableExperimentalFeature("StrictConcurrency")
            ]
        ),
    ]
)