// swift-tools-version:6.0
import PackageDescription

// No external dependencies: everything builds with the Command Line Tools already on the Mac.
let package = Package(
    name: "SkydiveVoice",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "skydive-voice", targets: ["SkydiveVoice"])
    ],
    targets: [
        // Pure logic (Foundation only): text tracking, dedup, speech queue, ElevenLabs client.
        .target(name: "VoiceCore"),
        // Thin wrappers over public macOS frameworks: ScreenCaptureKit, Vision, AX, AVFoundation, Keychain.
        .target(name: "VoiceMac", dependencies: ["VoiceCore"]),
        // Menu bar app + CLI (same binary).
        .executableTarget(name: "SkydiveVoice", dependencies: ["VoiceCore", "VoiceMac"]),
        .testTarget(name: "VoiceCoreTests", dependencies: ["VoiceCore"]),
        .testTarget(name: "VoiceMacTests", dependencies: ["VoiceMac", "VoiceCore"]),
    ],
    swiftLanguageModes: [.v5]
)
