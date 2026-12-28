# Aspect spec — `cloud-stt-seam`

**Parent PRD:** `docs/planning/byok-cloud-stt/prd.md` · **Modules:** `VoccaCore` (seam/
catalog/events), `VoccaASR` (transport boundary/adapter folder), `VoccaBootstrap`
(composition hook) · **Depends on:** nothing · **Milestone:** M1.

## Problem slice

There is no cloud STT vocabulary in the repo. `ASREngine` is the local engine seam
(`transcribe`/`stream` over `AudioBuffer`); a cloud session is lifecycle-driven (open a
socket, send chunks while recording, finish on key-up, cancel on Escape) and must never be
constructed in the default configuration. Adding a raw WebSocket somewhere would also break
the repo's H8 confinement (`URLSession` is named in exactly two reviewed files:
`VoccaASR/Models/DefaultModelTransport.swift` and `VoccaText/LLM/DefaultLLMTransport.swift`).

This aspect creates the provider-agnostic seam, the curated catalog vocabulary, the scripted
transport test surface and the one real WebSocket transport boundary, without any provider
protocol logic or UI.

## In-scope requirements

1. **Foundation-free seam in `VoccaCore`** (module boundary preserved; `VoccaUI` can import it,
   `VoccaCore` imports no Foundation/Dispatch/Darwin):
   - provider descriptor/catalog: provider id, display name, fixed model id, list rate +
     checked date (string data for copy), egress endpoint description, adapter factory hook;
   - session protocol/interface: start with a credential (opaque string injected from the
     Keychain seam; never persisted/logged), send audio chunk (`AudioBuffer` 16 kHz mono float
     or already-converted PCM16 type with explicit byte order), finish (flush final), cancel;
   - event/result vocabulary: replaceable cumulative partial (`String`), final transcript
     (`String`), typed failure categories at minimum `missingKey`/`unauthorized`/`network`/
     `timeout`/`provider`/`cancelled` (final taxonomy in tech plan). Partial vs final semantics
     normalized to cumulative text (providers differ; adapters own their mapping).
   - provider catalog factory: the two curated providers (Deepgram `nova-3`, AssemblyAI
     `stt-3.7-realtime` model id as documented), fixed models (no editable model id).
2. **Transport seam** for tests and the real boundary: an injectable WebSocket-like transport
   interface (connect with URL/headers/query, send text/binary, receive messages/close, cancel/
   close with code) so provider adapters are pure request/response mapping over a scripted
   transport; no real network in CI.
3. **One real transport file** (e.g. `Sources/VoccaASR/Cloud/DefaultRealtimeSTTTransport.swift`)
   using `URLSessionWebSocketTask` (or equivalent WebSocket API), added to the H8 URLSession
   permit list in `ModelDownloaderSeamTests` as a reviewed amendment (2 → 3 files), with the
   architecture doc (`ARCHITECTURE.md:16`) updated and a planted-violation guard row. The file
   names no key material/persistence; it receives URL + headers + frames only.
4. **Default isolation**: composition root constructs no cloud provider/transport/key read in
   the default config; a probe/test asserts the default cannot reach the cloud path; the
   zero-network interposer test stays green. Real transport is only reachable behind the
   enabled+configured cloud wiring (M4).
5. **Audio conversion helper**: canonical 16 kHz mono float `AudioBuffer` → mono little-endian
   PCM16 at 16 kHz, chunked to ~80–100 ms boundaries (module-appropriate location; unit tested
   for byte order/alignment/empty input/odd sample counts). No resampling needed for the two
   chosen providers (verify in M2 that both accept 16 kHz).
6. **Keychain credential seam**: opaque credential read via a protocol injected into the
   cloud session; the real Credential store implementation is wired in M3 (the seam exists
   here so M1 compiles without Security framework names in `VoccaCore`).

## Out of scope

- Deepgram/AssemblyAI wire protocols and messages (`cloud-providers-deepgram-assemblyai`).
- Settings UI, Keychain implementation, egress badge (`cloud-settings-keychain`).
- Dictation wiring/live bubble (`cloud-dictation-wiring` + `live-partials`).
- Other providers, custom endpoints, model listing.

## Acceptance criteria (written first — RED)

- `A1` — `VoccaCore` cloud seam types exist, are Foundation-free (module boundary lint
  green), and carry the provider catalog with both providers + fixed model ids + rate copy.
- `A2` — Contract tests over a scripted transport prove session lifecycle: start → send
  chunks → finish → final; partial snapshots delivered; cancel stops delivery; typed errors.
- `A3` — Audio conversion tests: known float buffer converts to exact expected little-endian
  PCM16 bytes; empty/odd sizes behave; chunk split honors 80–100 ms boundaries.
- `A4` — H8 lint updated to exactly three permitted URLSession files with the new file and
  the planted-violation counterfactual still failing when a `URLSession` is planted elsewhere;
  `ARCHITECTURE.md` updated; no `URLSession`/network symbol in `VoccaCore` or provider-facing
  files.
- `A5` — Default composition probe/zero-network tests green and prove the cloud transport is
  never constructed in the default configuration.
- `A6` — Missing/empty credential returns a typed `missingKey`-class result without opening a
  transport; test floor raised.

## Dependencies / sequencing

- M1 is the first aspect of the unit; M2 adapters and M3 settings build on its seam/catalog.
- Coordinate the URLSession permit amendment with M2's transport usage; no real provider
  network calls in any test.

## Open questions (decide in tech plan)

- Exact Swift shape: an async `CloudSTTSession` actor/class vs `AsyncThrowingStream` events,
  and whether partial events are cumulative snapshots (chosen direction) or deltas normalized
  by the seam.
- Where the provider adapters live (`Sources/VoccaASR/Cloud/...`) given `VoccaASR` currently
  depends on `VoccaCore`, FluidAudio and WhisperCpp; whether a new module is warranted or
  `VoccaASR` is the right home.
- Whether credential/keychain access is read once per session at start (direction) vs cached
  at enable time; avoid storing keys in memory longer than needed.
- Whether the real transport should also cancel/close on `Task` cancellation without waiting
  for provider ack (it should; verify exact `URLSessionWebSocketTask.cancel(with:reason:)`
  semantics in the tech plan).
