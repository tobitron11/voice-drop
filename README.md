<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Voice Drop icon">
</p>

<h1 align="center">Voice Drop</h1>

<p align="center">
  Hold a hotkey, speak, let go. Your words land in an <a href="https://github.com/stablyai/orca">Orca</a> chat as if you had typed them.
</p>

---

Voice Drop is a small macOS menu-bar app for talking to your Orca agents from anywhere. You don't switch windows or open a chat. You don't leave the app you're working in. Speech is recognized on your Mac, and the text goes straight to the bot or chat you picked, by default the Chief of Staff's Home Chat.

## Two ways to talk

One hotkey (default **Control+Option+Space**) does both.

**Hold it** for Quick Mode. A small pill appears under the menu bar with a live waveform. Speak, let go, and the text is sent. A short tone marks start and end, Esc cancels, and if sending fails the text goes to the clipboard so nothing is lost (unless you copied something else in the meantime). Your current app keeps the focus the whole time.

**Tap it** for the panel. A slim dark-glass panel opens where you can dictate and type at the same time, fix a word before sending, and attach screenshots, images or PDFs. Enter sends. Esc throws the draft away, and asks first when it is longer than 200 characters. When the panel closes, the focus goes back to the app you came from.

## What's in it

- **Send to any Orca bot or chat.** Bots and Project Leads are one click away in the menu bar and the panel; the settings window lists every titled chat with a search field. If the chosen chat disappears, messages go to the Chief of Staff.
- **On-device speech only.** Apple's recognizer in on-device mode, or the speech models you already installed for Orca (for example Parakeet TDT v3), run locally with transcribe.cpp (they need Orca's Silero VAD model next to them). If a local model can't load, Voice Drop switches to Apple's on-device recognizer; it never falls back to a cloud service.
- **Screenshots in one click.** The camera button in the panel lets you drag over a screen area and attaches the image. macOS asks for Screen Recording the first time.
- **Settings window** for the hotkey, microphone, speech engine, tones, panel transparency and open at login.
- **German and English** interface, following your system or chosen by hand.

## Privacy

Voice Drop makes no network calls and has no telemetry. The programs it starts are the local Orca CLI (status, destinations, sending) and macOS `screencapture` for panel screenshots. What you say is not logged: the send log holds the destination, the time it took and Orca's request id or error code. The one exception is an opt-in speech debug log in the settings, which writes the recognizer's output to `~/Library/Logs/VoiceDrop-speech.log` and stays on your Mac. Attachments stay on your Mac; only their file paths go into the message.

## Requirements

- A Mac with Apple silicon, macOS 14 (Sonoma) or later
- [Orca](https://github.com/stablyai/orca), installed and running
- The Command Line Tools (`xcode-select --install`); Xcode itself is not needed

## Install

With Homebrew:

```sh
brew tap tobitron11/tap
brew trust tobitron11/tap     # Homebrew 7 only loads formulae from trusted taps
brew install voice-drop       # builds from source, about a minute
voice-drop signing-cert       # once: keeps macOS permissions across updates
voice-drop install            # copies the app to /Applications and starts it
```

Update with `brew upgrade voice-drop && voice-drop install`. Remove with `voice-drop uninstall && brew uninstall voice-drop`.

On first launch macOS asks for Microphone access (and Speech Recognition when Apple's recognizer is used). Then hold the hotkey, say a sentence and let go.

`voice-drop signing-cert` creates a self-signed code-signing identity in your login keychain. macOS ties permissions to an app's signature, and without a stable one it would ask again after every update. The key never leaves your Mac.

## Build from source

```sh
git clone https://github.com/tobitron11/voice-drop.git
cd voice-drop
make signing-cert   # once, optional (see above)
make install        # builds, signs and copies to /Applications
swift test          # unit tests
```

The code is Swift 6 with SwiftPM, AppKit and hosted SwiftUI. `Sources/VoiceDropCore` holds the logic and is covered by tests; `Sources/VoiceDrop` is the app. Start it from the bundle, not with `swift run`: microphone and speech access need the app's Info.plist.

## Documentation

The [guide](docs/guide.md) covers every control, setting and `defaults` key, how sending works, the speech engines and troubleshooting.

## Author

Made by Tobias Plewka. Say hello on [LinkedIn](https://www.linkedin.com/in/tobias-plewka).

If Voice Drop saves you some typing, you can [buy me a coffee](https://buymeacoffee.com/tobitron).

## Status and license

Voice Drop is a personal project, version 0.1.0, in private testing. A license will be added before the repository goes public. The bundled transcribe.cpp, ggml, miniz and Silero VAD components keep their own licenses, found in `Vendor/transcribe-cpp/licenses`.
