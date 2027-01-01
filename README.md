<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Voice Drop icon">
</p>

<h1 align="center">Voice Drop</h1>

<p align="center">
  Global voice input for <a href="https://github.com/stablyai/orca">Orca</a>. Hold a hotkey in any app, speak, let go, and your words go to the agent or bot you picked.
</p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple" alt="macOS 14 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon-only-black" alt="Apple silicon">
  <img src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white" alt="Swift 6">
  <a href="#install"><img src="https://img.shields.io/badge/brew-tobitron11%2Ftap-FBB040?logo=homebrew&logoColor=white" alt="Homebrew tap"></a>
</p>

<p align="center">
  <img src="docs/images/hero.png" alt="Hold Control+Option+Space in any app and speak; a pill under the menu bar shows a live waveform. Let go and the text goes to the Orca agent or bot you picked. Tap the key instead for a panel where you can fix a word, attach a screenshot and press Enter.">
</p>

---

Voice Drop is an extension for Orca users that adds voice input to the whole Mac. Orca's own voice input works only while Orca is in front, and general dictation tools type into whichever window has the focus. With Voice Drop you choose the receiver ahead of time (any bot or agent chat) and then talk to it from any app, without switching windows. Speech is recognized on your Mac, and the text is sent to that receiver automatically. It shows up in the chat as if you had typed it.

Voice Drop sits in the menu bar and needs Orca to send; it has no chat of its own.

<p align="center">
  <img src="docs/images/popover.png" width="326" alt="The Voice Drop menu in the menu bar: status, hotkey, receiver, speech model and microphone">
</p>

## Two ways to talk

One hotkey (default **Control+Option+Space**) does both.

**Hold it** for Quick Mode. A small pill appears under the menu bar with a live waveform. Speak, let go, and the text is sent automatically to your selected agent or bot. A short tone marks start and end, Esc cancels, and if sending fails the text goes to the clipboard so nothing is lost (unless you copied something else in the meantime). Your current app keeps the focus the whole time.

<p align="center">
  <img src="docs/images/pill.png" width="287" alt="The Quick Mode pill under the menu bar: Listening, a live waveform and Esc to cancel">
</p>

**Tap it** for the panel. A slim dark-glass panel opens where you can dictate and type at the same time, fix a word before sending, and attach screenshots, images or PDFs. Enter sends. Esc throws the draft away, and asks first when it is longer than 200 characters. When the panel closes, the focus goes back to the app you came from.

<p align="center">
  <img src="docs/images/panel.png" width="560" alt="The Voice Drop panel with the receiver chip, the text field, the microphone and the screenshot button">
</p>

## What's in it

- **Pick the receiver once.** Star the bots and chats you talk to most. Your favorites and Orca's bots are one click away in the menu bar and the panel; the settings window lists every titled chat, grouped by agent (Claude, Codex, Pi and so on), with a search field. There is no default receiver: until you pick one, nothing is sent and Quick Mode leaves the text on the clipboard. If the chosen chat disappears, Voice Drop stops sending and asks you to pick a new one.
- **Shows what it needs from Orca.** The settings list whether Orca is installed and running and which speech models it has, each with a button to download, start or open Orca.
- **On-device speech only.** Apple's recognizer in on-device mode, or the speech models you already installed for Orca (for example Parakeet TDT v3), run locally with transcribe.cpp (they need Orca's Silero VAD model next to them). If a local model can't load, Voice Drop switches to Apple's on-device recognizer; it never falls back to a cloud service.
- **Screenshots in one click.** The camera button in the panel lets you drag over a screen area and attaches the image. macOS asks for Screen Recording the first time.
- **Settings window** for the hotkey, microphone, speech engine, tones, panel transparency and open at login.
- **German and English** interface, following your system or chosen by hand.

<p align="center">
  <img src="docs/images/recognition.png" width="49%" alt="Settings, Recognition: Apple or one of the speech models installed for Orca">
  <img src="docs/images/about.png" width="49%" alt="Settings, About: privacy, licenses, logs and links">
</p>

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

## Inspiration

Voice Drop started from watching [OpenBar](https://github.com/wrr-studio/OpenBar) by wrr-studio, which keeps an eye on many coding agents from the menu bar and lets you answer them from there. OpenBar does much more than I need day to day, so I built just the one piece I kept wishing for: global voice input into Orca. Voice Drop shares no code with OpenBar.

## Author

Made by Tobias Plewka. Say hello on [LinkedIn](https://www.linkedin.com/in/tobias-plewka).

If Voice Drop saves you some typing, you can [buy me a coffee](https://buymeacoffee.com/tobitron).

## Status and license

Voice Drop is a personal project, version 0.2.1. It is released under the [MIT License](LICENSE). The bundled transcribe.cpp, ggml, miniz and Silero VAD components keep their own licenses; [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) lists them, and the full texts are in `Vendor/transcribe-cpp/licenses` and in the app under Settings, About, Licenses.
