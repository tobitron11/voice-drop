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
One hotkey (default **Control+Option+Space**), two modes:

- **Hold** it (0.3 s or longer): Quick Mode. Speak, let go, it is sent.
- **Tap** it (let go in under 0.3 s): Normal Mode, a quick-entry panel (see below).

Quick Mode:

- While you hold, a small pill appears below the menu bar: `● Hört zu…` with a level meter. It never takes focus from the app you are in.
- Let go: Voice Drop waits up to 3 s for the final text, then calls the inbox. The pill shows:
  - `✓ An <destination>` for 1.5 s, then fades out
  - `Nichts verstanden` when no text came out
  - `✗ …` with a short reason on an error: the inbox script's own line (for example `✗ Orca läuft nicht`), or `✗ Inbox Fehler (<code>)`

### Normal Mode

A tap opens a slim, rounded, translucent panel in the upper third of the screen the pointer is on (light or dark like the system). It takes the keyboard focus and gives it back to the app you came from when it closes.

Top to bottom:

1. A destination chip, `→ Chief of Staff`. A click opens the same destination list as the menu; a choice there is the same setting.
2. Attachment thumbnails, each with an ✕ (only when there are any).
3. A text field that starts at one line and grows to about six.
4. Mic button with a live waveform, a lock toggle, `+` for a file, and the send button.

Speaking:

- Push-to-talk by default: hold the mic button, or hold the hotkey while the panel is open. Let go and the text settles.
- The lock toggle (next to the mic) switches to locked: it records all the time, until you unlock, send or close. A click on the mic then pauses and resumes. The lock icon and the moving waveform show that it is recording. The choice is remembered (`micLocked`); with the lock on, recording starts as soon as the panel opens.
- Text streams into the field as you speak, in the language and from the microphone chosen in the menu, on-device only. You can type and edit at any time; new speech goes on at the cursor.

Keys:

- Enter sends. Shift+Enter (or Option+Enter) is a new line.
- Esc throws the panel away. With more than 200 characters it asks first: press Esc a second time.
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

The submenu is rebuilt each time the menu opens. It asks the local Orca CLI (`/Applications/Orca.app/Contents/Resources/bin/orca`), off the main thread, with a 5 s timeout:

- the bots from `orca bot list --json`, shown as `bot:<name>`
- the chats whose title starts with `Project Lead · ` from `orca agent list --json`
- **Other chats…**: a small picker with every chat that has a title, newest first

The default is `bot:Chief of Staff`. The choice is stored in `defaults` as `destination` (the address, `bot:<name>` or `orca_session_id:<id>`) and `destinationLabel`.

- If the stored destination no longer exists, drops go to the Chief of Staff, and the submenu says so.
- If Orca can't be reached, the submenu shows `Orca läuft nicht` and the stored choice stays as it is.
- Before a drop to anything but the Chief of Staff, Voice Drop checks the destination with Orca the same way.

The inbox call is always `inbox --to <address> <text>`, the Chief of Staff included.

### Privacy

- Recognition is on-device only (`requiresOnDeviceRecognition = true`), in the language from the menu. If the Mac has no on-device model for it, Voice Drop refuses with `Lokale Erkennung nicht verfügbar`. It never falls back to Apple's servers.
- No network calls, no telemetry, no hooks. The only processes it starts are the inbox script and the two read-only `orca … list --json` calls.
- Every process is started directly with an argument array, no shell. Of the inbox output only the first line is kept, to show it in the pill or the panel on an error; it is never logged.
- Attachments stay on this Mac, in `~/.fde-workspace/attachments` (folder 700, files 600). Only their paths go into the message.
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

- `Sources/VoiceDropCore`: pure logic with tests. Hotkey parsing, the send decision (hold time, empty text), the inbox command and its runner, Orca JSON parsing and the destination fallback, the input device and language choice, Normal Mode (message body, attachment files, mic lock, panel placement), the drop state machine, the log line format.
- `Sources/VoiceDrop`: the app. Carbon hotkey, Core Audio device list, AVAudioEngine plus Speech, the HUD panel, the Normal Mode panel, the menu.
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

All settings live in the `local.voicedrop` defaults domain. The menu writes `destination`, `destinationLabel`, `inputDeviceUID`, `inputDeviceName` and `language`; the panel writes `micLocked` and `panelOrigin`. You can also set them by hand.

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
