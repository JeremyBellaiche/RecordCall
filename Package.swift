// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RecordCall",
    defaultLocalization: "en",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit.git", from: "0.18.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0"),
    ],
    targets: [
        // Logique pure : aucune dépendance système au-delà de Foundation.
        .target(name: "RecordCallCore", resources: [.process("Resources")]),
        // Fichiers audio (AVFoundation), sans capture : testable sans micro.
        .target(name: "RecordCallAudio", dependencies: ["RecordCallCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(
            name: "RecordCall",
            dependencies: [
                "RecordCallCore",
                "RecordCallAudio",
                .product(name: "WhisperKit", package: "WhisperKit"),
                .product(name: "SpeakerKit", package: "WhisperKit"),
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "RecordCallCoreTests", dependencies: ["RecordCallCore"]),
        .testTarget(name: "RecordCallAudioTests", dependencies: ["RecordCallAudio"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
