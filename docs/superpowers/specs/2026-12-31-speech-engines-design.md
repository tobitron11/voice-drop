# Voice Drop: Settings window, then speech engines (Apple + local models from Orca)

Status: approved in conversation 2026-12-31. Two steps, built in this order:

1. **Settings window** (replaces most of the menu, adds an Orca-status notice). Described in "Step 1" below.
2. **Speech engines** (everything else in this document). The engine choice lives in the settings window from the start.

## Intent

Voice Drop turns speech into text with Apple's on-device recognizer only. Tobias also dictates in Orca (Parakeet TDT 0.6B v3, picked in Orca's setup) and wants the same voice model everywhere: Orca, the Orca app's own dictation, and Voice Drop. A model installed in Orca should be usable in Voice Drop without a second download and without Voice Drop depending on Orca running. Apple stays available as a choice at all times.

The whole thing stays simple. It is a personal tool; being useful to other people is a possible later step, not a goal now.

## Goals

- Voice Drop lists every speech model that Orca has installed and lets the user pick one, next to "Apple".
- An option "like Orca" follows the model and language chosen in Orca's own setting.
- Both modes use the chosen engine: Quick Mode (hold) and the Normal Mode panel (tap).
- Still fully on-device. No network for speech.
- If a chosen model is gone or fails to load, drops still work (fallback to Apple, with a visible note).

## Non-goals

- Downloading, installing or deleting models. Orca does that.
- Other model folders (OpenWhispr, Handy, a custom folder), and local HTTP servers (`whisper-server`, OpenAI-compatible endpoints). Both were discussed and deliberately left out.
- Intel Macs, CUDA, GPU choice, custom vocabulary, translation, speaker features.
- Packaging for other users.

## Anti-goals

- Voice Drop breaking when Orca is updated, moved or not running.
- Failing silently when Orca isn't running.
- Surprising the user with a 740 MB model load or a silent engine switch.
- Audio leaving the Mac.

## Constraints and facts found

- Orca runs its dictation with **transcribe.cpp** (github.com/handy-computer/transcribe.cpp, MIT, C/C++ on ggml; Whisper, Parakeet, Moonshine, Voxtral and others; Metal on Apple Silicon). Orca ships version 0.6.0, Metal lane, header hash `bbf5386cbd965136`, as `libtranscribe.dylib` plus `libggml.dylib`, `libggml-base.dylib`, `libggml-cpu.dylib`, `libggml-metal.dylib` (about 10 MB) under `Orca.app/Contents/Resources/node_modules/@transcribe-cpp/darwin-arm64-metal/`. Licenses shipped with it: LICENSE, LICENSE.ggml, LICENSE.miniz, LICENSE.silero_vad.
- Installed models live in `~/Library/Application Support/orca/speech-models/<sttModel>/` with one `.gguf` file each (today `parakeet-tdt-0.6b-v3-int8/parakeet-tdt-0.6b-v3-Q8_0.gguf`, plus `silero-vad-v6.2/silero-vad-v6.2-F32.gguf`). GGUF headers carry `general.architecture` (`parakeet`, `silero_vad`), `general.name`, and for speech models `stt.variant`.
- Orca's current choice is stored in its profile database, `~/Library/Application Support/orca/profiles/local-default/profile-state.db`, as JSON under `voice`: `sttModel` (today `parakeet-tdt-0.6b-v3-int8`), `modelsDir` (empty = default folder above), `dictationLanguage` (`auto`), `enabled`. This schema is not public and may change.
- Orca feeds the model 16 kHz mono float PCM, cuts phrases at pauses with Silero VAD (30 s hard limit per chunk), and unloads the model after 15 minutes idle (`unloadModelAfterMinutes`).
- Voice Drop today: `Sources/VoiceDrop/SpeechStream.swift` (Normal Mode, streaming partial results via `SFSpeechRecognizer`) and `Recorder.swift` (Quick Mode, same recognizer). Pure logic lives in `VoiceDropCore` and is unit-tested. The app is built by `make app` (SwiftPM, ad-hoc codesign), target macOS 14+. The language menu offers Deutsch and English.

## Step 1: Settings window and Orca status

Why: the menu-bar menu is crowded, and the new engine list would make it worse. Orca plugins were considered as the settings home and rejected for now: a plugin cannot reach Voice Drop (no process control, no file writes), so settings would need a clumsy bridge; the plugin can come later as a read-only status view.

- A normal window "Voice Drop Settings" with: hotkey, send-to destination (same picker as today), microphone, language, permissions, and (step 2) speech engine. Every control writes the same `defaults` keys as the menu does today, so existing stored settings keep working and `defaults write` still works.
- The menu shrinks to: a status line, "Settings…", Quit. The destination submenu can stay as a quick switch (my call: it is the one thing changed often).
- A setting **"Show menu bar icon"** (default on). When off, the app runs without a status item and has no Dock icon. Opening the app again (Spotlight, double-click) shows the settings window. This is the macOS norm for background apps.
- **Orca not running notice (required):** Voice Drop checks Orca by asking its CLI (`orca status`, 5 s timeout, off the main thread) and tells the user plainly, in all of these places:
  - a banner at the top of the settings window: "Orca läuft nicht" (CLI present but runtime unreachable) or "Orca nicht gefunden" (CLI path missing), with a "Neu prüfen" button;
  - the first line of the menu, same text;
  - a warning variant of the menu-bar icon while Orca is unreachable (only when the icon is shown);
  - the existing pill on a drop (`✗ Orca läuft nicht`), which stays;
  - when the app starts with Orca unreachable and the icon hidden, a single pill on launch ("Orca läuft nicht"), so the hidden mode never fails silently.
  The check runs at launch, whenever the window or menu opens, and when a drop fails; no polling in the background. Dictation itself (Apple or a local model) keeps working without Orca; only sending needs it. The stored destination is kept as it is, as today.
- Tests: pure logic for "Orca status" classification (missing, not running, running) and for what each surface shows, in `VoiceDropCore`; the window itself is checked by hand.

## Approaches considered

How to run the local models:

1. **Bundle our own copy of the transcribe.cpp libraries in Voice Drop.app (chosen, my call; confirm).** Independent of Orca's install location and version. Costs about 10 MB in the app and needs the license files shipped. MIT allows it.
2. Load the dylibs from Orca.app at runtime. Smallest, but breaks when Orca moves or updates them, and ties Voice Drop to Orca being installed. Rejected: goes against "no hooking into Orca".
3. Copy the libraries out of Orca on first start. Middle ground with extra logic and the same version-drift problem. Rejected as not simple.
4. Rebuild a Parakeet runtime ourselves. Rejected: much work, no benefit over 1.

Where models come from: only Orca's folder (chosen, "no frills"). A configurable folder list was considered and dropped for now. The discovery code takes the folder as a parameter, so adding folders later is a small change.

## Design

### Engine choice

One new setting, `speechEngine` (defaults key), values:

- `apple` (default; unchanged behavior).
- `orca`: follow Orca. Resolves at use time to the model named in Orca's `voice.sttModel`. If Orca's setting can't be read, or its model is not installed, behave as `apple` and say so in the menu.
- `model:<folder name>`: a specific model folder from Orca's `speech-models/`, e.g. `model:parakeet-tdt-0.6b-v3-int8`.

The default stays `apple` so nothing loads a big model until the user picks one. (My call.)

### Where the choice lives

A "Speech engine" control in the settings window from Step 1 (a popup list, rebuilt each time the window opens), in this order:

- `Apple (on-device)`
- `Like Orca: <model name>` only when Orca's setting is readable and its model is installed
- one entry per installed speech model (folders under `speech-models/` with a `.gguf` whose architecture is not `silero_vad`), labeled with `general.name` from the header, falling back to the folder name

A check mark shows the current choice. If the stored choice no longer resolves, the submenu title says "Apple (chosen model not found)" and drops use Apple. The stored value is kept, so the model works again when it returns. With one or zero installed models the submenu still shows Apple and whatever exists.

The existing Language menu stays and applies to both engine kinds: Apple gets the locale, local models get a language hint if the model supports that language, otherwise automatic detection. "Like Orca" uses the menu language, not Orca's `dictationLanguage`, to keep one language setting in Voice Drop. (My call.)

### Code structure

- `VoiceDropCore` (pure, unit-tested):
  - `ModelDiscovery`: scans a folder, reads GGUF header keys (`general.architecture`, `general.name`, `stt.variant`), returns `[InstalledModel]`, skips non-speech models (`silero_vad`) and broken files.
  - `OrcaVoiceSettings`: reads `voice` JSON from Orca's database read-only, returns `sttModel`/`modelsDir` or nil. Read-only, no writes, no locking beyond SQLite read mode. All failures return nil.
  - `EngineChoice`: parses `speechEngine`, resolves against installed models and Orca settings into `Resolution { engine, notice }`, like `DestinationChoice` does for destinations.
- `VoiceDrop` target:
  - A small engine interface that both modes use: start with language and microphone device; emit partial and final text per request id and a level for the meter; stop (final result); cancel; restart request after the user edited the text. This is the surface `SpeechStream` already has.
  - `AppleEngine`: today's code moved behind the interface, behavior unchanged.
  - `LocalModelEngine`: loads the `.gguf`, feeds 16 kHz mono float PCM from the existing audio tap, uses the library's streaming (committed and tentative text) to produce partial and final results. Quick Mode gets a final text on release with the existing 3 s wait.
  - Bundled libraries copied into the app bundle by `make app`, loaded from the bundle only. `codesign` covers them. License files go into `Resources/`.

### Behavior details

- Loading: on first use, not at startup. First use shows a short "Lädt Modell…" state in the pill or panel. The model stays loaded and is released after 15 minutes without use, as Orca does. (My call.)
- Pause cutting: Orca uses Silero VAD to cut at pauses. Voice Drop uses the library's own streaming; whether the VAD model is needed for good results is left to the builder (the VAD file is in the same folder if needed).
- Errors are short German lines like the rest of the app: model missing → drop continues with Apple and the pill says so once; load failure → same.
- The microphone choice and permissions stay as they are. Speech Recognition permission is only needed for Apple.
- Privacy: no network access for speech. The README gets a short section.

### Testing

- Unit tests in `VoiceDropCoreTests`: `ModelDiscovery` against small fixture GGUF headers (speech model, VAD, broken file, empty folder), `OrcaVoiceSettings` against a fixture SQLite file (valid, missing key, unreadable, other schema), `EngineChoice` resolution (all stored values × installed/not installed × Orca readable/not).
- Manual check with the real Orca folder: pick the model, dictate in both modes, kill the model folder, confirm fallback and note.

## Calls made after the builder check (mine, please check)

- **Getting the library:** commit the five dylibs, the license files and the matching C header into the repo under `Vendor/transcribe-cpp/` (about 10 MB, pinned to 0.6.0). `make app` copies from there, never from Orca.app. The dylibs are taken once from Orca's install, and the header from the transcribe.cpp 0.6.0 source, checked against `header_hash bbf5386cbd965136`. This is reproducible and works on a Mac without Orca. Cost: binaries in git.
- **First step is a spike, before any UI:** load Orca's Parakeet model through the C API from a small Swift test, stream real German speech from the microphone, and measure latency and quality. The README documents streaming (`createSession`, `stream`, committed and tentative text), but that streaming works for Parakeet TDT is not yet verified.
- **If live partials are weak or missing:** text arrives per phrase, cut at pauses (Silero VAD from the same Orca folder), like Orca's own dictation. The panel inserts each finished phrase as it completes. Quick Mode is unaffected (final text on release). Apple-for-partials plus local-for-final is not built.
- **While a model loads:** audio is buffered and transcribed once the load finishes. If the load fails, the buffered audio is dropped, the drop continues with Apple from then on, and the pill says so once per launch.
- **Language support:** the library reports the languages a loaded model supports (`capabilities.languages`). The menu language is passed as a hint when it is in that list, else the model detects automatically.
- **Permissions:** the Speech Recognition prompt is requested only when the Apple engine is used (at the moment it is first needed, including after a fallback or a switch back to Apple). The microphone prompt is unchanged.

## Left to the builder

- Exact C API binding (header from transcribe.cpp 0.6.0, matching the shipped `header_hash`) and how to link or `dlopen` it from SwiftPM.
- Whether Silero VAD is needed for streaming quality.
- Thread and queue structure around the audio tap and the engine.
- Exact wording of menu strings and notices.

## Risks

- Orca's database schema changes: handled by returning nil, so "like Orca" disappears and manual choice still works.
- transcribe.cpp ABI changes: avoided by bundling our own pinned copy.
- Parakeet streaming latency or accuracy for German on this Mac is untested; the first build should measure it before the UI is polished.
