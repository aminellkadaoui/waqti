// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Waqt",
    defaultLocalization: "ar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Waqt",
            path: "Sources/Waqt",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "WaqtTests",
            dependencies: ["Waqt"],
            path: "Tests/WaqtTests",
            resources: [.copy("Fixtures")]
        )
    ]
)
