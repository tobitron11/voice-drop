# transcribe.cpp spike: Parakeet TDT 0.6B v3 in Voice Drop

Date: 2026-12-31. Machine: Apple M4 Pro, macOS 26. Library: transcribe.cpp 0.6.0 (the build Orca ships, Metal lane). The header from the 0.6.0 tag matches the dylib: `transcribe.abihash` and `contract.json` both say `bbf5386cbd965136`.
Model: Orca's `parakeet-tdt-0.6b-v3-Q8_0.gguf` (740 MB) and `silero-vad-v6.2-F32.gguf`.
Code: `Spikes/transcribe/` (throwaway). Run: `swift build` there, then `SPIKE_VAD=<silero.gguf> SPIKE_LIVE=1 .build/debug/spike <model.gguf> <wav> plain`.

## Verdict

**Go, with phrase mode. No true streaming.** Parakeet TDT 0.6B v3 is an offline model. `transcribe_stream_begin` returns `not implemented` for every stream option (plain, stable prefix, Parakeet stream, Parakeet buffered), `capabilities.supportsStreaming` is false, and the model doc says "Not a streaming model". This is the fallback the design spec named: text per phrase, cut at pauses with Silero VAD, each phrase decoded offline. It is also how Orca itself does it.

## Numbers

| What | Result |
|---|---|
| Model load | 80 to 220 ms (memory-mapped). The very first run on a Mac compiled Metal shaders once: about 3.1 s extra; later runs did not. |
| Memory | peak footprint 292 MB, resident 280 MB for the whole run (weights are mapped, 705 MiB mapped) |
| Decode speed, phrases of 1 to 7 s | 28 to 120 ms each (RTF 0.015 to 0.15; most under 40 ms) |
| Decode speed, whole clips | 11 s in 548 ms (first decode includes warm-up), 29 s in 308 ms, 16 s in 150 ms (RTF about 0.01) |
| Languages | 25, including `de` and `en` (`capabilities.languages`) |
| Native sample rate | 16 000 Hz |

## Quality (German)

- `fleurs-de.wav` (11 s): correct, with punctuation and capitalization.
- `german.wav` (29 s, a list of beach items with pauses): correct and punctuated, one phrase per list item.
- Synthetic speech (`say -v Anna`, date, time, amount, names): "Am 31. Dezember um 14.30 Uhr", "1249 Euro" came out as written numbers (inverse text normalization works). Proper names were wrong: "Plewka" became "Plevka", "Müller" became "Möhler", "Agentforce" became "Agendforce-Agenten". Custom vocabulary was not tested.
- Not done: comparison with Apple's recognizer on the same audio, and a live microphone test (needs a microphone permission prompt for the spike binary). Do both by hand with the real app before deciding which engine is better for daily use.

## Live phrase mode (what the app would do)

Streaming VAD (`vad.streamFeed`, 100 ms chunks) with Orca's thresholds: speech starts at p >= 0.5, a phrase ends after 0.6 s below p 0.35, at least 8 speech frames, 0.4 s preroll. On `german.wav` it found 11 phrases, 10 decoded correctly. Text for a phrase is ready about 0.6 s (the pause) plus the decode time (30 to 120 ms) after the last word. One short phrase ("Das Meer.") decoded empty in the live run although the offline VAD found it: the live state machine needs a look (preroll or restart after a quick next phrase).

## Consequences for the plan

- Task 6 (`LocalModelEngine`) becomes phrase mode: VAD cuts, `Session.run` per phrase, one `onResult(text, false, nil)` per finished phrase (the panel appends it), `endAudio` flushes the open phrase and delivers the final result. Quick Mode: text is complete about 0.1 to 0.2 s after release (decode of the last phrase).
- Use the **official Swift binding** (`bindings/swift/Sources/TranscribeCpp`, MIT) instead of a hand-written C binding. Vendor its sources and the flattened headers with a `CTranscribe` module map (done in `Vendor/transcribe-cpp/include/`).
- Silero VAD from the same Orca folder is required for phrase mode; models are loaded as a pair. If the VAD file is missing, fall back to cutting by the 30 s limit only, or to Apple (decide in the plan).
- The library allows one compute at a time per model (the Swift binding returns `.busy` otherwise): serialize all `run` calls on one queue.
- Streaming-capable models (Voxtral realtime, Nemotron streaming, Moonshine streaming, Parakeet unified) exist; they could give live words later but are not what Orca has installed.

## Follow-up: the lost phrase (found while building the engine)

The empty "Das Meer." phrase was not a state-machine bug. The phrase range was right, but with Orca's 0.4 s preroll the model got the end of the previous word or a breath in front of a one-word phrase and returned nothing (or "Mm-hmm."). Trimming 0.2 s from the start gave "Das Meer.". Preroll values on three German test files: 0.4 s loses a phrase, 0.25 s keeps everything, 0.15 s and 0.1 s clip word starts ("Das Eis." lost). Voice Drop uses 0.25 s. The end-to-end harness is `Spikes/engine-check` (runs the app's real `LocalModelEngine.swift` on a WAV, fed like a 48 kHz stereo microphone; cold first request 2.9 s after end of audio including model load, warm 0.1 to 0.6 s for 29 s of audio fed at once).
