# Speech Engines Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let Voice Drop recognize speech with a local model that Orca has installed (or follow Orca's own choice), next to Apple's recognizer, in both Quick Mode and the Normal Mode panel.

**Architecture:** `Recorder` (Quick Mode) and `SpeechStream` (Normal Mode) stop talking to `SFSpeechRecognizer` directly. Both ask a `SpeechEngine` for a `SpeechRequest` (append audio, end audio, cancel, results by callback), which is exactly the shape of the SFSpeech calls they make today. `AppleEngine` wraps the current code; `LocalModelEngine` runs transcribe.cpp (bundled, pinned) on a model file from Orca's `speech-models/` folder. Discovery, Orca's setting and the choice logic are pure code in `VoiceDropCore`.

**Tech Stack:** Swift 6 / SwiftPM, AppKit, AVFoundation, SQLite3 (system), transcribe.cpp 0.6.0 (C ABI, MIT, Metal), Swift Testing. Build `make app`, test `swift test`.

**Spec:** `docs/superpowers/specs/2026-12-31-speech-engines-design.md` (everything outside "Step 1"). Step 1 (settings window) is done on branch `settings-window`; this plan builds on it.

## Parallelism

Task 1 first, alone, and it ends at a gate. After the gate, Tasks 2, 3, 4 and 5 touch disjoint files and can run in parallel (separate worktrees). Task 6 needs 1, 4 and 5. Task 7 needs all.

## Global Constraints

- No network for speech, ever. No download of models or libraries at runtime.
- Orca's files are only read, never written. Orca's database is never opened in place: copy `profile-state.db` (and `-wal` if present) to a temp directory, open the copy read-only, delete the copy afterwards. (Opening the original read-only fails in WAL mode when Orca has removed its `-wal`/`-shm` files; verified on this machine.)
- Orca's setting: table `profile_state_documents`, row `domain = 'settings'`, column `payload` is JSON; `voice.sttModel` (string, today `parakeet-tdt-0.6b-v3-int8`), `voice.modelsDir` (string, empty = default), `voice.dictationLanguage` (today `auto`). Database path: `~/Library/Application Support/orca/profiles/local-default/profile-state.db`.
- Models: `~/Library/Application Support/orca/speech-models/<folder>/*.gguf`. A model is a `.gguf` whose `general.architecture` is not `silero_vad`. GGUF keys read: `general.architecture`, `general.name`, `stt.variant`.
- Defaults key `speechEngine`: `apple` (default), `orca`, or `model:<folder name>`. Anything else reads as `apple`. A stored value that no longer resolves is kept, not rewritten.
- Library: transcribe.cpp 0.6.0, Metal lane, arm64 only; files `libtranscribe.dylib`, `libggml.dylib`, `libggml-base.dylib`, `libggml-cpu.dylib`, `libggml-metal.dylib`, plus licenses `LICENSE`, `LICENSE.ggml`, `LICENSE.miniz`, `LICENSE.silero_vad`, committed under `Vendor/transcribe-cpp/`. The app bundle carries them in `Contents/Frameworks/`; `make app` signs them and `codesign --verify --strict` must pass. `make app` never reads from Orca.app.
- Audio to the library: 16 kHz mono Float32.
- The model loads on first use, stays loaded, unloads after 15 minutes without a request. While it loads, audio is buffered and recognized afterwards.
- Load failure or a missing model: the drop continues with Apple from then on; a pill says so once per launch (German, short: `Modell nicht geladen – Apple`).
- The Speech Recognition permission is requested only when Apple is the engine in use; the microphone permission is unchanged.
- Language: the menu language is passed as a hint when the loaded model lists it in its capabilities, otherwise the model detects automatically.
- Pure logic goes in `VoiceDropCore` with tests; engines and UI are verified by hand. German user-facing short texts; never log transcripts.
- Untrusted downloads (the transcribe.cpp source) go into their own new empty temp directory, never into the repo; copy out only the header files you need.

## Review Focus

- A hostile or broken `.gguf` (truncated, giant string length, absurd entry count, not GGUF at all) gives nil, never a crash or a huge allocation (Task 2 tests).
- Orca's database missing, unreadable, no `settings` row, no `voice` key, `sttModel` not a string: nil, original untouched, temp copy removed (Task 3 tests).
- A stored engine whose model was deleted: Apple is used, the stored value stays, a notice is shown (Task 3 tests).
- Microphone formats other than 16 kHz mono (44.1/48 kHz stereo, AirPods at 16 kHz mono), zero-length buffers, and `append` after `cancel` or after `endAudio` do not crash and produce correct audio (Task 4 tests, Task 6 manual).
- Model file removed or corrupt at load time, engine switched while recording, and the idle-unload timer firing during an active request: the drop fails cleanly or falls back, nothing hangs (Task 6, Task 7 manual).

---

### Task 1: Vendor the library and run the spike (gate)

Why: the spec's biggest unknown is whether transcribe.cpp streams Parakeet German well enough through the C API. The library exports `transcribe_stream_begin/feed/finalize/get_text`, `transcribe_parakeet_stream_ext_init` and `transcribe_parakeet_buffered_stream_ext_init`, so streaming exists; quality and latency are unmeasured.

**Files:**
- Create: `Vendor/transcribe-cpp/lib/*.dylib`, `Vendor/transcribe-cpp/licenses/*`, `Vendor/transcribe-cpp/include/*.h`, `Vendor/transcribe-cpp/README.md` (source, version, how it was copied)
- Create: `Spikes/transcribe/` (own `Package.swift`, throwaway, not part of the root package)
- Create: `docs/superpowers/notes/2026-12-31-transcribe-spike.md`

**Interfaces:**
- Produces: the vendored files used by Tasks 5 and 6, and the findings note. The note must state, as decisions: which stream API is used (`parakeet_stream_ext`, buffered, or batch + VAD), the commit policy, how the model reports supported languages, the load time and memory use, and go / no-go.

- [ ] **Step 1: Copy the binaries and licenses**

Copy the five dylibs and four license files from `Orca.app/Contents/Resources/node_modules/@transcribe-cpp/darwin-arm64-metal/` into `Vendor/transcribe-cpp/`. Run `otool -L` on `libtranscribe.dylib`; its dependencies must resolve with `@loader_path` to siblings only. Write `Vendor/transcribe-cpp/README.md` naming version 0.6.0 and `header_hash bbf5386cbd965136` from `contract.json`.

- [ ] **Step 2: Get the matching C header**

In a fresh empty temp directory, fetch the transcribe.cpp source at the 0.6.0 tag (github.com/handy-computer/transcribe.cpp), copy only the public header(s) into `Vendor/transcribe-cpp/include/`, and confirm they match the dylib: compare `transcribe_abi_struct_size` results with the header's struct sizes at runtime in the spike. If the 0.6.0 tag or header cannot be found, stop and report.

- [ ] **Step 3: Write the spike**

A small command-line Swift program in `Spikes/transcribe/` that loads `~/Library/Application Support/orca/speech-models/parakeet-tdt-0.6b-v3-int8/*.gguf`, and with 16 kHz mono Float32 audio runs the streaming API (feed in 100 ms chunks, print committed and tentative text after each feed, finalize at the end). Two audio sources: a WAV file argument, and `--mic` using `AVAudioEngine`.

- [ ] **Step 4: Measure**

Make German test audio with the system voice: `say -v Anna -o /tmp/de.aiff "<three sentences with a number, a date and a proper name>"`, then `afconvert -f WAVE -d LEI16@16000 -c 1 /tmp/de.aiff /tmp/de.wav`. Report for the WAV: model load time, time to first partial, time from end of audio to final text, real-time factor, and the text against the original. Then speak the same sentences with `--mic` in a quiet room and with a pause in the middle: does the stream keep text across the pause, and does it cut at pauses by itself or need Silero VAD (`silero-vad-v6.2` is in Orca's folder)? Also run Apple's recognizer on the same WAV for comparison if that is quick.

- [ ] **Step 5: Write the findings note and commit**

Fill `docs/superpowers/notes/2026-12-31-transcribe-spike.md` as specified in Interfaces. Commit the Vendor files, the spike and the note.

```bash
git add Vendor Spikes docs/superpowers/notes
git commit -m "Vendor transcribe.cpp 0.6.0 and spike Parakeet streaming"
```

- [ ] **Step 6: Gate**

Stop. Report the note's go / no-go and numbers to the user. Do not start Tasks 5 to 7 without their answer. On no-go for streaming, the plan changes to the spec's fallback (text per phrase, Silero VAD cuts, batch `transcribe_run`) and Task 6 is rewritten first.

---

### Task 2: GGUF header reader and model discovery

**Files:**
- Create: `Sources/VoiceDropCore/ModelDiscovery.swift`
- Test: `Tests/VoiceDropCoreTests/ModelDiscoveryTests.swift`

**Interfaces:**
- Produces:
  - `public struct GGUFInfo: Equatable, Sendable { public let architecture: String; public let name: String?; public let variant: String? }`
  - `public enum GGUFHeader { public static func read(_ url: URL) -> GGUFInfo? }`: reads at most the first 8 MiB, little-endian GGUF (magic `GGUF`, version, tensor count, key-value count, then entries: key string, value type, value; types 0 to 12 as in the GGUF spec; strings and arrays are skipped by length); returns nil for anything malformed, truncated, or without `general.architecture`.
  - `public struct InstalledModel: Equatable, Sendable { public let folderName: String; public let displayName: String; public let fileURL: URL; public let variant: String? }` (`displayName` = `general.name`, else the folder name)
  - `public enum ModelDiscovery { public static func installed(in folder: URL) -> [InstalledModel] }`: one entry per subfolder with a readable `.gguf` whose architecture is not `silero_vad`; sorted by `displayName` with `localizedStandardCompare`; a missing folder gives `[]`.

- [ ] **Step 1: Write the failing tests**

Build fixture GGUF files in the test (a small `makeGGUF(entries:)` helper that writes the header bytes), in a temp directory. Tests: `readsArchitectureNameVariant`, `skipsArraysAndOtherTypesBeforeKeys` (an array of strings and a u64 entry before `general.architecture`), `truncatedFileIsNil`, `notGGUFIsNil`, `hugeStringLengthIsNilWithoutAllocating` (declared length 2^62), `absurdEntryCountIsNil`, `missingArchitectureIsNil`, `discoversSpeechModelsAndSkipsVAD` (folders: parakeet, silero_vad, empty, broken), `missingFolderIsEmpty`, `sortedByDisplayName`, `displayNameFallsBackToFolder`.

- [ ] **Step 2: Run, see them fail**

Run: `swift test --filter ModelDiscoveryTests`
Expected: build error, types not defined.

- [ ] **Step 3: Implement `GGUFHeader.read` and `ModelDiscovery.installed`**

Bounds-check every length against the bytes read and the 8 MiB cap before slicing; no allocation sized from file contents.

- [ ] **Step 4: Run, see them pass; commit**

Run: `swift test --filter ModelDiscoveryTests` then `swift test`
Expected: all pass.

```bash
git add Sources/VoiceDropCore/ModelDiscovery.swift Tests/VoiceDropCoreTests/ModelDiscoveryTests.swift
git commit -m "Core: read GGUF headers and find installed speech models"
```

---

### Task 3: Orca's voice setting and engine choice

**Files:**
- Create: `Sources/VoiceDropCore/OrcaVoiceSettings.swift`, `Sources/VoiceDropCore/EngineChoice.swift`
- Test: `Tests/VoiceDropCoreTests/OrcaVoiceSettingsTests.swift`, `Tests/VoiceDropCoreTests/EngineChoiceTests.swift`

**Interfaces:**
- Consumes: `InstalledModel` (Task 2).
- Produces:
  - `public struct OrcaVoiceSettings: Equatable, Sendable { public let sttModel: String; public let modelsDir: String?; public let dictationLanguage: String? }`
  - `public static func OrcaVoiceSettings.read(database: URL = OrcaVoiceSettings.defaultDatabase) -> OrcaVoiceSettings?`: copies the database (and `-wal` if present) to a temp directory, opens the copy read-only with SQLite3, selects `payload` from `profile_state_documents` where `domain = 'settings'`, parses `voice`; always deletes the copy; nil on any problem. `modelsDir` is nil when empty.
  - `public static var OrcaVoiceSettings.defaultDatabase: URL` and `public static func defaultModelsFolder(home: URL) -> URL` (`~/Library/Application Support/orca/speech-models`).
  - `public enum EngineChoice: Equatable, Sendable { case apple, orca, model(folder: String) }` with `static let defaultsKey = "speechEngine"`, `init(stored: String?)`, `var stored: String`.
  - `public enum ResolvedEngine: Equatable, Sendable { case apple, local(InstalledModel) }`
  - `public struct EngineResolution: Equatable, Sendable { public let engine: ResolvedEngine; public let notice: EngineNotice? }`, `public enum EngineNotice: Equatable, Sendable { case modelMissing(String), orcaSettingsUnreadable, orcaModelNotInstalled(String) }`
  - `public static func EngineChoice.resolve(_ choice: EngineChoice, installed: [InstalledModel], orca: OrcaVoiceSettings?) -> EngineResolution`

- [ ] **Step 1: Write the failing tests**

`OrcaVoiceSettingsTests` builds temp SQLite files with the real table layout (`profile_state_documents(domain, payload, domain_version, revision, updated_at, content_hash)`): `readsVoiceSettings`, `emptyModelsDirIsNil`, `missingFileIsNil`, `noSettingsRowIsNil`, `noVoiceKeyIsNil`, `sttModelNotAStringIsNil`, `garbageFileIsNil`, `originalIsNeverModified` (hash before and after; also works when the database is in WAL mode and the `-wal` file holds the latest data), `tempCopyIsRemoved`. `EngineChoiceTests`: `parsesStoredValues` (`apple`, `orca`, `model:abc`, `""`, `nil`, `model:` with empty folder, `junk` all read as expected, junk and empty as apple), `roundTrip`, `appleAlwaysApple`, `orcaResolvesToItsModel`, `orcaWithoutSettingsFallsBackToAppleWithNotice`, `orcaModelNotInstalledFallsBack`, `chosenModelMissingFallsBackAndKeepsNotice`, `chosenModelPresent`.

- [ ] **Step 2: Run, see them fail**

Run: `swift test --filter "OrcaVoiceSettingsTests|EngineChoiceTests"`
Expected: build error.

- [ ] **Step 3: Implement both files**

`import SQLite3` (system). Use `sqlite3_open_v2` with `SQLITE_OPEN_READONLY` on the copy; bind nothing from outside input into the SQL.

- [ ] **Step 4: Run, see them pass; commit**

Run: `swift test`
Expected: all pass.

```bash
git add Sources/VoiceDropCore Tests/VoiceDropCoreTests
git commit -m "Core: Orca voice setting from a copy of its database, engine choice"
```

---

### Task 4: Audio resampling

**Files:**
- Create: `Sources/VoiceDropCore/PCMResampler.swift`
- Test: `Tests/VoiceDropCoreTests/PCMResamplerTests.swift`

**Interfaces:**
- Produces: `public struct PCMResampler { public init(sourceRate: Double, channels: Int); public mutating func convert(interleaved samples: [Float]) -> [Float] }`: downmixes to mono by averaging channels and resamples to 16 000 Hz with linear interpolation, keeping the fractional position across calls so consecutive chunks join without gaps or clicks. Empty input gives empty output.

- [ ] **Step 1: Write the failing tests**

`sameRateMonoIsIdentity`, `stereoIsAveraged`, `downsamples48kTo16kLength` (48 000 samples in, 16 000 out within ±1), `chunkedEqualsWholeWithinOneSample` (feed in odd chunk sizes, compare with one call), `sineStaysASineAfter44100` (frequency preserved), `emptyInputIsEmpty`, `silenceStaysSilent`.

- [ ] **Step 2: Run, see them fail**

Run: `swift test --filter PCMResamplerTests`
Expected: build error.

- [ ] **Step 3: Implement `PCMResampler`**

- [ ] **Step 4: Run, see them pass; commit**

Run: `swift test`
Expected: all pass.

```bash
git add Sources/VoiceDropCore/PCMResampler.swift Tests/VoiceDropCoreTests/PCMResamplerTests.swift
git commit -m "Core: resample microphone audio to 16 kHz mono"
```

---

### Task 5: Engine interface and the Apple engine

**Files:**
- Create: `Sources/VoiceDrop/SpeechEngine.swift`, `Sources/VoiceDrop/AppleEngine.swift`
- Modify: `Sources/VoiceDrop/Recorder.swift`, `Sources/VoiceDrop/SpeechStream.swift`, `Sources/VoiceDrop/AppController.swift` (only to pass the engine in)

**Interfaces:**
- Produces:
  - `protocol SpeechRequest: AnyObject, Sendable { func append(_ buffer: AVAudioPCMBuffer); func endAudio(); func cancel() }`: `append` runs on the audio thread; `endAudio` and `cancel` are safe to call more than once and after each other.
  - `protocol SpeechEngine: Sendable { func makeRequest(language: SpeechLanguage, onResult: @escaping @Sendable (String?, Bool, Error?) -> Void) -> Result<SpeechRequest, Recorder.Problem> }`: `onResult(text, isFinal, error)` has the semantics of today's `Recorder.makeResultHandler` (partial text, final text, error); it may be called on any thread.
  - `final class AppleEngine: SpeechEngine`: today's behavior, including the permission checks and the on-device-only recognizer from `Recorder.onDeviceRecognizer`, the request flags (`requiresOnDeviceRecognition`, partials, punctuation, dictation hint).
  - `Recorder.engine` and `SpeechStream.engine`: `var engine: () -> SpeechEngine`, read once per recording or request, default `{ AppleEngine() }`.

- [ ] **Step 1: Behavior baseline**

Before changing anything, note by hand what works today (hold-to-talk sends, the panel streams text, an Esc discards, a language switch works) so Step 4 can compare.

- [ ] **Step 2: Define the protocols and `AppleEngine`**

`AppleEngine.makeRequest` builds an `SFSpeechAudioBufferRecognitionRequest` and task as `Recorder.start()` and `SpeechStream.newRequest()` do today, and wraps them in a `SpeechRequest` whose `append`, `endAudio` and `cancel` call the SFSpeech equivalents.

- [ ] **Step 3: Make `Recorder` and `SpeechStream` use the interface**

Replace their direct use of `SFSpeechAudioBufferRecognitionRequest`, `SFSpeechRecognitionTask` and `Recorder.onDeviceRecognizer` with `engine().makeRequest(...)`. `CurrentRequest` in `SpeechStream.swift` holds a `SpeechRequest` instead. A `.failure(Problem)` takes the same path as `onDeviceRecognizer`'s failure does today.

- [ ] **Step 4: Verify by hand and with the suite**

Run: `swift test` (all pass) and `make app`. Compare with Step 1: Quick Mode, Normal Mode streaming, Esc, language switch, and the permission messages behave as before.

- [ ] **Step 5: Commit**

```bash
git add Sources/VoiceDrop
git commit -m "Speech engine interface; Apple recognizer behind it"
```

---

### Task 6: Local model engine and bundling

**Files:**
- Create: `Sources/VoiceDrop/LocalModelEngine.swift`, plus the C module glue the spike settled on (module map or `dlopen` wrapper) under `Sources/` or `Vendor/`
- Modify: `Package.swift`, `Makefile`, `Resources/Info.plist` (only if the spike requires it)

**Interfaces:**
- Consumes: `SpeechEngine`, `SpeechRequest` (Task 5), `PCMResampler` (Task 4), `InstalledModel` (Task 2), the findings note (Task 1).
- Produces:
  - `final class LocalModelEngine: SpeechEngine { init(model: InstalledModel, unloadAfter: TimeInterval = 15 * 60) }`
  - `LocalModelEngine.onProblem: (@Sendable (String) -> Void)?`: called once per failure with a short German text (load failure, model file gone).
  - No public language API: the language hint is applied inside `makeRequest` from the loaded model's capabilities (hint when `language` is listed, else automatic detection).

- [ ] **Step 1: Bundle the library**

`make app` copies `Vendor/transcribe-cpp/lib/*.dylib` into `Contents/Frameworks/`, adds the rpath `@executable_path/../Frameworks` to the executable (`install_name_tool -add_rpath`), signs each dylib and then the bundle (`codesign --force --sign -`), and keeps `codesign --verify --strict` passing. Licenses go to `Contents/Resources/Licenses/`. `Package.swift` links or loads the library as the spike decided; `VoiceDropCore` stays free of it so `swift test` needs no dylibs. `swift build` for development must still work (give the debug binary an rpath to `Vendor/transcribe-cpp/lib`).

- [ ] **Step 2: Implement `LocalModelEngine`**

One shared model holder (serial queue) loads the `.gguf` on the first request, unloads after `unloadAfter` of no requests (never while a request is active), and reports a missing or unloadable file through `onProblem`. Each `makeRequest` opens a stream with the policy the findings note chose. `append` copies the buffer's Float samples, converts with `PCMResampler(sourceRate:channels:)` created from the first buffer's format, and hands them to the model queue; nothing blocks the audio thread. Text after each feed is committed + tentative text, delivered as `onResult(text, false, nil)`; `endAudio` finalizes and delivers `onResult(text, true, nil)` exactly once; `cancel` discards without a result; `append` after `endAudio` or `cancel` is ignored. While the model is still loading, audio is queued and fed after the load; if the load fails, queued audio is dropped, `onProblem` is called once, and the request ends with `onResult(nil, true, error)`.

- [ ] **Step 3: Verify by hand**

With `swift build` then `make app`: run the app, set `defaults write local.voicedrop speechEngine -string model:parakeet-tdt-0.6b-v3-int8`, and check:
  - hold-to-talk sends German text; the first use shows a delay, the second does not;
  - the Normal Mode panel streams text while speaking, keeps it across a pause, and an edit mid-recording starts a fresh request at the cursor;
  - rename the model folder while the app runs: the next drop still works or falls back, nothing hangs;
  - a 48 kHz or Bluetooth microphone (switch input in Settings) still recognizes.
Record memory use from Activity Monitor with the model loaded and after the idle unload (shorten `unloadAfter` temporarily to check it).

- [ ] **Step 4: Commit**

```bash
git add Package.swift Makefile Sources Resources
git commit -m "Local model engine on transcribe.cpp, bundled and signed"
```

---

### Task 7: Choice in the app, settings row, notices, README

**Files:**
- Modify: `Sources/VoiceDrop/AppController.swift`, `Sources/VoiceDrop/SettingsWindow.swift`, `README.md`

**Interfaces:**
- Consumes: `EngineChoice`, `EngineResolution`, `ModelDiscovery`, `OrcaVoiceSettings` (Tasks 2 and 3), `LocalModelEngine` (Task 6), `SettingsWindowController.Hooks` (Step 1 work).
- Produces:
  - `SettingsWindowController.Hooks.engineMenu: () -> NSMenu` and `engineNote: () -> String?`; a row "Spracherkennung" in the window with a pop-up built from `engineMenu` and the note (a German line such as `Gewähltes Modell nicht gefunden – Apple wird benutzt`) under it.
  - In `AppController`: `private func currentEngine() -> SpeechEngine` (resolves `EngineChoice(stored: defaults.string(forKey: EngineChoice.defaultsKey))` against `ModelDiscovery.installed(in:)` and `OrcaVoiceSettings.read()`; the folder is Orca's `modelsDir` when set, else the default) assigned to `recorder.engine` and the Normal Mode stream's engine.

- [ ] **Step 1: Build the engine menu**

Items in this order: `Apple (on-device)`; `Wie Orca: <display name>` only when Orca's setting is readable and its model is installed; one item per installed model (`displayName`). The checked item is the stored choice; a stored choice that does not resolve shows no check and the note says why. Choosing writes `speechEngine` (`apple`, `orca`, `model:<folder>`) and refreshes the window. Re-read models and Orca's setting each time the window opens, not at launch only.

- [ ] **Step 2: Resolve per use and fall back**

`currentEngine()` runs at the start of each recording or request. A model engine instance is reused while the same model stays chosen, so the loaded model stays loaded. When `LocalModelEngine.onProblem` fires, remember the failed model for this launch, use Apple for later drops, and show the pill `Modell nicht geladen – Apple` once per launch (use `dispatch(.failed(...))` only when the machine is idle, like the launch notice). Choosing the model again in the window clears the remembered failure.

- [ ] **Step 3: Permissions**

Launch requests the microphone only. The speech recognition prompt (`Recorder.requestMissingAccess`) is requested when the Apple engine is about to be used and the permission is not asked yet (so also after a fallback or a switch back to Apple). The settings window keeps both permission rows.

- [ ] **Step 4: README**

Add a section "Speech engines": the three choices, where models come from (Orca's folder, read only), that nothing is downloaded or sent anywhere, `defaults write local.voicedrop speechEngine -string apple|orca|model:<folder>`, the 15-minute unload, the fallback to Apple, and the licenses under `Contents/Resources/Licenses/`.

- [ ] **Step 5: Full verification**

Run `swift test` (all pass), `make app`, `codesign --verify --strict "build/Voice Drop.app"`. By hand: all three engine choices in both modes; "Wie Orca" follows a model switched in Orca's own setup (switch it in Orca, reopen the window); with Orca not running, "Wie Orca" still resolves (it reads files only) and Apple/model dictation works; delete or rename the chosen model's folder: Apple takes over with the note; quit the app and relaunch with the speech permission denied while a model engine is chosen: no speech prompt appears.

- [ ] **Step 6: Commit**

```bash
git add Sources README.md
git commit -m "Speech engine choice in settings, fallback notices, README"
```
