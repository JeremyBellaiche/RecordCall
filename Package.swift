// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RecordCall",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.18.0"),
    ],
    targets: [
        .target(name: "RecordCallCore"),
        .executableTarget(
            name: "RecordCall",
            dependencies: [
                "RecordCallCore",
                .product(name: "WhisperKit", package: "WhisperKit"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "RecordCallCoreTests", dependencies: ["RecordCallCore"]),
    ]
)
