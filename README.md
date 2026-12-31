# Voice Drop

A small macOS menu-bar helper for voice notes to your Orca agents. Hold a hotkey in any app, speak, let go. The speech is turned into text on this Mac and handed to `~/fde-workspace/bin/inbox`, which passes it to the Chief of Staff or to another bot or chat you picked.

## What it does

- Runs as a menu-bar agent (no Dock icon). The waveform icon opens a menu with:
  - the hotkey
  - **Send to**: where drops go (see below)
  - **Microphone**: "System default" or one of the Core Audio input devices
  - **Language**: Deutsch (de-DE) or English (en-US), each marked when the Mac has no on-device model for it
  - the microphone and speech recognition permissions
  - Quit
- Hold **Control+Option+Space** to talk. A small pill appears below the menu bar: `● Hört zu…` with a level meter. It never takes focus from the app you are in.
- Let go: Voice Drop waits up to 3 s for the final text, then calls the inbox. The pill shows:
  - `✓ An <destination>` for 1.5 s, then fades out
  - `Nichts verstanden` when no text came out
  - `✗ …` with a short reason on an error (for example `✗ Inbox Fehler (1)`)
- Letting go in under 0.3 s cancels without a trace (an accidental tap).

### Send to

The submenu is rebuilt each time the menu opens. It asks the local Orca CLI (`/Applications/Orca.app/Contents/Resources/bin/orca`), off the main thread, with a 5 s timeout:

- the bots from `orca bot list --json`, shown as `bot:<name>`
- the chats whose title starts with `Project Lead · ` from `orca agent list --json`
- **Other chats…**: a small picker with every chat that has a title, newest first

The default is `bot:Chief of Staff`. The choice is stored in `defaults` as `destination` (the address, `bot:<name>` or `orca_session_id:<id>`) and `destinationLabel`.

- If the stored destination no longer exists, drops go to the Chief of Staff, and the submenu says so.
- If Orca can't be reached, the submenu shows `Orca läuft nicht` and the stored choice stays as it is.
- Before a drop to anything but the Chief of Staff, Voice Drop checks the destination with Orca the same way.

The inbox call is `inbox --to <address> <text>`. For the Chief of Staff it is still the plain `inbox <text>`, until `--to` has landed in every inbox (`InboxCommand.alwaysPassDestination` in the code).

### Privacy

- Recognition is on-device only (`requiresOnDeviceRecognition = true`), in the language from the menu. If the Mac has no on-device model for it, Voice Drop refuses with `Lokale Erkennung nicht verfügbar`. It never falls back to Apple's servers.
- No network calls, no telemetry, no hooks. The only processes it starts are the inbox script and the two read-only `orca … list --json` calls.
- Every process is started directly with an argument array, no shell. The inbox output is discarded.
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

- `Sources/VoiceDropCore`: pure logic with tests. Hotkey parsing, the send decision (hold time, empty text), the inbox command and its runner, Orca JSON parsing and the destination fallback, the input device and language choice, the drop state machine, the log line format.
- `Sources/VoiceDrop`: the app. Carbon hotkey, Core Audio device list, AVAudioEngine plus Speech, the HUD panel, the menu.
- `Resources/Info.plist`: bundle id `local.voicedrop`, `LSUIElement`, German permission texts.

Don't start it with `swift run`. Microphone and speech access need the app bundle and its Info.plist.

## Install and start at login

```sh
make install
open ~/Applications/Voice\ Drop.app
```

If Voice Drop is already running, quit it from the menu before you open the new build.

To start it at login: System Settings > General > Login Items > Open at Login > `+` > Voice Drop. `make install` prints the same steps and a one-line `osascript` alternative.

## First run

1. Open the app. macOS asks for **Speech Recognition** and **Microphone** access. Allow both. If you missed a prompt, open the menu-bar icon: a line that isn't "allowed" opens the right pane in System Settings.
2. On-device recognition needs the speech model for the language. If the Language line says `not available on-device`, go to System Settings > Keyboard > Dictation, turn Dictation on, add the language (German (Deutschland) or English (US)) and let it download. Then quit and reopen Voice Drop.
3. Check that the inbox works on its own: `~/fde-workspace/bin/inbox` needs an automation id (`FDE_INBOX_AUTOMATION` or `~/.fde-workspace/inbox-automation-id`). Without one it saves the note but exits 1, and the pill shows `✗ Inbox Fehler (1)`.
4. Hold the hotkey, say a sentence, let go.

The app is ad-hoc signed. After each rebuild macOS may see it as a new app and ask for the permissions again. If it doesn't ask and recording fails, reset and reopen:

```sh
tccutil reset Microphone local.voicedrop
tccutil reset SpeechRecognition local.voicedrop
```

## Settings

All settings live in the `local.voicedrop` defaults domain. The menu writes `destination`, `destinationLabel`, `inputDeviceUID`, `inputDeviceName` and `language`; you can also set them by hand.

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

Inbox path (default `~/fde-workspace/bin/inbox`), read on each send:

```sh
defaults write local.voicedrop inboxPath "~/bin/my-inbox"
```

Orca CLI path (default `/Applications/Orca.app/Contents/Resources/bin/orca`):

```sh
defaults write local.voicedrop orcaPath "/path/to/orca"
```

The environment variables `VOICEDROP_INBOX` and `VOICEDROP_ORCA` override these. The tests run stub scripts in a temp folder and use made-up Orca JSON; they never call the real inbox or Orca.
