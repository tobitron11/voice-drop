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
        // The menu-bar app: hotkey, audio, speech, HUD, process launch.
        .executableTarget(
            name: "VoiceDrop",
            dependencies: ["VoiceDropCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
            ]
        ),
        .testTarget(
            name: "VoiceDropCoreTests",
            dependencies: ["VoiceDropCore"],
            swiftSettings: testSwiftSettings
        ),
    ]
)
