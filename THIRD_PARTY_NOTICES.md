# Third-party notices

Voice Drop itself is released under the MIT License (see `LICENSE`). The app bundles these components, each under its own license. The full texts are in `Vendor/transcribe-cpp/licenses` and `Vendor/transcribe-cpp/swift/LICENSE`, and every build copies them to `Voice Drop.app/Contents/Resources/Licenses`.

| Component | What it does in Voice Drop | License |
| --- | --- | --- |
| transcribe.cpp (library and Swift bindings) | Runs the local speech models | MIT |
| ggml | Tensor library under transcribe.cpp | MIT |
| miniz | Zip and deflate code used by transcribe.cpp | MIT-style (Rich Geldreich, RAD Game Tools, Valve Software) |
| Silero VAD | Voice activity detection code in transcribe.cpp | MIT |

Voice Drop does not ship any speech model. It loads the models you installed for Orca from Orca's folder, and those keep the licenses they were published under. Orca is a separate app and is not bundled; Voice Drop talks to it only through the `orca` command-line tool.

Apple's Speech, AVFoundation and AppKit frameworks are part of macOS and are not redistributed.
