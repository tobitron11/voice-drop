// swift-tools-version: 6.0
import Foundation
import PackageDescription

// With only the Command Line Tools installed, the Swift Testing macro plugin
// sits in a subfolder the default build system does not search. Point the
// test target at it when it is there; with Xcode this is a no-op.
let cltTestingPlugins = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let testSwiftSettings: [SwiftSetting] =
    FileManager.default.fileExists(atPath: cltTestingPlugins + "/libTestingMacros.dylib")
    ? [.unsafeFlags(["-plugin-path", cltTestingPlugins])] : []

// transcribe.cpp 0.6.0: the prebuilt libraries and headers live in Vendor/,
// the official Swift binding is vendored next to them. Only the app links it.
let vendor = URL(fileURLWithPath: Context.packageDirectory)
    .appendingPathComponent("Vendor/transcribe-cpp").path
let transcribeSwiftSettings: [SwiftSetting] = [.unsafeFlags(["-I", vendor + "/include"])]
let transcribeLinkerSettings: [LinkerSetting] = [
    // The app bundle carries the dylibs in Contents/Frameworks; the second
    // rpath lets `swift build` and `swift run` find them in Vendor/.
    .unsafeFlags([
        "-L", vendor + "/lib",
        "-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks",
        "-Xlinker", "-rpath", "-Xlinker", vendor + "/lib",
    ]),
    .linkedLibrary("c++"),
    .linkedLibrary("z"),
    .linkedFramework("Accelerate"),
    .linkedFramework("Metal"),
]

let package = Package(
    name: "VoiceDrop",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "VoiceDrop", targets: ["VoiceDrop"]),
        .library(name: "VoiceDropCore", targets: ["VoiceDropCore"]),
    ],
    targets: [
        // Pure logic, no AppKit, no audio. Everything here is unit-tested.
        .target(name: "VoiceDropCore"),
        // Official transcribe.cpp Swift binding, vendored (MIT). Third-party
        // code: Swift 5 mode, left as upstream wrote it.
        .target(
            name: "TranscribeCpp",
            path: "Vendor/transcribe-cpp/swift",
            exclude: ["LICENSE"],
            swiftSettings: transcribeSwiftSettings + [.swiftLanguageMode(.v5)],
            linkerSettings: transcribeLinkerSettings
        ),
        // The menu-bar app: hotkey, audio, speech, HUD, process launch.
        .executableTarget(
            name: "VoiceDrop",
            dependencies: ["VoiceDropCore", "TranscribeCpp"],
            swiftSettings: transcribeSwiftSettings,
            linkerSettings: transcribeLinkerSettings + [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(
            name: "VoiceDropCoreTests",
            dependencies: ["VoiceDropCore"],
            swiftSettings: testSwiftSettings
        ),
    ]
)
