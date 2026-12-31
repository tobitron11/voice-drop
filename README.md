# Voice Drop

A small macOS menu-bar helper for voice notes to the Chief of Staff. Hold a hotkey in any app, speak, let go. The speech is turned into text on this Mac and handed to `~/fde-workspace/bin/inbox`.

## What it does

- Runs as a menu-bar agent (no Dock icon). The waveform icon in the menu bar shows the hotkey, the microphone and speech recognition permissions, whether German on-device recognition is available, and Quit.
- Hold **Control+Option+Space** to talk. A small pill appears below the menu bar: `● Hört zu…` with a level meter. It never takes focus from the app you are in.
- Let go: Voice Drop waits up to 3 s for the final text, then runs `~/fde-workspace/bin/inbox "<text>"`. The pill shows:
  - `✓ An Chief of Staff` for 1.5 s, then fades out
  - `Nichts verstanden` when no text came out
  - `✗ …` with a short reason on an error (for example `✗ Inbox Fehler (1)`)
- Letting go in under 0.3 s cancels without a trace (an accidental tap).

Privacy:

- Recognition is on-device only, locale de-DE (`requiresOnDeviceRecognition = true`). If the Mac can't do German on-device, Voice Drop refuses with `Lokale Erkennung nicht verfügbar`. It never falls back to Apple's servers.
- No network calls, no telemetry, no hooks.
- The inbox script is started directly with the text as one argument (Process with an argument array, no shell). Its output is discarded.
- Errors go to `~/Library/Logs/VoiceDrop.log`: a fixed message plus an error domain and code. Never the text you spoke.

## Build

Only the Command Line Tools are needed (no Xcode).

```sh
swift build        # debug build
swift test         # unit tests for VoiceDropCore
make app           # build/Voice Drop.app, ad-hoc signed
make install       # copies it to ~/Applications and prints the login-item steps
```

Layout:

- `Sources/VoiceDropCore`: pure logic with tests. Hotkey parsing, the send decision (hold time, empty text), the inbox command and its runner, the drop state machine, the log line format.
- `Sources/VoiceDrop`: the app. Carbon hotkey, AVAudioEngine plus Speech, the HUD panel, the menu.
- `Resources/Info.plist`: bundle id `local.voicedrop`, `LSUIElement`, German permission texts.

Don't start it with `swift run`. Microphone and speech access need the app bundle and its Info.plist.

## Install and start at login

```sh
make install
open ~/Applications/Voice\ Drop.app
```

To start it at login: System Settings > General > Login Items > Open at Login > `+` > Voice Drop. `make install` prints the same steps and a one-line `osascript` alternative.

## First run

1. Open the app. macOS asks for **Speech Recognition** and **Microphone** access. Allow both. If you missed a prompt, open the menu-bar icon: a line that isn't "allowed" opens the right pane in System Settings.
2. German on-device recognition needs the German speech model. If the menu says `On-device de-DE: not available`, go to System Settings > Keyboard > Dictation, turn Dictation on, add German (Deutschland) as a language and let it download. Then quit and reopen Voice Drop.
3. Check that the inbox works on its own: `~/fde-workspace/bin/inbox` needs an automation id (`FDE_INBOX_AUTOMATION` or `~/.fde-workspace/inbox-automation-id`). Without one it saves the note but exits 1, and the pill shows `✗ Inbox Fehler (1)`.
4. Hold Control+Option+Space, say a sentence, let go.

The app is ad-hoc signed. After each rebuild macOS may see it as a new app and ask for the permissions again. If it doesn't ask and recording fails, reset and reopen:

```sh
tccutil reset Microphone local.voicedrop
tccutil reset SpeechRecognition local.voicedrop
```

## Settings

Hotkey, read at launch (quit and reopen the app after a change) (default `ctrl+opt+space`):

```sh
defaults write local.voicedrop hotkey "ctrl+opt+space"
defaults write local.voicedrop hotkey "cmd+shift+k"
defaults delete local.voicedrop hotkey          # back to the default
```

Modifiers: `ctrl`/`control`, `opt`/`option`/`alt`, `shift`, `cmd`/`command`. Keys: `a`–`z`, `0`–`9`, `space`, `return`, `tab`, `escape`, `f1`–`f19`. At least one modifier is required. An invalid value falls back to the default and the menu says so. If another app already owns the combination, the menu shows `taken, not active`.

Inbox path (default `~/fde-workspace/bin/inbox`):

```sh
defaults write local.voicedrop inboxPath "~/bin/my-inbox"
```

The environment variable `VOICEDROP_INBOX` overrides both. The inbox path is read on each send, so it needs no restart. The tests run stub scripts in a temp folder; they never call the real inbox.
