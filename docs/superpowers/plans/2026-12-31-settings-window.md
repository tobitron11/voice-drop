# Settings Window and Orca Status Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move Voice Drop's settings out of the crowded menu into a window, let the menu-bar icon be hidden, and always tell the user when Orca is not running.

**Architecture:** Pure logic (Orca status, icon setting, launch notice) goes into `VoiceDropCore` with unit tests. A new `SettingsWindowController` in the `VoiceDrop` target builds its popups from the same `NSMenu`s the status menu already uses, so every control writes the same `defaults` keys as today. `AppController` owns the Orca status and refreshes it at launch, on menu or window open, and when a drop fails.

**Tech Stack:** Swift 6 / SwiftPM, AppKit, Swift Testing (`@Suite`, `#expect`), macOS 14+. Build with `make app`, test with `swift test`.

**Spec:** `docs/superpowers/specs/2026-12-31-speech-engines-design.md`, section "Step 1: Settings window and Orca status". The speech engines (Step 2) get their own plan after a spike; this plan does not touch speech code.

## Global Constraints

- Every setting keeps its existing `defaults` key (`hotkey`, `destination`, `destinationLabel`, `inputDeviceUID`, `inputDeviceName`, language key from `SpeechLanguage.defaultsKey`); `defaults write local.voicedrop …` must keep working.
- New defaults key: `showMenuBarIcon` (Bool, default true when absent).
- Orca status check: `orca status --json`, 5 s timeout (`OrcaClient.defaultTimeout`), off the main thread, no background polling.
- Notice texts (German, exact): `Orca läuft nicht` (CLI present, runtime unreachable) and `Orca nicht gefunden` (CLI path not executable).
- Orca notice appears in: the settings window banner (with a "Neu prüfen" button), the first menu line, a warning variant of the menu-bar icon (only while the icon is shown), the existing `✗` pill on a failed drop, and one pill at launch when the icon is hidden.
- Dictation (Apple) keeps working without Orca; only sending needs it. The stored destination is never changed because Orca is down.
- The app stays a background app: `LSUIElement` true, no Dock icon. Opening the app again shows the settings window.
- Pure logic lives in `VoiceDropCore` and is unit-tested; windows are verified by hand. Window labels are German, like `HotkeyRecorderWindow`; the status menu keeps its current English labels.
- Never log transcripts or destination text; use `FileLog` as today.

## Review Focus

- The Orca CLI hangs or prints garbage: the status resolves to "läuft nicht" within the timeout and never blocks the UI (Task 1 tests).
- `showMenuBarIcon` is absent, or stored as a non-Bool: the icon is shown (Task 2 tests).
- Icon hidden and the window closed: the user can still reach and quit the app. The window has a "Beenden" button, and a reopen shows the window (Task 4 and 5 manual checks).
- Two Orca checks overlap and the older answer arrives last: the newer answer wins (Task 3, generation counter).
- Settings window and the Normal Mode panel open at the same time, or the window opened twice: one window instance, and focus returns to the previous app when it closes without the panel being disturbed (Task 4 manual check).

---

### Task 1: Orca status

**Files:**
- Create: `Sources/VoiceDropCore/OrcaStatus.swift`
- Modify: `Tests/VoiceDropCoreTests/OrcaFixtures.swift` (add two fixtures)
- Test: `Tests/VoiceDropCoreTests/OrcaStatusTests.swift`

**Interfaces:**
- Consumes: `ProcessCapture.run(_:_:timeout:completion:)`, `OrcaClient.defaultTimeout` (both in `OrcaClient.swift`).
- Produces:
  - `public enum OrcaStatus: Equatable, Sendable { case running, notRunning, notFound }`
  - `public static func OrcaStatus.parse(_ data: Data) -> OrcaStatus`
  - `public var OrcaStatus.notice: String?` (nil for `.running`)
  - `public static func OrcaClient.fetchStatus(orcaPath: String, timeout: Double = defaultTimeout, completion: @escaping @Sendable (OrcaStatus) -> Void)`

- [ ] **Step 1: Add fixtures and write the failing tests**

In `OrcaFixtures` add `statusRunning` (shape of `orca status --json`: `ok: true`, `result.app.running: true`, `result.runtime.reachable: true`, made-up ids) and `statusRuntimeDown` (`ok: true`, `app.running: true`, `runtime.reachable: false`). In `OrcaStatusTests` (use the stub-script helper pattern of `InboxRunnerTests`) write tests with these names and assertions:
  - `parsesRunning`: `OrcaStatus.parse(statusRunning) == .running`
  - `runtimeUnreachableIsNotRunning`: `statusRuntimeDown` → `.notRunning`
  - `appNotRunningIsNotRunning`: `app.running: false` → `.notRunning`
  - `okFalseOrGarbageIsNotRunning`: `{"ok":false}` and `"not json"` → `.notRunning`
  - `noticeTexts`: `.running.notice == nil`, `.notRunning.notice == "Orca läuft nicht"`, `.notFound.notice == "Orca nicht gefunden"`
  - `fetchStatusMissingExecutableIsNotFound`: path `/nonexistent/orca` → `.notFound`
  - `fetchStatusFailingScriptIsNotRunning`: stub `exit 1` → `.notRunning`
  - `fetchStatusRunningScript`: stub prints the `statusRunning` fixture → `.running`; assert the stub received exactly `status` and `--json` as arguments
  - `fetchStatusHangingScriptTimesOut`: stub `sleep 10`, `timeout: 1` → `.notRunning`, returned in under 3 s

- [ ] **Step 2: Run the tests and see them fail**

Run: `swift test --filter OrcaStatusTests`
Expected: build error, `OrcaStatus` not defined.

- [ ] **Step 3: Implement `OrcaStatus` and `OrcaClient.fetchStatus` in `OrcaStatus.swift`**

`parse` is `.running` only when `ok == true`, `result.app.running == true` and `result.runtime.reachable == true`; anything else, including bad JSON, is `.notRunning`. `fetchStatus` runs `ProcessCapture.run(orcaPath, ["status", "--json"], …)`: `.failure(.notExecutable)` → `.notFound`, any other failure → `.notRunning`, `.success(data)` → `parse(data)`.

- [ ] **Step 4: Run the tests and see them pass**

Run: `swift test --filter OrcaStatusTests`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/VoiceDropCore/OrcaStatus.swift Tests/VoiceDropCoreTests/OrcaFixtures.swift Tests/VoiceDropCoreTests/OrcaStatusTests.swift
git commit -m "Core: Orca status from orca status --json"
```

---

### Task 2: Icon setting and launch notice

**Files:**
- Create: `Sources/VoiceDropCore/AppSettings.swift`
- Test: `Tests/VoiceDropCoreTests/AppSettingsTests.swift`

**Interfaces:**
- Consumes: `OrcaStatus` (Task 1).
- Produces:
  - `public enum MenuBarIconSetting { public static let defaultsKey = "showMenuBarIcon"; public static func isShown(stored: Any?) -> Bool }`: true when `stored` is nil or not a `Bool`; the Bool otherwise.
  - `public enum LaunchNotice { public static func pill(status: OrcaStatus, iconShown: Bool) -> String? }`: `status.notice` when the status is not `.running` and the icon is hidden; nil otherwise.

- [ ] **Step 1: Write the failing tests**

`AppSettingsTests`:
  - `iconShownByDefault`: `isShown(stored: nil) == true`
  - `iconStoredBool`: `false` → false, `true` → true
  - `iconNonBoolFallsBackToShown`: `"no"`, `0`, `NSNull()` → true (a stored `0` or `"no"` must not hide the icon)
  - `launchPillOnlyWhenHiddenAndOrcaDown`: `(.notRunning, iconShown: false) == "Orca läuft nicht"`, `(.notFound, false) == "Orca nicht gefunden"`, `(.running, false) == nil`, `(.notRunning, true) == nil`

- [ ] **Step 2: Run, see them fail**

Run: `swift test --filter AppSettingsTests`
Expected: build error.

- [ ] **Step 3: Implement `MenuBarIconSetting` and `LaunchNotice` in `AppSettings.swift`**

- [ ] **Step 4: Run, see them pass**

Run: `swift test --filter AppSettingsTests` and then `swift test`
Expected: all pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/VoiceDropCore/AppSettings.swift Tests/VoiceDropCoreTests/AppSettingsTests.swift
git commit -m "Core: menu bar icon setting and launch notice"
```

---

### Task 3: Orca status in AppController

**Files:**
- Modify: `Sources/VoiceDrop/AppController.swift` (state near `orcaReachable`, `applicationDidFinishLaunching`, `menuNeedsUpdate`, `rebuildMainMenu`, `setUpStatusItem`, the `.sendFailed` path in `run(_:)`)

**Interfaces:**
- Consumes: `OrcaStatus`, `OrcaClient.fetchStatus`, `LaunchNotice.pill`, `MenuBarIconSetting.isShown`.
- Produces (used by Task 4):
  - `private(set) var orcaStatus: OrcaStatus?` (nil until first answer)
  - `func refreshOrcaStatus(_ done: (@MainActor () -> Void)? = nil)`: asks `OrcaClient.fetchStatus(orcaPath: orcaPath)`, drops an answer if a newer request was started since (generation counter), stores it, updates the icon and menu, then calls `done`.
  - `var onOrcaStatusChanged: (() -> Void)?` called after each stored answer.

- [ ] **Step 1: Add the status state and `refreshOrcaStatus`**

Keep it next to the existing `// MARK: Orca` section. The generation counter is an `Int` incremented per call; a completion whose captured value differs from the current one returns without storing.

- [ ] **Step 2: Wire the triggers**

Call `refreshOrcaStatus()` in `applicationDidFinishLaunching` (after `setUpStatusItem`), in `menuNeedsUpdate` next to `refreshDirectory()`, and when a drop fails: in `run(_:)` where `.sendFailed` is dispatched. At launch, pass a `done` that dispatches `.failed(text)` to the machine when `LaunchNotice.pill(status:iconShown:)` returns text (an idle machine shows it as the normal `✗` pill).

- [ ] **Step 3: Show it in the menu and on the icon**

In `rebuildMainMenu`, when `orcaStatus?.notice` is non-nil, add it as the first item (disabled, via `info(_:)`) followed by a separator. In `setUpStatusItem` and again after each stored status, set the button image to a warning symbol variant while the status is not running (try `waveform.badge.exclamationmark`; if `NSImage(systemSymbolName:)` returns nil use `exclamationmark.triangle`), template image, tooltip `Voice Drop – <notice>`; restore `waveform` when running.

- [ ] **Step 4: Verify by hand**

Run: `make app && open build/"Voice Drop.app"` with the CLI path forced:
  - `VOICEDROP_ORCA=/nonexistent/orca` → menu's first line is "Orca nicht gefunden", icon shows the warning variant.
  - `VOICEDROP_ORCA=/usr/bin/false` → "Orca läuft nicht".
  - default (Orca running) → no extra line, normal icon.
  Start the binary from a shell with the variable set: `VOICEDROP_ORCA=/usr/bin/false build/"Voice Drop.app"/Contents/MacOS/VoiceDrop`.
Expected: as listed. Also `swift test` still passes.

- [ ] **Step 5: Commit**

```bash
git add Sources/VoiceDrop/AppController.swift
git commit -m "Show when Orca is not running: menu line, icon, launch pill"
```

---

### Task 4: Settings window

**Files:**
- Create: `Sources/VoiceDrop/SettingsWindow.swift`
- Modify: `Sources/VoiceDrop/AppController.swift` (split `microphoneItem()` and `languageItem()` so their submenus are reusable; own the window; reopen handler)

**Interfaces:**
- Consumes: `AppController.orcaStatus`, `refreshOrcaStatus`, `onOrcaStatusChanged` (Task 3); the existing `fillSendToMenu(_:)`, `changeHotkey(_:)`, `Recorder.microphoneAccess`, `Recorder.speechAccess`, `openPrivacyPane(_:)`.
- Produces:
  - `@MainActor final class SettingsWindowController: NSObject, NSWindowDelegate` with `struct Hooks` (closures the controller needs: `orcaNotice: () -> String?`, `recheckOrca: () -> Void`, `changeHotkey: () -> Void`, `hotkeyText: () -> String`, `destinationMenu: () -> NSMenu`, `microphoneMenu: () -> NSMenu`, `languageMenu: () -> NSMenu`, `permissions: () -> [(name: String, state: String, actionable: Bool)]`, `permissionClicked: (Int) -> Void`, `iconShown: () -> Bool`, `setIconShown: (Bool) -> Void`, `quit: () -> Void`, `closed: () -> Void`), `init(hooks:)`, `show()`, `refresh()`.
  - In `AppController`: `private func microphoneMenu() -> NSMenu`, `private func languageMenu() -> NSMenu` (the submenus that `microphoneItem()`/`languageItem()` now wrap), `applicationShouldHandleReopen(_:hasVisibleWindows:) -> Bool` that opens the window and returns true.

- [ ] **Step 1: Refactor the menu builders**

Extract the submenu construction from `microphoneItem()` and `languageItem()` into `microphoneMenu()` and `languageMenu()`; the item functions wrap them. Behavior of the status menu must not change. Run `make app`, open the menu, confirm Microphone and Language still list and select as before.

- [ ] **Step 2: Build `SettingsWindowController`**

One `NSWindow` (titled, closable, German title "Voice Drop – Einstellungen", fixed width about 460), content as a vertical stack:
  - Orca banner (yellow-tinted label plus "Neu prüfen" button), hidden when `hooks.orcaNotice()` is nil.
  - Rows "Tastenkürzel" (current hotkey text + "Ändern…"), "Senden an" (pop-up), "Mikrofon" (pop-up), "Sprache" (pop-up).
  - Rows for each permission (name, state text, a button when actionable).
  - Checkbox "Menüleisten-Symbol anzeigen".
  - A "Beenden" button.
  Each pop-up is an `NSPopUpButton` whose `menu` is the freshly built menu from the hook (items keep their own target/action, so choices write the same defaults keys); after any choice call `refresh()` so titles update. `refresh()` rebuilds all rows from the hooks. Only one window instance: `show()` reuses and orders it front. `windowWillClose` calls `hooks.closed()`.

- [ ] **Step 3: Own it in `AppController`**

Create the controller lazily with hooks wired to existing methods (`changeHotkey` takes a sender; wrap it with a stored dummy item or split a `startHotkeyChange()` out of it, your choice). `showSettings()` does `NSApp.activate(ignoringOtherApps: true)`, `refreshDirectory()`, `refreshOrcaStatus()`, `window.show()`. `closed` calls `handFocusBack()`. Set `onOrcaStatusChanged` and the destination change path (`store(_:)`) to call `settings?.refresh()`.

- [ ] **Step 4: Verify by hand**

Run `make app`, then temporarily open the window from `applicationDidFinishLaunching` or via the reopen handler (`open -a "Voice Drop"` while it runs). Check:
  - all four rows show the current values and changing each updates `defaults read local.voicedrop` and the status menu;
  - the hotkey change flow works from the window;
  - with `VOICEDROP_ORCA=/usr/bin/false` the banner shows "Orca läuft nicht" and "Neu prüfen" re-runs the check;
  - opening twice shows one window; closing it hands focus back to the previous app;
  - with the Normal Mode panel open, opening and closing the window does not close or steal the panel's focus permanently.

- [ ] **Step 5: Commit**

```bash
git add Sources/VoiceDrop/SettingsWindow.swift Sources/VoiceDrop/AppController.swift
git commit -m "Settings window with Orca banner, built from the menu's own lists"
```

---

### Task 5: Slim menu, hidden icon, README

**Files:**
- Modify: `Sources/VoiceDrop/AppController.swift` (`setUpStatusItem`, `rebuildMainMenu`, a `applyIconSetting()`), `Sources/VoiceDrop/SettingsWindow.swift` (checkbox hook already declared), `README.md`

**Interfaces:**
- Consumes: `MenuBarIconSetting` (Task 2), `showSettings()` (Task 4).
- Produces: `private func applyIconSetting()` creates or removes the status item (`NSStatusBar.system.removeStatusItem`) from `defaults.object(forKey: MenuBarIconSetting.defaultsKey)`.

- [ ] **Step 1: Slim the menu**

`rebuildMainMenu` becomes: the Orca notice line if any, a status line with the hotkey (`Hotkey: <shown>`; keep the existing "(belegt, nicht aktiv)" and invalid-setting lines), a separator, the existing "Send to" submenu (quick switch), a separator, "Einstellungen…" (`,` key, calls `showSettings()`), "Quit". Remove the microphone, language and permission items from the menu (they live in the window). Run `make app` and confirm the menu shows exactly that.

- [ ] **Step 2: Hide and show the icon**

`applyIconSetting()` runs at launch (replace the direct `setUpStatusItem()` call) and from the checkbox hook (which writes `showMenuBarIcon` to defaults first). When hidden, no status item exists and `LaunchNotice` may produce the launch pill (Task 3 wiring uses `MenuBarIconSetting.isShown`). When shown again the icon includes the current Orca status variant.

- [ ] **Step 3: README**

Update the "What it does" menu list and add a "Settings" section: the window, its rows, `showMenuBarIcon` (`defaults write local.voicedrop showMenuBarIcon -bool false`), how to bring the window back (open the app again), and the Orca notice places. Keep the existing "Send to" section accurate.

- [ ] **Step 4: Full verification**

Run: `swift test` — expected all pass. Run `make app` and check by hand:
  - uncheck "Menüleisten-Symbol anzeigen": icon disappears at once; `open -a "Voice Drop"` brings the window back; "Beenden" quits;
  - relaunch with the icon hidden and `VOICEDROP_ORCA=/usr/bin/false`: the `✗ Orca läuft nicht` pill appears once at launch; with Orca running, no pill;
  - a real hold-to-talk drop still sends to the chosen destination, and with `VOICEDROP_ORCA=/usr/bin/false` a drop to a non-Chief destination shows its normal `✗` pill.

- [ ] **Step 5: Commit**

```bash
git add Sources/VoiceDrop/AppController.swift Sources/VoiceDrop/SettingsWindow.swift README.md
git commit -m "Slim status menu, hideable icon, README for the settings window"
```
