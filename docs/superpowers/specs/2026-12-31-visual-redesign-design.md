# Voice Drop: Visual redesign ("dark glass")

Status: direction approved in conversation 2026-12-31; this document awaits approval.
Mockup (open in a browser): `docs/superpowers/mockups/2026-12-31-dark-glass-direction.html`.

## Intent

Voice Drop works, but it looks like a utility. Tobias wants it to look and feel high-end: a proper menu bar icon, a high-end live waveform, a modern settings window and a modern menu bar UI. The look is one consistent brand: dark glass with a blue → violet → pink gradient, coral for "recording".

It stays a personal tool. No change in what Voice Drop does, except where listed under "Behavior changes".

## Decided with Tobias

- **Menu bar icon A**: a drop with three voice bars.
- **Capsule waveform** (mirrored rounded bars with the brand gradient) in the panel and in the Quick Mode pill.
- **Settings window with a sidebar** (like macOS System Settings), six pages.
- **A popover replaces the text menu** of the status item.
- **Dark glass always**, whatever the system appearance.
- Approved calls: no live level meter in the popover or settings (it would turn on the mic and the orange mic indicator); "Senden an" becomes its own page with search and a small badge per chat, replacing the "Other chats…" alert; "Beim Öffnen: Sofort aufnehmen / Halten zum Sprechen" becomes a setting as well; an "Über" page.
- Build approach (Tobias did not object): SwiftUI for the settings window and the popover, hosted in the AppKit app; AppKit stays for the panel, the pill, the status icon and the waveform.

## Goals

- Every Voice Drop surface uses the same tokens (colors, radii, materials, type) and looks like the mockup.
- The status icon reads well at 18 pt in light and dark menu bars and shows three states: idle, recording, Orca unreachable.
- The waveform is smooth (display-refresh driven), reacts to the voice, and costs little CPU.
- Settings are easier to find: one place per topic, all existing settings present.
- Picking a destination is fast: search over bots, Project Leads and all titled chats.

## Non-goals

- A light theme variant.
- Custom fonts (SF only), sounds, onboarding, launch-at-login, new speech or sending features.
- Changing the Quick Mode / Normal Mode interaction, the hotkey logic, focus handling, text insertion or the speech engines.
- Live mic level anywhere outside an active recording.

## Anti-goals

- An animated menu bar icon while idle.
- The orange mic indicator lighting up because a menu or window was opened.
- Regressions in the panel: focus not returning to the previous app, push-to-talk, Esc/✕, attachments, paste.
- Slower panel open or a lagging waveform.
- Breaking existing `defaults` keys or `defaults write` usage.

## Constraints and facts

- AppKit menu-bar agent (`LSUIElement`), macOS 14+, Swift 6, SwiftPM, built with the Command Line Tools only (`make app`).
- **No SwiftUI macros**: with the Command Line Tools there is no `SwiftUIMacros` plugin, so `@State`, `@Entry` and `#Preview` do not compile (verified: "plugin for module 'SwiftUIMacros' not found"). `ObservableObject` with `@Published`, `@ObservedObject` and `@Binding`, `NavigationSplitView`, `Form`/`.formStyle(.grouped)`, `.searchable`, segmented `Picker`, `Slider`, `Toggle` and `.preferredColorScheme(.dark)` type-check fine. State lives in `ObservableObject` models owned by AppKit and passed in.
- `defaults` keys (domain `local.voicedrop`) stay as they are: `hotkey`, `destination`, `destinationLabel`, `inputDeviceUID`, `inputDeviceName`, `language`, `speechEngine`, `showMenuBarIcon`, `panelTransparency`, `micPushToTalk`, `panelOrigin`, `inboxPath`, `orcaPath`, `debugSpeech`.
- Today: `AppController` builds the status `NSMenu` (`rebuildMainMenu`, `fillSendToMenu`, `microphoneMenu`, `languageMenu`, `engineMenu`) and `SettingsWindowController` is a hook-driven AppKit view that embeds those menus as pop-ups. `HUDPanel` draws the pill with a small `LevelMeterView`. `WaveformView` (14 bars, `draw(_:)`) sits in the panel. The status icon is the SF Symbol `waveform` / `waveform.badge.exclamationmark`.
- Level samples already exist: `Recorder.onLevel` (Quick Mode) and `SpeechStream.onLevel` (panel), one 0…1 RMS value per tap buffer (1024 frames, about every 21–23 ms).
- Orca reports the harness per chat and bot as `agent` (`claude`, `pi`, `codex`, …) in both `orca agent list --json` and `orca bot list --json`, and chats also carry `repo` (may be null) next to `workspace` (checked against the live CLI, 2026-12-31). `Destination` keeps none of `agent` or `repo` yet; parsing adds them (optional, missing means no badge or no repo).
- Recording with `AVAudioEngine` turns on the system mic indicator; no other surface may start the input.

## Approaches considered

1. **SwiftUI for the settings window and the popover, AppKit for the rest (chosen).** Sidebar, grouped forms, segmented controls, toggles and a searchable list come close to the mockup with little code, and they follow the platform. The panel, pill, icon and waveform keep their AppKit code where focus, hotkeys and text insertion live. Cost: a second UI technology, and the macro limit above.
2. All AppKit. One technology, but every card, the sidebar and the search list are hand-built; much more code to reach the same polish. Rejected.
3. All SwiftUI including the panel. The non-activating panel, push-to-talk and cursor-anchored speech insertion are AppKit-heavy; a rewrite risks exactly the regressions listed as anti-goals. Rejected.

## Design

### Tokens (`VDStyle`)

One place for every color and size, used by AppKit and SwiftUI code alike.

| Token | Value |
|---|---|
| Gradient | `#59C7FF` → `#7A6BFF` → `#FF6FA8` (left to right) |
| Accent (buttons, selection, cursor, send) | `#7B82FF` |
| Recording (mic, dot, icon) | `#FF5A4F`, mic button gradient `#FF6A5F` → `#FF3D6E` |
| OK / Warning | `#46D38A` / `#F5A524` |
| Text / secondary / faint | white at 95 % / 56 % / 32 % |
| Glass fill / line | `rgba(26,26,32,0.80)` over `NSVisualEffectView` (`.hudWindow`, `.behindWindow`), hairline white 9 % |
| Cards / controls | white 6 % / 10 % |
| Radii | panel 20, settings window 18 (system), popover 16, cards 14, rows 11, pill = height/2 |

All Voice Drop windows force `NSAppearance(named: .darkAqua)`; SwiftUI views add `.preferredColorScheme(.dark)`. Type is SF Pro (system font) at the sizes in the mockup.

### Status icon (Icon A)

Drawn in code as an `NSImage` with a drawing handler (sharp at every scale), 18 × 18 pt:

- **Idle**: drop outline plus three bars, a template image (macOS tints it). No animation.
- **Recording** (Quick Mode listening or transcribing, or the panel recording): a filled coral drop with white bars that move. Not a template. Animated only in this state, a few frames per second is enough; it stops the moment recording stops.
- **Orca unreachable**: the idle drop plus a small amber badge with "!", replacing today's `waveform.badge.exclamationmark`. Tooltip as today.
- Hidden icon (`showMenuBarIcon = false`) works as today.

### Popover (replaces the status menu)

An `NSPopover` (`.transient`) at the status button, SwiftUI content, width 300. A click on the icon toggles it. Top to bottom, as in the mockup:

1. Status line with a dot: **Bereit** ("Halten zum Sprechen, tippen fürs Panel"), **Nimmt auf**, or **Orca läuft nicht** / **Orca nicht gefunden** with an amber alert row and **Neu prüfen**.
2. The hotkey as key caps; "(belegt, nicht aktiv)" and the invalid-setting note when they apply.
3. Rows, each a menu that changes the setting in place:
   - **Senden an**: current destination; the menu lists the bots, the Project Leads and "Weitere…" (opens Settings on the "Senden an" page). Notices for a missing destination as today.
   - **Erkennung**: the current engine and language, a status pill (Live / Geladen / Apple wird benutzt); the menu lists the engines as the settings page does.
   - **Mikrofon**: the current input; the menu lists "Systemstandard" and the devices.
4. Footer: **Einstellungen…** (⌘,) and **Beenden** (⌘Q).

Opening the popover refreshes the Orca status and the destination list, as the menu does today. No level meter.

### Settings window

An `NSWindow` (titled, closable, full-size content view, transparent title bar) hosting a SwiftUI `NavigationSplitView`, about 760 × 520, dark glass, one instance. Sidebar: brand mark (icon A + "Voice Drop"), six pages with colored tile icons, and "Voice Drop beenden" at the bottom. Opening it the existing ways (menu, popover, reopening the app) brings it front on the last page shown, or "Allgemein". A model object (`SettingsModel: ObservableObject`, owned by `AppController`) replaces `SettingsWindowController.Hooks`; it publishes the values and calls back into `AppController` for every change, so the same `defaults` keys are written by the same code as today.

| Page | Content (setting → key) |
|---|---|
| **Allgemein** | Hotkey as key caps + **Ändern…** (opens the existing `HotkeyRecorderWindow`) → `hotkey`; "Symbol in der Menüleiste" toggle → `showMenuBarIcon`; permissions (Mikrofon, Spracherkennung "nur für Apples Erkennung nötig") with state pills and a button when not allowed, same actions as today. |
| **Aufnahme** | Mikrofon picker (Systemstandard + devices, the "nicht verbunden" note) → `inputDeviceUID`/`inputDeviceName`; "Beim Öffnen" segmented **Sofort aufnehmen / Halten zum Sprechen** → `micPushToTalk` (same as the lock in the panel); a static line explaining Esc cancels in Quick Mode. |
| **Erkennung** | Engine list with radio rows: Apple ("Text erscheint Wort für Wort", pill Live), "Wie Orca: <name>" when readable, each installed model; pills Geladen / Nicht geladen; the fallback note as today → `speechEngine`. Sprache segmented Deutsch / English with the "kein Modell auf dem Gerät" marker → `language`. |
| **Senden an** | Orca status card (Orca läuft / läuft nicht / nicht gefunden, **Neu prüfen**); a search field; the list grouped **Bots**, **Project Leads**, **Weitere Chats**, each row with radio, title, detail (workspace · state, or "pausiert") and a badge (BOT, Claude, Pi, Codex, or the raw agent id); search matches title, workspace and repo; the stored-but-missing note → `destination`/`destinationLabel`. Replaces "Other chats…". |
| **Darstellung** | Transparency slider 0–70 % with a live preview of a mini panel over a gradient → `panelTransparency`. |
| **Über** | Version (`CFBundleShortVersionString`), privacy line, **Lizenzen** (reveals `Contents/Resources/Licenses` in Finder), error log (reveals `~/Library/Logs/VoiceDrop.log`), and a "Sprachprotokoll (Fehlersuche)" toggle → `debugSpeech` with a line saying it records what is said, locally. |

### Quick Mode pill

Same window behavior as today (`HUDPanel`: non-activating, ignores the mouse, all Spaces). New look: dark glass capsule, 38 pt high, centered under the menu bar.

- Listening: pulsing coral dot, "Hört zu", capsule waveform (about 86 × 22 pt, 18 bars), key cap **esc** + "abbrechen".
- Transcribing: small accent spinner, "Verarbeite…" with a shimmer, **esc** + "abbrechen".
- Sending: spinner, "Sende…" (no esc).
- Sent: green check, "An <destination>". Nothing understood, cancelled ("Abgebrochen"), error (amber "!" + text): as today, new styling.
- The texts move out of `DropMachine.hud` strings into a small presentation model so the view can lay out icon, text and key cap; the state logic does not change.

### Panel (Normal Mode)

Same structure and behavior, restyled as in the mockup: radius 20, dark glass with the existing transparency setting applied to the background only; the destination chip with a green dot; a round ✕; a 34 pt round mic button (coral gradient with a soft pulse while recording, neutral when paused or push-to-talk idle); the capsule waveform filling the space between mic and the lock (44 bars at today's width, faint flat bars when not recording); lock and + as quiet icons; a round accent send button (dimmed while empty or sending); thumbnails with radius 10. The placeholder texts stay.

### Capsule waveform (`CapsuleWaveformView`)

One AppKit view used by the panel and the pill.

- Input: `push(level:)` with the existing 0…1 values. Smoothing: fast attack, slow release (as the mockup: 0.35 / 0.12 per frame). A short history scrolls through the bars, shaped by a sine envelope so the middle is tallest.
- Drawing: bars are rounded capsules, mirrored around the middle, minimum height 3 pt, gradient fill left to right; layer-backed and redrawn on the display's refresh (`NSView.displayLink`, macOS 14) only while active; idle shows faint static bars and no timer.
- Bar count follows the width; width and height come from layout.

### Behavior changes (the only ones)

- The status item opens a popover instead of a menu.
- "Other chats…" is replaced by the "Senden an" page and its search.
- `micPushToTalk` can also be set in Settings.
- The speech debug log gets a visible toggle.

## Testing

- Unit tests in `VoiceDropCoreTests` for the new pure logic: destination grouping, search and badge mapping (with the harness kept on `Destination`); the pill presentation model for every `DropMachine` state; the waveform's level smoothing and history-to-bar mapping; whatever view-model mapping the settings pages use (for example the engine list rows and pills).
- Everything visual is checked by hand against the mockup in the real app, in a light and a dark macOS appearance, on a light and a dark wallpaper, plus: panel focus return, push-to-talk, Esc/✕, attachments; the mic indicator stays off while the popover and settings are open; CPU of the app while the waveform runs (Activity Monitor) and at idle.

## Calls made after the builder check (mine)

- **Pill**: a rewritten AppKit view (no SwiftUI), sized to its content per state like today, centered under the menu bar. Shimmer and spinner animate continuously while shown. The **esc** key cap shows only when plain Esc is actually registered for the drop; otherwise the hint is left out rather than promised.
- **Popover and focus**: opening the popover activates the app (needed for the keyboard shortcuts, and for the transient popover to close on an outside click: an inactive agent app receives no key events) and gives the focus back to the app that was in front when it closes, unless Settings was opened. "Einstellungen…" and "Weitere…" close the popover, then activate the app and show the window, as opening Settings does today. While the popover is open, a local key monitor handles ⌘, (Settings), ⌘Q (quit) and Esc (close). The popover is live: its model is an `ObservableObject` that `AppController` updates (recording state, Orca status, destination list arriving after the refresh).
- **Recording icon**: "recording" means audio is actually being captured: Quick Mode listening, or the panel with the mic running (not paused, not push-to-talk idle). The panel reports this to `AppController`. Recording wins over the Orca badge; the badge shows whenever the icon is not recording.
- **"Beim Öffnen"**: Sofort aufnehmen = `micPushToTalk` false (or absent), Halten zum Sprechen = true. A change applies the next time the panel opens; an open panel keeps its current lock state. The panel's lock keeps writing the same key, so both stay in sync.
- **Key caps**: built from `KeyboardLayout.display(hotkey)`: one cap per modifier symbol (⌃ ⌥ ⇧ ⌘, in that order) and one wide cap for the key label ("Space", "F5", "K"). Modifier-only hotkeys cannot exist (the parser requires a key).

## Left to the builder

- File layout of the new SwiftUI views, the exact model types and how `AppController` feeds them.
- Exact spacing, font weights and animation curves within the mockup's look.
- How the status icon animates (frame swap or a layer) as long as it is smooth and stops when idle.
- Whether `HotkeyRecorderWindow` gets restyled (nice to have, same tokens).

## Risks

- **SwiftUI in an agent app**: text fields in an `NSPopover` and the settings window need the app to be active to take keyboard input; the popover must activate the app when it opens and give focus back when it closes, like the settings window does today.
- **No SwiftUI macros**: some SwiftUI samples use `@State`; local view state goes into the model objects instead.
- **Icon legibility**: the drop at 18 pt must stay crisp; check at 1× and 2×.
- **Waveform cost**: a display link at 120 Hz on ProMotion; cap the work per frame and stop when not recording.
