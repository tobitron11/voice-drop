# Visual Redesign ("dark glass") Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give every Voice Drop surface the approved dark-glass look: icon A in the menu bar, a popover instead of the text menu, a SwiftUI settings window with a sidebar, a restyled Quick Mode pill and panel, and one capsule waveform.

**Architecture:** Pure presentation logic (destination grouping and search, key caps, pill content, waveform math, engine rows, status summary) goes into `VoiceDropCore` with tests. AppKit keeps the status icon, the pill, the panel and the waveform view; SwiftUI views for the popover and the settings window are hosted in AppKit and read one `AppModel: ObservableObject` that `AppController` keeps up to date and that calls back through closures, so the same `defaults` keys are written by the same code as today.

**Tech Stack:** Swift 6 / SwiftPM, AppKit, SwiftUI (hosted), Core Animation, Swift Testing. Build `make app`, test `swift test`, install `make install`.

**Spec:** `docs/superpowers/specs/2026-12-31-visual-redesign-design.md` (with the "Calls made after the builder check"). Mockup: `docs/superpowers/mockups/2026-12-31-dark-glass-direction.html`.

## Parallelism

- Wave 1 (parallel, disjoint files): Tasks 1, 2, 3, 4, 5 (all `VoiceDropCore`).
- Wave 2 (parallel): Task 6 (tokens, icon, status item), Task 7 (waveform view).
- Wave 3 (parallel): Task 8 (pill), Task 9 (panel). Both touch `AppController.swift` in one small, separate place each; merge one after the other.
- Wave 4 (sequential): Task 10 (model + popover), Task 11 (settings window), Task 12 (cleanup, README, full check).

## Global Constraints

- macOS 14+, Command Line Tools only. **No SwiftUI macros** (`@State`, `@Entry`, `#Preview`, `@Observable`): they do not compile here. View state lives in `AppModel` (`ObservableObject`, `@Published`), views take it as `@ObservedObject` and use `$model.x` bindings.
- `defaults` keys unchanged: `hotkey`, `destination`, `destinationLabel`, `inputDeviceUID`, `inputDeviceName`, `language`, `speechEngine`, `showMenuBarIcon`, `panelTransparency`, `micPushToTalk`, `panelOrigin`, `inboxPath`, `orcaPath`, `debugSpeech`.
- Tokens (exact): gradient `#59C7FF` → `#7A6BFF` → `#FF6FA8`; accent `#7B82FF`; recording `#FF5A4F`, mic gradient `#FF6A5F` → `#FF3D6E`; OK `#46D38A`; warning `#F5A524`; text / secondary / faint = white at 0.95 / 0.56 / 0.32; glass tint `rgba(26,26,32,0.80)` over `NSVisualEffectView` `.hudWindow` `.behindWindow`; hairline white 0.09; card white 0.06; control white 0.10. Radii: panel 20, popover 16, cards 14, rows 11, pill = height / 2.
- Every own window forces `NSAppearance(named: .darkAqua)`; SwiftUI roots add `.preferredColorScheme(.dark)`.
- German UI copy as given in the spec and below; no network; never log transcripts.
- No live mic level outside an active recording: nothing in the popover or settings starts audio input.
- Behavior of Quick Mode, Normal Mode, hotkeys, Esc cancel, speech engines and sending stays as it is.

## Review Focus

- Closing the popover without choosing anything gives the focus back to the app that was in front (Task 10 manual check).
- Destination search ignores case and diacritics ("muller" finds "Frau Müller") and an empty query shows everything (Task 1 tests).
- Levels that are NaN, negative, above 1, and views or pills with zero width or one bar do not crash or draw garbage (Task 4 tests, Task 7 manual).
- A very long destination name or error text keeps the pill on screen and readable (truncated tail, max width 420 pt) (Task 8 manual).
- With the menu bar icon hidden, reopening the app still opens the settings window, and quitting from it works (Task 11 manual).

---

### Task 1: Destinations keep agent and repo; grouped, searchable list; badges

**Files:**
- Modify: `Sources/VoiceDropCore/Destination.swift`
- Create: `Sources/VoiceDropCore/DestinationList.swift`
- Modify: `Tests/VoiceDropCoreTests/OrcaFixtures.swift` (add `agent`/`repo` to a few rows)
- Test: `Tests/VoiceDropCoreTests/DestinationListTests.swift`

**Interfaces:**
- Produces:
  - `Destination` gains `public let agent: String?` and `public let repo: String?` (both default nil in `init`, `.bot`, `.chat`; not part of equality, like `detail`). `parseBots` reads `agent`; `parseChats` reads `agent` and `repo`.
  - `public enum DestinationBadge: Equatable, Sendable { case bot, claude, pi, codex, other(String) }` with `public var label: String` ("BOT", "Claude", "Pi", "Codex", the raw id capitalized).
  - `public var Destination.badge: DestinationBadge?`: `.bot` for bots; for chats from `agent` (nil when no agent).
  - `public struct DestinationList: Equatable, Sendable { public let bots: [Destination]; public let projectLeads: [Destination]; public let others: [Destination]; public var isEmpty: Bool }`
  - `public static func DestinationList.make(directory: OrcaDirectory?, query: String) -> DestinationList`: bots with Chief of Staff first when missing (as the menu does today); `projectLeads` = `directory.projectLeads`; `others` = remaining chats, newest first; a non-empty query keeps rows whose label, detail, repo or agent contain it, case- and diacritic-insensitive (`localizedStandardContains` or folding).

- [ ] **Step 1: Write the failing tests**

`parsesAgentAndRepo` (fixture chat with `"agent":"pi","repo":"builderOS"` → `agent == "pi"`, `repo == "builderOS"`; a bot with `"agent":"claude"` → `agent == "claude"`), `missingAgentIsNil`, `badges` (`.bot` for bots; "claude" → `.claude`, "pi" → `.pi`, "codex" → `.codex`, "opencode" → `.other("opencode")` with label "Opencode"; nil agent → nil), `equalityIgnoresAgentAndRepo`, `listGroupsBotsLeadsOthers` (a "Project Lead · X" chat only in `projectLeads`, never in `others`), `chiefOfStaffAlwaysFirst` (directory without it, and `nil` directory → `bots == [.chiefOfStaff]`), `emptyQueryShowsAll`, `searchIsCaseAndDiacriticInsensitive` ("muller" finds "Frau Müller", "BUILDEROS" finds a chat with repo "builderOS"), `searchMatchesWorkspaceInDetail`, `searchWithNoHitsIsEmpty` (`isEmpty == true`).

- [ ] **Step 2: Run, see them fail**

Run: `swift test --filter DestinationListTests` — Expected: build error, `DestinationList` not found.

- [ ] **Step 3: Implement** the fields, parsing, `badge` and `DestinationList.make` as in Interfaces.

- [ ] **Step 4: Run, see them pass** — `swift test` all pass.

- [ ] **Step 5: Commit** `git commit -m "Core: destinations keep agent and repo; grouped, searchable list with badges"`

---

### Task 2: Hotkey key caps

**Files:**
- Modify: `Sources/VoiceDropCore/Hotkey.swift`
- Test: `Tests/VoiceDropCoreTests/HotkeyTests.swift` (add tests)

**Interfaces:**
- Produces: `public func Hotkey.keyCaps(keyLabel: String?) -> [String]`: one cap per modifier in the order ⌃ ⌥ ⇧ ⌘, then one cap for the key (the layout label uppercased when given, else the same name `display` uses: "Space", "F5", "K"; `escape` shows as "Esc").

- [ ] **Step 1: Failing tests** `keyCapsForTheDefault` (`ctrl+opt+space` → `["⌃","⌥","Space"]`), `keyCapsUseTheLayoutLabel` (`cmd+y` with label "z" → `["⌘","Z"]`), `keyCapsModifierOrder` (`cmd+shift+ctrl+k` → `["⌃","⇧","⌘","K"]`), `keyCapsForNamedKeys` (`shift+f5` → `["⇧","F5"]`, `ctrl+escape` → `["⌃","Esc"]`), `displayMatchesCapsJoined` (for the default, `display(keyLabel:nil) == keyCaps(keyLabel:nil).joined()` except the Esc case).
- [ ] **Step 2: Run, see them fail** — `swift test --filter HotkeyTests`.
- [ ] **Step 3: Implement** `keyCaps`.
- [ ] **Step 4: Run, see them pass** — `swift test`.
- [ ] **Step 5: Commit** `git commit -m "Core: hotkey as key caps"`

---

### Task 3: Pill content from the drop state

**Files:**
- Modify: `Sources/VoiceDropCore/DropMachine.swift` (add `HUDKind`, keep `hud` until Task 8)
- Create: `Sources/VoiceDropCore/PillPresentation.swift`
- Test: `Tests/VoiceDropCoreTests/PillPresentationTests.swift`

**Interfaces:**
- Produces:
  - `public enum DropMachine.HUDKind: Equatable, Sendable { case listening, transcribing, sending, sent(String), nothingUnderstood, cancelled, error(String) }` and `public var DropMachine.hudKind: HUDKind?` (nil exactly when `hud` is nil today: idle, Normal Mode, listening before the hold is confirmed).
  - `public struct PillPresentation: Equatable, Sendable { public enum Icon: Equatable, Sendable { case recordingDot, spinner, check, warning, none }; public let icon: Icon; public let text: String; public let shimmer: Bool; public let showsWaveform: Bool; public let escHint: Bool }`
  - `public init?(kind: DropMachine.HUDKind?, escAvailable: Bool)`, nil for nil kind.
  - Mapping (exact copy): listening → `.recordingDot`, "Hört zu", waveform, esc = `escAvailable`; transcribing → `.spinner`, "Verarbeite…", shimmer, esc = `escAvailable`; sending → `.spinner`, "Sende…", no esc; sent(l) → `.check`, "An \(l)"; nothingUnderstood → `.none`, "Nichts verstanden"; cancelled → `.none`, "Abgebrochen"; error(m) → `.warning`, m.

- [ ] **Step 1: Failing tests** `hudKindFollowsTheMachine` (press → nil; `holdElapsed` → `.listening`; release → `.transcribing`; transcript → `.sending`; success → `.sent("X")`; cancel → `.cancelled`; error → `.error(m)`; tap → nil in Normal Mode), `listeningShowsWaveformAndEscOnlyWhenAvailable` (`escAvailable: false` → `escHint == false`), `transcribingShimmers`, `sendingHasNoEsc`, `everyKindHasExactCopy` (the strings above), `nilKindIsNoPill`.
- [ ] **Step 2: Run, see them fail** — `swift test --filter PillPresentationTests`.
- [ ] **Step 3: Implement** `hudKind` (from `state` and the existing `holdConfirmed`) and `PillPresentation`.
- [ ] **Step 4: Run, see them pass** — `swift test`.
- [ ] **Step 5: Commit** `git commit -m "Core: pill content from the drop state"`

---

### Task 4: Waveform math

**Files:**
- Create: `Sources/VoiceDropCore/WaveformModel.swift`
- Test: `Tests/VoiceDropCoreTests/WaveformModelTests.swift`

**Interfaces:**
- Produces: `public struct WaveformModel: Sendable { public init(historyLength: Int = 120); public mutating func push(_ level: Float); public mutating func tick(); public func bars(count: Int) -> [Double]; public static let floor = 0.08 }`
  - `push` sets the target; NaN, infinite or negative → 0, above 1 → 1.
  - `tick` (once per display frame): `smoothed += (target - smoothed) * (target > smoothed ? 0.35 : 0.12)`, then insert `smoothed` at the front of the history (dropping the oldest).
  - `bars(count:)`: for bar `i` with `k = i / (count - 1)` (k = 0.5 for one bar): `env = 0.35 + 0.65 * sin(π k)`, history index `Int((1 - k) * min(Double(historyLength - 1), Double(count) * 1.6))`, value `history[index] * env * 1.15` clamped to `floor ... 1`. `count <= 0` → `[]`.

- [ ] **Step 1: Failing tests** `startsFlat` (all bars == 0.08), `attackIsFast` (push 1, one tick → smoothed 0.35 visible in the newest history slot), `releaseIsSlow` (after reaching 1, push 0, one tick → 0.88), `middleBarIsTallestAndNoneAboveOne` (steady 1 for 200 ticks, 18 bars), `badLevelsAreClamped` (NaN, -1, 5, ∞), `zeroAndOneBar` (`bars(count: 0) == []`, `bars(count: 1).count == 1`), `historyScrollsToTheLeftEdge` (a single loud tick shows at the right end first, then moves left over later ticks).
- [ ] **Step 2: Run, see them fail** — `swift test --filter WaveformModelTests`.
- [ ] **Step 3: Implement** `WaveformModel`.
- [ ] **Step 4: Run, see them pass** — `swift test`.
- [ ] **Step 5: Commit** `git commit -m "Core: waveform smoothing and bar mapping"`

---

### Task 5: Engine rows and status summary

**Files:**
- Create: `Sources/VoiceDropCore/SettingsPresentation.swift`
- Test: `Tests/VoiceDropCoreTests/SettingsPresentationTests.swift`

**Interfaces:**
- Consumes: `EngineChoice`, `InstalledModel`, `OrcaVoiceSettings`, `OrcaStatus` (existing).
- Produces:
  - `public enum EnginePill: Equatable, Sendable { case live, loaded, ready, failed }` with `label`: "Live", "Geladen", "Bereit", "Nicht geladen".
  - `public struct EngineRow: Equatable, Sendable, Identifiable { public let choice: EngineChoice; public let title: String; public let detail: String; public let pill: EnginePill; public let selected: Bool; public var id: String { choice.stored } }`
  - `public static func EngineRow.rows(choice: EngineChoice, installed: [InstalledModel], orca: OrcaVoiceSettings?, loaded: Set<String>, failed: Set<String>) -> [EngineRow]` (sets hold model folder names). Order: Apple ("Apple", "Text erscheint Wort für Wort", `.live`); "Wie Orca · <displayName>" only when `orca` is readable and its model is installed ("Folgt Orcas Auswahl · Text pro Satz"); one row per installed model (`displayName`, "Fest, auch wenn Orca wechselt · Text pro Satz"). Local pill: failed → `.failed`, else loaded → `.loaded`, else `.ready`. `selected` = the stored choice (a stored choice that resolves to nothing selects nothing).
  - `public struct StatusSummary: Equatable, Sendable { public enum Tone: Equatable, Sendable { case ok, recording, warning }; public let tone: Tone; public let title: String; public let subtitle: String }`
  - `public static func StatusSummary.make(orca: OrcaStatus?, recording: Bool) -> StatusSummary`: recording → `.recording`, "Nimmt auf", "Sprich jetzt"; `.notRunning` → `.warning`, "Orca läuft nicht", "Aufnehmen geht, Senden nicht"; `.notFound` → `.warning`, "Orca nicht gefunden", "Aufnehmen geht, Senden nicht"; else (running or not yet known) → `.ok`, "Bereit", "Halten zum Sprechen, tippen fürs Panel". Recording wins.

- [ ] **Step 1: Failing tests** `appleRowAlwaysFirst`, `orcaRowOnlyWhenReadableAndInstalled`, `oneRowPerInstalledModel`, `pillsFollowLoadedAndFailed`, `selectedFollowsTheStoredChoice` (incl. a missing model → no row selected), `idsAreTheStoredValues`, `statusRecordingWins`, `statusOrcaStates`, `statusUnknownIsReady`.
- [ ] **Step 2: Run, see them fail** — `swift test --filter SettingsPresentationTests`.
- [ ] **Step 3: Implement** both types.
- [ ] **Step 4: Run, see them pass** — `swift test`.
- [ ] **Step 5: Commit** `git commit -m "Core: engine rows and status summary for the new UI"`

---

### Task 6: Tokens, drop icon, status item

**Files:**
- Create: `Sources/VoiceDrop/VDStyle.swift`, `Sources/VoiceDrop/DropIcon.swift`, `Sources/VoiceDrop/StatusItemController.swift`
- Modify: `Sources/VoiceDrop/AppController.swift` (`setUpStatusItem`, `updateStatusIcon`, `applyIconSetting` use the controller; the existing `NSMenu` stays attached until Task 10)

**Interfaces:**
- Produces:
  - `enum VDStyle` with `static let` for every token in Global Constraints as `NSColor` (and `static var swiftUI…` `Color(nsColor:)` twins for the ones Tasks 10/11 use: `accent`, `ok`, `warning`, `recording`, `text`, `secondary`, `faint`, `card`, `control`, `line`, `gradient: [Color]`), radii as `CGFloat`, and `static func makeDark(_ window: NSWindow)` (sets `.darkAqua`).
  - `enum DropIcon { static func idle() -> NSImage; static func recording(phase: CGFloat) -> NSImage; static func unreachable() -> NSImage }`, 18 × 18 pt, drawn with `NSImage(size:flipped: true)` from the mockup geometry (18-unit box): drop `M9 1.6 C9 1.6 3.4 7.3 3.4 11.2 a5.6 5.6 0 0 0 11.2 0 C14.6 7.3 9 1.6 9 1.6 Z`, stroke 1.5; bars x 6.6 / 8.35 / 10.1, width 1.3, radius 0.65, idle heights 3.2 / 6 / 3.2 centered at y 11. `idle` is a template image. `recording`: coral filled drop, white bars whose heights scale with `0.35 + 0.65 * |sin(phase + offset)|` (offsets 0, 0.9, 1.8), not a template. `unreachable`: idle drop plus an amber circle (center 14.2/14.2, r 3.6) with a dark "!" (bar 13.6, 12, 1.2 × 2.7; dot 14.2/15.8 r 0.75), not a template.
  - `@MainActor final class StatusItemController { enum IconState { case idle, recording, unreachable }; init(onClick: @escaping (NSStatusBarButton) -> Void); var state: IconState; var toolTip: String; func show(); func hide(); var button: NSStatusBarButton? }`. While `.recording` a timer at 10 fps advances `phase`; any other state invalidates it. `show`/`hide` create and remove the `NSStatusItem`.

- [ ] **Step 1: Implement** the three files and switch `AppController` to `StatusItemController` (state from today's logic: unreachable when `orcaStatus?.notice != nil`; recording comes in Task 9; until then idle or unreachable). Keep `item.menu` working by giving the controller a `menu: NSMenu?` passthrough until Task 10 removes it.
- [ ] **Step 2: Verify** — `swift build`, `make app`, then by hand: icon is crisp in a light and a dark menu bar; `VOICEDROP_ORCA=/usr/bin/false "build/Voice Drop.app/Contents/MacOS/VoiceDrop"` shows the amber badge; hiding and showing the icon in settings still works; the menu still opens.
- [ ] **Step 3: Commit** `git commit -m "Dark glass tokens, drop icon and status item controller"`

---

### Task 7: Capsule waveform view

**Files:**
- Create: `Sources/VoiceDrop/CapsuleWaveformView.swift`

**Interfaces:**
- Consumes: `WaveformModel` (Task 4), `VDStyle` (Task 6; until it lands use the gradient hex values from Global Constraints locally and switch on merge).
- Produces: `final class CapsuleWaveformView: NSView { init(barCount: Int? = nil); var active: Bool; func push(_ level: Float) }`.
  - Layer-backed. While `active`, an `NSView.displayLink(target:selector:)` (macOS 14) on the main run loop calls `model.tick()` and redraws; when inactive the link is invalidated and the view draws faint static bars (white 0.22) at `WaveformModel.floor`.
  - Drawing: `count = barCount ?? max(1, Int(bounds.width / 6))`; slot = width / count; bar width = slot × 0.56, corner radius = bar width / 2; height = max(3, value × bounds.height), mirrored around the vertical center; all bars filled with one horizontal gradient (`NSGradient` clipped to the union of the bar paths).
  - Zero-size bounds draw nothing.

- [ ] **Step 1: Implement** the view.
- [ ] **Step 2: Verify** — `swift build`; temporarily drop the view into the panel in place of `WaveformView` (do not commit that) and check by hand that it moves with your voice, stops (and Activity Monitor shows near 0 % CPU for the app) when recording stops, and draws correctly at 86 × 22 and at full panel width.
- [ ] **Step 3: Commit** `git commit -m "Capsule waveform view"`

---

### Task 8: Quick Mode pill

**Files:**
- Modify: `Sources/VoiceDrop/HUDPanel.swift` (rewrite the view part; window behavior unchanged; remove `LevelMeterView`)
- Modify: `Sources/VoiceDrop/AppController.swift` (`hud.render(...)` call, `escapeRegistered`)
- Modify: `Sources/VoiceDropCore/DropMachine.swift` and its tests (remove the old `hud`/`HUD`/`HUDStyle` in favour of `hudKind`)

**Interfaces:**
- Consumes: `PillPresentation`, `DropMachine.hudKind` (Task 3), `CapsuleWaveformView` (Task 7), `VDStyle` (Task 6).
- Produces: `HUDPanel.render(_ pill: PillPresentation?)` and `HUDPanel.setLevel(_ level: Float)` (forwards to the waveform). `AppController` keeps `private var escapeRegistered = false`, set from the plain-Esc `register` result in `updateEscapeKeys()` (false when suspended), and calls `hud.render(PillPresentation(kind: machine.hudKind, escAvailable: escapeRegistered))`.
  - Layout: height 38, pill radius 19, dark glass; left to right: icon (8 pt pulsing coral dot / 14 pt accent spinner / 18 pt green check circle / amber "!" / nothing), text (13 pt semibold; the transcribing shimmer as a moving gradient mask), the waveform (86 × 22, 18 bars) when `showsWaveform`, then an "esc" key cap + "abbrechen" (11.5 pt, faint) when `escHint`. Width fits the content, max 420 pt with tail truncation; centered under the menu bar as today; fade-out as today.

- [ ] **Step 1: Move the old `hud` tests** in `DropMachineTests` to `hudKind` (same states, kinds instead of strings) and delete `HUD`, `HUDStyle`, `hud`. Run `swift test` — Expected: build fails in `HUDPanel`/`AppController` only.
- [ ] **Step 2: Implement** the new `render`, the layout and the Esc flag.
- [ ] **Step 3: Verify** — `swift test` all pass; `make app`; by hand: hold the hotkey (pill with dot, waveform, esc hint), release (spinner, shimmer), sent (check), Esc (Abgebrochen), `VOICEDROP_ORCA=/usr/bin/false` and a non-Chief destination (amber error), a destination with a 120-character name (truncated, on screen); a tap never shows the pill.
- [ ] **Step 4: Commit** `git commit -m "Quick Mode pill in dark glass with the capsule waveform"`

---

### Task 9: Panel restyle

**Files:**
- Modify: `Sources/VoiceDrop/NormalModeController.swift`, `Sources/VoiceDrop/NormalModeViews.swift` (remove `WaveformView`)
- Modify: `Sources/VoiceDrop/AppController.swift` (one hook)

**Interfaces:**
- Consumes: `CapsuleWaveformView` (Task 7), `VDStyle` (Task 6).
- Produces: `NormalModeController.Hooks.recordingChanged: (Bool) -> Void`, called whenever `mic.isRecording && stream.isRunning` changes (true only while audio is captured; paused or push-to-talk idle is false). `AppController` sets the status icon to `.recording` while it is true or while the machine is `.listening`.
  - Look (mockup section 3): panel radius 20, `VDStyle` glass with the existing transparency on the background only, `makeDark`; chip with a 6 pt green dot, white 0.06 fill, hairline, secondary text; ✕ as a 22 pt round button (white 0.06); text 16 pt, cursor/insertion color accent; footer separated by a hairline; mic as a 34 pt round button: coral gradient with a soft pulsing ring while recording, white 0.10 with a secondary glyph otherwise; the waveform fills between mic and lock (44 bars, inactive = faint flat); lock and + as quiet 26 pt icon buttons; send as a 34 pt accent circle with an up arrow, alpha 0.45 while the field is empty or sending; thumbnails radius 10 with the ✕ badge.
  - All existing behavior unchanged (focus, push-to-talk, lock, Esc/✕ confirm, paste, drag and drop, preview, placement, resize).

- [ ] **Step 1: Implement** the restyle and the hook.
- [ ] **Step 2: Verify** — `swift test`, `make app`; by hand against mockup section 3: recording, paused (click on mic), push-to-talk idle, long text growing to six lines, an attachment, a failed send message, transparency 0 % and 70 %; focus returns to the previous app on close; the status icon animates only while audio is captured.
- [ ] **Step 3: Commit** `git commit -m "Panel in dark glass; reports when it records"`

---

### Task 10: App model and popover

**Files:**
- Create: `Sources/VoiceDrop/AppModel.swift`, `Sources/VoiceDrop/PopoverView.swift`, `Sources/VoiceDrop/PopoverController.swift`
- Modify: `Sources/VoiceDrop/AppController.swift` (feed the model; replace the `NSMenu`, its delegate and the menu builders that only served it), `Sources/VoiceDrop/LocalModelEngine.swift` (`isLoaded`)
- Modify: `docs/superpowers/specs/2026-12-31-visual-redesign-design.md` (the popover activation line, see Step 1)

**Interfaces:**
- Consumes: Tasks 1, 2, 5, 6.
- Produces:
  - `enum SettingsPage: String, CaseIterable, Identifiable { case general, recording, recognition, destinations, appearance, about }` (titles "Allgemein", "Aufnahme", "Erkennung", "Senden an", "Darstellung", "Über"; tile colors as in the mockup).
  - `@MainActor final class AppModel: ObservableObject` with `@Published`: `status: StatusSummary`, `orcaNotice: String?`, `hotkeyCaps: [String]`, `hotkeyNote: String?`, `destinationQuery: String`, `destinations: DestinationList`, `currentDestination: Destination`, `destinationNotice: String?`, `engineRows: [EngineRow]`, `engineNote: String?`, `language: SpeechLanguage`, `onDeviceLanguages: Set<SpeechLanguage>`, `microphones: [AudioInputDevice]`, `microphoneUID: String?`, `microphoneNote: String?`, `pushToTalk: Bool`, `transparency: Double`, `iconShown: Bool`, `permissions: [PermissionRow]`, `debugSpeech: Bool`, `page: SettingsPage`; and `let actions: AppActions`.
  - `struct PermissionRow: Identifiable { enum Kind { case microphone, speech }; let kind: Kind; let title: String; let detail: String?; let allowed: Bool; let actionTitle: String?; var id: Kind }`.
  - `struct AppActions { var chooseDestination: (Destination) -> Void; var chooseEngine: (EngineChoice) -> Void; var chooseLanguage: (SpeechLanguage) -> Void; var chooseMicrophone: (String?) -> Void; var setPushToTalk: (Bool) -> Void; var setTransparency: (Double) -> Void; var setIconShown: (Bool) -> Void; var setDebugSpeech: (Bool) -> Void; var changeHotkey: () -> Void; var recheckOrca: () -> Void; var openSettings: (SettingsPage?) -> Void; var permission: (PermissionRow.Kind) -> Void; var revealLicenses: () -> Void; var revealErrorLog: () -> Void; var quit: () -> Void }`; each closure calls the existing `AppController` code path that writes the same key today.
  - `AppController.refreshModel()` recomputes every published value from the current state (call it wherever `rebuildMainMenu()` / `settings?.refresh()` is called today); `destinationQuery` changes recompute `destinations` via `DestinationList.make`.
  - `LocalModelEngine.isLoaded: Bool` (lock-protected flag set when the holder loads and cleared when it unloads), used for the `loaded` set.
  - `PopoverView(model:)` (SwiftUI, width 300, per spec "Popover"): status header with a colored dot and the summary, the amber alert row with "Neu prüfen" when `orcaNotice` is set, key caps, three rows that are SwiftUI `Menu`s (Senden an: bots, Project Leads, divider, "Weitere…" → `openSettings(.destinations)`; Erkennung: `engineRows` and the two languages; Mikrofon: "Systemstandard" and `microphones`), footer buttons "Einstellungen…" and "Beenden".
  - `@MainActor final class PopoverController { init(model: AppModel); func toggle(from button: NSStatusBarButton); func close(); var isShown: Bool }`: `NSPopover` `.transient`, `NSHostingController(rootView: PopoverView(model:))`, `makeDark` on its window; on show it remembers the frontmost app, activates Voice Drop and installs a local key monitor for ⌘, (open settings), ⌘Q (quit) and Esc (close); on close it removes the monitor and re-activates the remembered app unless the settings window was opened from the popover.

- [ ] **Step 1: Update the spec** line "opening the popover does not activate the app" to: "opening the popover activates the app (needed for the keyboard shortcuts and for the transient popover to close on an outside click) and gives the focus back to the app that was in front when it closes, unless Settings was opened". Reason: an inactive agent app receives no key events, and a transient popover in it does not reliably close. Commit with the code.
- [ ] **Step 2: Implement** the model, the popover and the wiring; remove the status `NSMenu`, `NSMenuDelegate`, `rebuildMainMenu`, `pickOtherChat` and the menu-only helpers; keep `fillSendToMenu` for the panel chip (it still pops up an `NSMenu`).
- [ ] **Step 3: Verify** — `swift test`, `make app`; by hand: click the icon (popover in dark glass), click outside (closes, previous app has the focus again), each row's menu changes the setting (check `defaults read local.voicedrop`), "Weitere…" opens settings on Senden an, ⌘, / ⌘Q / Esc, Orca not running (`VOICEDROP_ORCA=/usr/bin/false`) shows the alert and Neu prüfen works, the mic indicator stays off while the popover is open, recording state shows "Nimmt auf".
- [ ] **Step 4: Commit** `git commit -m "Popover replaces the status menu; one app model for the new UI"`

---

### Task 11: Settings window

**Files:**
- Create: `Sources/VoiceDrop/SettingsView.swift`, `Sources/VoiceDrop/SettingsPages.swift`, `Sources/VoiceDrop/SettingsWindowHost.swift`
- Delete: `Sources/VoiceDrop/SettingsWindow.swift`
- Modify: `Sources/VoiceDrop/AppController.swift` (`showSettings(page:)`, reopen handler, remove the old hooks)

**Interfaces:**
- Consumes: `AppModel`, `AppActions`, `SettingsPage` (Task 10).
- Produces:
  - `@MainActor final class SettingsWindowHost: NSObject, NSWindowDelegate { init(model: AppModel); func show(page: SettingsPage?); var isVisible: Bool; var onClose: (() -> Void)? }`: one `NSWindow` (titled, closable, miniaturizable, `.fullSizeContentView`, transparent titlebar, title hidden), content `NSHostingController(rootView: SettingsView(model:))`, about 760 × 520, `makeDark`, centered on first show; `show(page:)` sets `model.page` (or keeps the last page; first time "Allgemein"), activates the app and orders front.
  - `SettingsView(model:)`: `NavigationSplitView` with a sidebar (brand mark from `DropIcon.idle()` + "Voice Drop" / "Einstellungen", six rows with colored 22 pt tiles, "Voice Drop beenden" at the bottom) and the selected page; `.preferredColorScheme(.dark)`; glass background.
  - `SettingsPages.swift`: one view per page with the content and copy of the spec's page table (Allgemein, Aufnahme, Erkennung, Senden an, Darstellung, Über), grouped cards like the mockup. Senden an: Orca status card with "Neu prüfen", a search `TextField` bound to `$model.destinationQuery`, sections "Bots", "Project Leads", "Weitere Chats" with radio rows and `badge.label` capsules, the stored-missing note. Darstellung: `Slider` 0…0.7 bound through `actions.setTransparency`, a live preview (mini panel over the gradient with the chosen opacity). Über: version from `CFBundleShortVersionString`, privacy line, "Lizenzen" and "Fehlerprotokoll" buttons (`revealLicenses`, `revealErrorLog`), the "Sprachprotokoll (Fehlersuche)" toggle with "Zeichnet auf, was du sagst. Nur auf diesem Mac." under it.
- [ ] **Step 1: Implement** the three files and switch `AppController` over; delete the old controller.
- [ ] **Step 2: Verify** — `swift test`, `make app`; by hand on every page: each control writes its key (`defaults read local.voicedrop`) and the popover reflects it; hotkey change via "Ändern…"; search in Senden an (umlauts, repo names); engine pills (Geladen after a local drop); permissions buttons; transparency preview and the next panel; Über buttons reveal the right files; menu bar icon off → reopen the app (`open -a "Voice Drop"`) shows the window, "Voice Drop beenden" quits; the mic indicator stays off; light macOS appearance still shows dark glass.
- [ ] **Step 3: Commit** `git commit -m "Settings window with sidebar in SwiftUI"`

---

### Task 12: Cleanup, README, full check

**Files:**
- Modify: `README.md`, any file with leftovers (`WaveformView`, `LevelMeterView`, old menu helpers, `SettingsWindowController` references)

- [ ] **Step 1: Remove dead code** — `rg -n "WaveformView|LevelMeterView|SettingsWindowController|rebuildMainMenu|pickOtherChat|mainMenu" Sources` returns nothing.
- [ ] **Step 2: README** — replace the menu description with the popover, describe the six settings pages (keys unchanged), the icon states, the pill states, the speech log toggle under Über; keep the `defaults write` examples.
- [ ] **Step 3: Full verification** — `swift test` (all pass), `make app`, `codesign --verify --strict "build/Voice Drop.app"`, `make install`; one pass through every surface against the mockup in a light and a dark macOS appearance; Activity Monitor: app CPU near 0 % when idle, low while the waveform runs.
- [ ] **Step 4: Commit** `git commit -m "README for the dark glass UI; remove the old views"`
