// swift-tools-version: 5.9
// Throwaway harness: runs the app's real LocalModelEngine.swift on a WAV file,
// fed like a 48 kHz stereo microphone. No GUI, no permissions.
import PackageDescription
import Foundation

let root = URL(fileURLWithPath: Context.packageDirectory).appendingPathComponent("../..").standardized.path
let vendor = root + "/Vendor/transcribe-cpp"
let cFlags: [SwiftSetting] = [.unsafeFlags(["-I", vendor + "/include"])]
let link: [LinkerSetting] = [
    .unsafeFlags(["-L", vendor + "/lib", "-Xlinker", "-rpath", "-Xlinker", vendor + "/lib"]),
    .linkedLibrary("c++"), .linkedLibrary("z"),
    .linkedFramework("Accelerate"), .linkedFramework("Metal"), .linkedFramework("AVFoundation"),
]

let package = Package(
    name: "engine-check",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "VoiceDropCore", path: "Sources/VoiceDropCore"),
        .target(name: "TranscribeCpp", path: "Sources/TranscribeCpp", swiftSettings: cFlags, linkerSettings: link),
        .executableTarget(
            name: "enginecheck",
            dependencies: ["TranscribeCpp", "VoiceDropCore"],
            path: "Sources/enginecheck", swiftSettings: cFlags, linkerSettings: link),
    ]
)
