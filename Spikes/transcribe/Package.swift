// swift-tools-version: 5.9
// THROWAWAY SPIKE: measures transcribe.cpp streaming with Orca's Parakeet model.
// Not part of the Voice Drop package. The Swift sources in Sources/TranscribeCpp
// are the upstream binding (MIT, transcribe.cpp 0.6.0, bindings/swift).
import PackageDescription
import Foundation

let vendor = URL(fileURLWithPath: Context.packageDirectory)
    .appendingPathComponent("../../Vendor/transcribe-cpp").standardized.path

let cFlags: [SwiftSetting] = [.unsafeFlags(["-I", vendor + "/include"])]
let link: [LinkerSetting] = [
    .unsafeFlags(["-L", vendor + "/lib", "-Xlinker", "-rpath", "-Xlinker", vendor + "/lib"]),
    .linkedLibrary("c++"), .linkedLibrary("z"),
    .linkedFramework("Accelerate"), .linkedFramework("Foundation"),
    .linkedFramework("Metal"), .linkedFramework("AVFoundation"),
]

let package = Package(
    name: "transcribe-spike",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "TranscribeCpp", path: "Sources/TranscribeCpp", exclude: ["LICENSE"],
                swiftSettings: cFlags, linkerSettings: link),
        .executableTarget(name: "spike", dependencies: ["TranscribeCpp"], path: "Sources/spike",
                          swiftSettings: cFlags, linkerSettings: link),
    ]
)
