# Voice Drop guide

The full reference: every control, setting and file Voice Drop touches. For a short overview, see the [README](../README.md).

A small macOS menu-bar helper for voice notes to your Orca agents. Hold a hotkey in any app, speak, let go. The speech is turned into text on this Mac and written straight into the Orca bot or chat you picked. There is no default receiver; until you pick one, nothing is sent. It shows up there as if you had typed it.

## What it does

- Runs as a background agent (no Dock icon), all in dark glass whatever the system appearance. The menu bar icon is a drop with three voice bars: plain when idle, a filled coral drop with moving bars while audio is being recorded, with an amber "!" when Orca can't be reached.
- A click on the icon opens a popover: the status (Bereit, Nimmt auf, Orca läuft nicht with **Neu prüfen**), the hotkey as key caps, and three rows that each open a menu: **Senden an** (favorites, bots, "Weitere…"), **Erkennung** (engine and language) and **Mikrofon**. Then **Einstellungen…** (⌘,) and **Beenden** (⌘Q); Esc closes it. Opening it brings Voice Drop forward; closing it gives the focus back to the app you were in.

One hotkey (default **Control+Option+Space**), two modes:

- **Hold** it (0.3 s or longer): Quick Mode. Speak, let go, it is sent.
- **Tap** it (let go in under 0.3 s): Normal Mode, a quick-entry panel (see below).

Quick Mode:

- Once you have held it for 0.3 s, a pill appears below the menu bar: a pulsing dot, `Hört zu`, a live waveform and an `esc` key cap (`abbrechen`). A tap that opens the panel never shows it. It never takes focus from the app you are in.
- **Tones**: a short sound when the pill starts listening and another when you let go (default Tink and Pop, on). A tap that opens the panel and Esc stay silent. Change or turn them off under **Einstellungen… → Aufnahme**.
- **Esc cancels** while you hold the hotkey and during the short wait after you let go (until the text is sent). The pill says `Abgebrochen`; nothing is sent. Press the hotkey again to start over. Esc belongs to Voice Drop only during that time, with or without the hotkey's modifiers still held; the rest of the time other apps keep it.
- Let go: Voice Drop waits up to 3 s (12 s with a local speech model, whose first use can take a few seconds) for the final text, then sends it. The pill shows:
  - `Verarbeite…` with a spinner (Esc still cancels), then `Sende…`
  - `✓ An <destination>` with a green check for 1.5 s, then fades out
  - `Nichts verstanden` when no text came out
  - `✗ …` with a short reason on an error (`Orca läuft nicht`, `Senden fehlgeschlagen`, `Zustellung unklar – im Chat prüfen`). Quick Mode then copies the text to the clipboard so nothing is lost, unless you copied something else meanwhile.

### Normal Mode

A tap opens a slim, rounded dark-glass panel in the upper third of the screen the pointer is on. It takes the keyboard focus and gives it back to the app you came from when it closes.

Top to bottom:

1. A destination chip (green dot + the receiver's name, or `Empfänger wählen` when none is chosen) and a small round ✕ at the right that closes the panel like Esc. A click on the chip opens the same destination list as the popover; a choice there is the same setting.
2. Attachment thumbnails, each with an ✕ to remove it (only when there are any). A click on a thumbnail opens a larger view (images and PDF); close it with its ✕, Esc or a click on the image.
3. A text field that starts at one line and grows to about six.
4. A round mic button (coral and pulsing while it records), the waveform across the panel, a lock toggle, `+` for a file, a camera button for a screenshot, and the round send button. Every button has a tooltip and a soft highlight under the pointer.

The camera button hides the panel and starts the system's rectangle selection (`screencapture -i`, no sound). The selected area becomes an image attachment like a pasted one; Esc cancels and the panel just comes back, in the same place, with the text field focused. The mic keeps running while you select. The first time, macOS asks for Screen Recording; without it the panel says so under the text field.

Speaking:

- Recording starts as soon as the panel opens, no click needed. It keeps recording until you send or close. A click on the mic pauses and resumes; the moving waveform shows that it is recording.
- The lock toggle (next to the mic) switches to push-to-talk instead: nothing records until you hold the mic button or hold the hotkey while the panel is open, and let go to stop. The choice is remembered (`micPushToTalk`; absent means recording on open. An old `micLocked` value from earlier versions is ignored).
- Text streams into the field as you speak, in the language and from the microphone chosen in the popover or settings, on-device only. You can type and edit at any time; new speech goes on at the cursor.

Keys:

- Enter sends. Shift+Enter (or Option+Enter) is a new line.
- Esc or the ✕ throws the panel away. With more than 200 characters it asks first: press Esc (or ✕) a second time.
- ⌘V pastes an image from the clipboard. Text on the clipboard pastes as text.

Attachments: paste (⌘V), drag and drop of image files or images, or `+` for a file picker. png, jpg, heic, gif and pdf are allowed. On send, each one is written to `~/.fde-workspace/attachments/<YYYYMMDD-HHMMSS>-<n>.<ext>` (file mode 600, folder 700). The message is the text, a blank line, `Anhänge:`, then one absolute path per line:

```
Bitte den Fehler ansehen.

Anhänge:
/Users/you/.fde-workspace/attachments/20261231-101500-1.png
```

The panel closes with the same pill as Quick Mode (`✓ An <destination>`). If the send fails, the panel stays open with your text and shows the error under the text field. Files written for a send that was then discarded are deleted again.

The panel can be dragged by its background or the chip. Its spot is remembered per screen (`panelOrigin`); a spot that is off-screen falls back to the centre of the upper third.

### Send to

The popover row, the panel chip and the settings page all show the same list, refreshed each time one of them opens. It asks the local Orca CLI (`/Applications/Orca.app/Contents/Resources/bin/orca`), off the main thread, with a 5 s timeout:

- **Favoriten**: bots and chats you starred on the **Senden an** settings page, in the order you starred them (`favoriteDestinations` in `defaults`, a list of addresses). A favorite Orca no longer lists is hidden, not deleted.
- **Bots**: the other bots from `orca bot list --json`, shown as `bot:<name>`
- **Weitere…**: opens **Senden an** in the settings window, with every titled chat from `orca agent list --json`, grouped by agent, and a search field

No chat gets a place in these menus because of its title or its bot; what is close at hand is what you star.

There is no default. The choice is stored in `defaults` as `destination` (the address, `bot:<name>` or `orca_session_id:<id>`) and `destinationLabel`.

- Until a receiver is chosen, nothing is sent: the popover and settings say `Noch kein Empfänger gewählt`, Quick Mode puts the text on the clipboard and the panel keeps the draft.
- If the stored destination no longer exists, nothing is sent and the popover and settings ask for a new one. Voice Drop never sends to a receiver you didn't pick.
- If Orca can't be reached, the popover shows `Orca läuft nicht` and the stored choice stays as it is.
- Before every drop, Voice Drop checks the destination with Orca the same way.

Sending is `orca agent send --id=orca_session_id:<chat> --text=<text> --json`, the text unchanged (written as `--name=value`, so a text that starts with `--` stays text). For a bot the chat is its Home Chat, looked up with `orca bot chats --bot=<name> --json` for every send. There is no file, no automation and no relay terminal. Voice Drop never sends a drop a second time: when Orca can't say whether it took the message, Voice Drop asks once with `--retry-request <id>`, which only replays that send. If it stays unclear, the pill says `Zustellung unklar – im Chat prüfen`. Each send writes one line to `~/Library/Logs/VoiceDrop.log` (`SENT` or `SEND-FAILED`, the destination, Orca's request id or error code, the time it took), never the text.

### Privacy

- Recognition is on-device only, in the language from the settings window: Apple's recognizer with `requiresOnDeviceRecognition = true`, or a local model (see **Speech engines**). If the Mac has no on-device model for it, Voice Drop refuses with `Lokale Erkennung nicht verfügbar`. It never falls back to Apple's servers.
- No network calls, no telemetry, no hooks. The only processes it starts are the Orca CLI: `orca agent send` for a drop, `orca bot chats` to find a bot's Home Chat, and the read-only `orca … list --json` and `orca status --json` calls. Orca's own files are only read (see **Speech engines**).
- Every process is started directly with an argument array, no shell. Of Orca's answer only the request id or the error code is kept, for the log line.
- Attachments stay on this Mac, in `~/.fde-workspace/attachments` (folder 700, files 600). Only their paths go into the message.
- Errors go to `~/Library/Logs/VoiceDrop.log`: a fixed message plus an error domain and code. Never the text you spoke.

## Settings window

**Einstellungen…** (in the popover, ⌘,) opens a window with a sidebar. Every control writes the same `defaults` keys as before:

- **Allgemein**: the hotkey (**Ändern…**), the menu bar icon (`showMenuBarIcon`), **Beim Anmelden starten** (open at login, through macOS's login item; if macOS wants your approval, a note with a button opens System Settings > Login Items), and the permissions with a button when one is missing. Speech recognition is only listed while Apple's recognizer is in use.
- **Aufnahme**: the microphone (`inputDeviceUID`), what the panel does on open (**Sofort aufnehmen** / **Halten zum Sprechen**, `micPushToTalk`, the same as the lock in the panel; a change applies to the next panel), a note that Esc cancels in Quick Mode, and the Quick Mode **Töne**: on/off (`chimeEnabled`), the sound at start and at end (macOS system sounds, with a play button), and the volume. Choosing a sound plays it.
- **Erkennung**: the speech engine with a status per engine (Live, Bereit, Geladen, Nicht geladen) and the language (`speechEngine`, `language`). The language card only shows while Apple's recognizer is in use; local models detect the language themselves and never get a hint.
- **Senden an**: Orca's status with **Neu prüfen**, a search field (title, workspace and repo; case and accents don't matter), and every destination grouped as Favoriten, Bots and one group per agent as Orca names it in `orca agent list` (Claude-Chats, Pi-Chats, …; chats without an agent under Weitere Chats). The star on each row adds it to or removes it from the favorites (`destination`, `destinationLabel`, `favoriteDestinations`).
- **Darstellung**: how see-through the panel is (0–70 %, `panelTransparency`) with a live preview.
- **Über**: version, privacy, the bundled licenses, the error log, and **Sprachprotokoll (Fehlersuche)** (`debugSpeech`): writes what the recognizer reports and what Voice Drop made of it to `~/Library/Logs/VoiceDrop-speech.log` (mode 600). It contains what you said; it stays on this Mac.

With the icon switched off (`defaults write local.voicedrop showMenuBarIcon -bool false`) there is no status item and no Dock icon; open the app again (`open -a "Voice Drop"`, Spotlight) to get the window back; **Voice Drop beenden** is at the bottom of its sidebar.

**Language.** Voice Drop's texts come in German and English. **Allgemein → Sprache der App** switches between System, Deutsch and English (`defaults write local.voicedrop appLanguage en`, or `de`, or `system`). System follows the Mac: German if it prefers German, English otherwise. The change applies at once; macOS's own dialogs (the permission prompts, the file picker) follow from the next launch. The German texts are the source: the English ones live in `Resources/en.lproj/Localizable.strings`, keyed by the German text.

When Orca can't be reached, Voice Drop says so: the popover's status and alert row, the card on **Senden an**, the amber badge on the icon, the `✗` pill on a failed drop, and, with the icon hidden, one pill at launch. `Orca läuft nicht` means the CLI is there but the app or its runtime doesn't answer; `Orca nicht gefunden` means the CLI path isn't an executable. Dictation keeps working; only sending needs Orca.

## Speech engines

**Spracherkennung** chooses who turns speech into text:

- **Apple (auf dem Gerät)**, the default.
- **Wie Orca: <model>**: the model chosen in Orca's own voice setup.
- Any speech model Orca has installed (`~/Library/Application Support/orca/speech-models/<folder>/`, one `.gguf` per folder).

Nothing is downloaded or sent anywhere; Voice Drop only reads Orca's model files and, for "Wie Orca", a read-only copy of Orca's settings database (the copy is deleted again; the original is never opened). Orca's models run in the app itself with transcribe.cpp (MIT, bundled in `Contents/Frameworks`, licenses in `Contents/Resources/Licenses`); Orca does not need to be running.

Local models work in **phrase mode**: Parakeet TDT v3 has no streaming, so Silero VAD (the `silero-vad` model in the same folder; required) cuts your speech at pauses of 0.6 s and each phrase is recognized as a whole. In the panel the text therefore appears per phrase after a pause, not word by word; in Quick Mode the text is ready well under a second after you let go. The model loads in the background at launch (a few seconds the first time per launch) and is freed after 15 minutes without use.

If the chosen model or the VAD model is missing or fails to load, Apple's recognizer is used, the settings window says why, and a pill says `Modell nicht geladen – Apple` once. The speech recognition permission is only asked for when Apple's recognizer is in use. By hand: `defaults write local.voicedrop speechEngine -string apple` (or `orca`, or `model:<folder name>`).

## Build

Only the Command Line Tools are needed (no Xcode).

```sh
swift build        # debug build
swift test         # unit tests for VoiceDropCore
make signing-cert  # once: a local, self-signed signing identity (see below)
make app           # build/Voice Drop.app, signed with that identity (ad-hoc if it is missing)
make install       # copies it to /Applications and prints the login-item steps
make icon          # re-renders Resources/AppIcon.icns from Scripts/make-icon.swift
```

Layout:

- `Sources/VoiceDropCore`: pure logic with tests. Hotkey parsing, the send decision (hold time, empty text), sending to Orca (`OrcaSender`), Orca JSON parsing and the destination fallback, the input device and language choice, Normal Mode (message body, attachment files, mic lock, panel placement), the drop state machine, the log line format.
- `Sources/VoiceDrop`: the app. Carbon hotkey, Core Audio device list, AVAudioEngine plus Speech, the Quick Mode pill, the Normal Mode panel, the status icon, and the popover and settings window (SwiftUI, hosted in AppKit).
- `Resources/Info.plist`: bundle id `local.voicedrop`, `LSUIElement`, German permission texts.

Don't start it with `swift run`. Microphone and speech access need the app bundle and its Info.plist.

## Install with Homebrew

For other Macs (Apple silicon, macOS 14+, Command Line Tools installed: `xcode-select --install`):

```sh
brew tap tobitron11/tap
brew trust tobitron11/tap   # Homebrew 7 loads formulae only from taps you trust
brew install voice-drop               # builds from source, about a minute
voice-drop signing-cert               # once: keeps macOS permissions across upgrades
voice-drop install                    # copies the app to /Applications and starts it
```

Update: `brew upgrade voice-drop && voice-drop install`. Remove: `voice-drop uninstall && brew uninstall voice-drop`.

Homebrew builds from source, so nothing is downloaded as an app and Gatekeeper does not block it. The formula keeps the finished app as a zip in the keg (Homebrew rewrites every Mach-O file in a keg after the build, which would break the signature); `voice-drop install` unpacks it, signs it with the local identity when there is one, and opens it. Voice Drop still needs Orca installed and running.

## Install and start at login

```sh
make install
open /Applications/Voice\ Drop.app
```

`make install` also removes an older copy from `~/Applications`.

If Voice Drop is already running, quit it (popover → **Beenden**) before you open the new build.

To start it at login, turn on **Einstellungen… → Allgemein → Beim Anmelden starten**. If you'd rather do it by hand: System Settings > General > Login Items > Open at Login > `+` > Voice Drop. `make install` prints the same steps and a one-line `osascript` alternative.

## First run

1. Open the app. macOS asks for **Speech Recognition** and **Microphone** access. Allow both. If you missed a prompt, open **Einstellungen… → Allgemein**: a permission that isn't allowed has a button that asks again or opens the right pane in System Settings.
2. On-device recognition needs the speech model for the language. If the Language line says `not available on-device`, go to System Settings > Keyboard > Dictation, turn Dictation on, add the language (German (Deutschland) or English (US)) and let it download. Then quit and reopen Voice Drop.
3. Make sure Orca is running (the popover says `Bereit`).
4. Hold the hotkey, say a sentence, let go.

**Signing.** macOS ties permissions (Microphone, Speech Recognition, Screen Recording) to the app's signature. An ad-hoc signature changes with every build, so macOS would ask again after each rebuild. `make signing-cert` creates a self-signed identity "Voice Drop Local Signing" in your login keychain once; the key stays on this Mac. `make app` signs with it when it exists, and permissions then survive rebuilds. It is not an Apple Developer ID: other Macs still treat the app as unverified.

If permissions get stuck anyway (e.g. after switching from ad-hoc to the local identity) and recording fails, reset and reopen:

```sh
tccutil reset Microphone local.voicedrop
tccutil reset SpeechRecognition local.voicedrop
tccutil reset ScreenCapture local.voicedrop
```

## Settings

All settings live in the `local.voicedrop` defaults domain. The popover and the settings window write `destination`, `destinationLabel`, `inputDeviceUID`, `inputDeviceName`, `language`, `speechEngine`, `micPushToTalk`, `showMenuBarIcon`, `panelTransparency` (0 to 0.7: how see-through the panel's background is; text stays sharp; applies the next time the panel opens), `chimeEnabled`, `chimeStartSound`, `chimeEndSound` (a name from /System/Library/Sounds, e.g. `Tink`), `chimeVolume` (0.05 to 1) and `debugSpeech`; the panel writes `micPushToTalk` and `panelOrigin`. You can also set them by hand.

Hotkey (default `ctrl+opt+space`). The easy way is the menu item **Hotkey: … – Ändern…**. It opens a small window that records the next key combination you press in that window (a local key monitor, so no extra permission). It needs ⌘, ⌃ or ⌥, and refuses well-known system shortcuts such as ⌘Q, ⌘W, ⌘Tab and ⌘Space. **Übernehmen** saves it and switches at once. If another app already owns the combination, the old hotkey stays and the window says so. While the window is open, the old hotkey is paused, so you can record it again. Escape cancels.

By hand, read at launch (quit and reopen the app after a change):

```sh
defaults write local.voicedrop hotkey "ctrl+opt+space"
defaults write local.voicedrop hotkey "cmd+shift+k"
defaults delete local.voicedrop hotkey          # back to the default
```

Modifiers: `ctrl`/`control`, `opt`/`option`/`alt`, `shift`, `cmd`/`command`. Keys: `a`–`z`, `0`–`9`, `space`, `return`, `tab`, `escape`, `delete`, `left`/`right`/`up`/`down`, `f1`–`f19`. Letter and digit names are US key positions: on a German layout, `y` is the key labelled Z. The menu and the window show the label from your current layout. At least one modifier is required. An invalid value falls back to the default and the menu says so. If another app already owns the combination, the menu shows `belegt, nicht aktiv`.

Microphone: the menu stores the device UID. If that device isn't connected, the system default is used and the Microphone submenu says so.

Language: `defaults write local.voicedrop language en-US` (or `de-DE`, the default).

Orca CLI path (default `/Applications/Orca.app/Contents/Resources/bin/orca`):

```sh
defaults write local.voicedrop orcaPath "/path/to/orca"
```

The environment variable `VOICEDROP_ORCA` overrides it. The tests run a stub `orca` in a temp folder and use made-up Orca JSON; they never call the real Orca.
