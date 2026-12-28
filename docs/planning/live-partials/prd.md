# PRD: live-partials

> **Unit:** local live streaming transcript while recording (`live-partials`) · **Owner:** aliz ·
> **Date:** 2026-12-27 · **Status:** planning — no code until approved.
> **Source:** founder planning session 2026-12-27 (decisions recorded below) + the external
> research pass (`reports/Streaming ASR models for Vocca.md`,
> `research_notes/Streaming ASR models for Vocca/`).
> **Authority:** `docs/technical/CAPABILITY_ROADMAP.md` C7 (widget-only streaming partials),
> `docs/technical/ARCHITECTURE.md` §6/§16, `docs/product/PRODUCT_SPEC.md`,
> `docs/planning/speculative-asr/` (feed, adapters, equivalence measurement).

---

## Founder amendment (2026-12-28)

The founder clarified that live words must appear **in the focused input field while the user
is talking**, not only in a bubble beneath the pill. Direct input streaming is now the primary
surface: `LiveTextStreamingSession` (VoccaCore) tracks the provisional text streamed into the
key-down target through `LiveTextOutput` (shipped: `KeystrokeLiveTextOutput` in VoccaInject —
synthesized keystrokes + backspaces on the main actor), revises it in place on each partial,
reconciles it with the final cleaned text (`LiveTextEdit.plan`), and clears it on cancel/failure/
empty/toggle-off. **Second founder amendment (2026-12-28):** the bubble is hidden again so the floating
recording widget keeps its compact original style; live words appear in the focused input only.
For word-level cadence, when the optional Nemotron Streaming model is installed, the Parakeet
v3 factory wraps it in `PreviewStreamingEngine`: Nemotron supplies the fast partial stream into
the input while Parakeet produces the final transcript through batch `transcribe` (batch
accuracy, Parakeet attribution). Without Nemotron installed, Parakeet's tuned 4 s sliding
window remains the partial and final source. Secure Input and missing targets are refused
before any keystroke is posted. Onboarding TRY IT keeps its sink/injector path (no direct input
streaming).

---

## Problem Statement

Today a person talking to Vocca sees only the waveform, elapsed timer and hints while
recording — never the words. The streaming seam exists but nothing consumes it live:

- `SpeculativeFeed` drains the ring every 50 ms during a session and yields chunks into an
  `AsyncStream`, but the stream is only consumed at key-up, in
  `DictationPipeline.routeStreaming(chunks:target:sessionID:)` from
  `AppBootstrap.deliver(.ended(.completed))`. During recording the chunks simply buffer.
- Both engines implement `ASREngine.stream(_:)` (`ParakeetEngine` via FluidAudio's
  `SlidingWindowAsrManager`; `WhisperCppEngine` via repeated full decode), but they only
  start consuming at `.ended`, so any partials arrive in a post-stop burst.
- `WidgetStateReducer.partialText` and `WidgetStateStore.presentPartial(_:)` exist, but no
  view reads `partialText` (`WidgetView` renders waveform/timer/transcribing only). Partials
  are stored and never shown.
- The current Parakeet streaming adapter is an offline encoder in a sliding window
  (`SlidingWindowAsrManager`, SDK defaults: 11 s chunk + 2 s context), so its first partial is
  ~13 s away — invisible for typical dictation.

**What happens if we don't build this:** the product's dictation surface feels slower and less
alive than Wispr Flow even when its final text is good; the C7 mechanism remains a
never-observed seam; and the promised "watch words stream while you talk" scenario in
`docs/planning/speculative-asr/prd.md` remains unfulfilled. Partial text is display-only by
design — only the final transcript is ever injected into the focused field.

## Founder decisions (2026-12-27)

| # | Question | Decision |
|---|----------|----------|
| D1 | First-release scope | **Local live words first**; BYOK cloud streaming is a separate later unit (`byok-cloud-stt`). |
| D2 | Where live words appear | **Transcript bubble under the pill** — reuse the reply-bubble pattern; pill stays compact. |
| D3 | Local engine | **Parakeet-first**; benchmark native-streaming candidates (Nemotron Speech Streaming EN 0.6B / Parakeet Unified EN 0.6B via FluidAudio) and swap the default only if the fixture gate passes. |
| D4 | Language scope | **English live first**; the 25-language Parakeet TDT v3 stays available for batch, no multilingual live in this unit. |
| D5 | Rollout switch | **On by default + a Settings → Speech toggle** to disable. |
| D6 | Bubble lifecycle | **Hidden until the first partial; muted provisional text; keep the last partial until the final is delivered; collapse immediately on Escape/cancel.** |
| D7 | Non-streaming engines | **No live words during recording** (Whisper tiers / batch engines keep today's post-stop behavior). |
| D8 | Swap gate | New model must match/beat current Parakeet v3 WER on our fixture suite and emit partials within **~500 ms**; otherwise it ships as an opt-in tier and the default stays Parakeet v3 with sliding-window tuning. |
| D9 | Docs shape | **Formal unit under `docs/planning/live-partials/`** (this PRD + aspect specs); no code until approved. |

---

## Goals & Success Metrics

- **G1 — The words stream while you talk.** For a streaming-capable local engine, partial
  transcripts reach the widget store during `.recording` (not at key-up), and the bubble
  renders them live. The `no injection before final` guard stays green for every session.
- **G2 — The engine choice is measured, not assumed.** The evaluation milestone records WER,
  final-vs-batch parity, first-partial latency and partial revision behaviour for the
  shortlisted models on our fixtures; the default swap is conditional on D8's gate.
- **G3 — The surface is honest.** Partials are visually provisional (muted), bounded,
  never injected, never persisted beyond the display state, and vanish on cancel/delivery.
- **G4 — Defaults and invariants hold.** Zero-network probe green; default engine unchanged
  until the gate passes; all existing dictation digests/assertions accounted for; the
  `WidgetAction` closed set and reducer invariant pins updated deliberately; test floor raised.
- **G5 — Nothing else regresses.** Existing capture, cancel, captureUnavailable, empty-skip,
  cleanup, ladder, failsafe, audit and ledger behaviours remain on the same decision table.

**Not claimed by this unit:** any latency/WER improvement from a new model until the evaluation
numbers are recorded; any multilingual live partials; live partial words on Whisper; live
insertion into the target app (permanently out of scope — partials are widget-only).

---

## Milestones / aspects

| Milestone | Aspect spec | Modules | Depends on | Exit gate |
|---|---|---|---|---|
| **M1 — evaluate streaming engine** | `streaming-engine-evaluation/spec.md` | `VoccaASR`, tests/harness | — (can run in parallel with M2) | Recorded report: WER vs Parakeet v3 on fixtures, final-vs-batch parity, first-partial latency, revision rate, footprint; explicit pass/fail against D8 |
| **M2 — consume the feed live** | `live-stream-pipeline/spec.md` | `VoccaCore`, `VoccaBootstrap` | — | A live route task consumes `feed.chunks` from session start; partials reach the sink during recording; final routes through the existing decision table; every terminal cleans up; fake-feed acceptance + probe |
| **M3 — render the live bubble + setting** | `live-transcript-bubble/spec.md` | `VoccaUI`, `VoccaCore`, `VoccaBootstrap` | M2 (a real partial source) | Muted provisional bubble under the pill, hidden until first partial, lifecycle per D6; Speech toggle (D5); copy pins; `PRODUCT_SPEC.md` updated; SMOKE step written |
| **M4 — adopt the streaming engine** | `streaming-engine-adoption/spec.md` | `VoccaCore`, `VoccaASR`, `VoccaBootstrap`, `VoccaUI`, resources/docs | M1 (gate result) | If gate passes: chosen streaming model becomes the English default via manifest/download/adapter, old tiers remain selectable; if gate fails: new model is an opt-in tier and the current Parakeet window is tuned and measured |

M1 and M2/M3 are independent and may run in parallel; M4 consumes M1's verdict. No aspect
implements the BYOK cloud unit — that lives in `docs/planning/byok-cloud-stt/`.

---

## Requirements

### Must-have

- **R1 — Live consumption (M2).** The engine stream is consumed while recording (started at
  the session's opening/recording boundary, fed by `SpeculativeFeed`), not only at `.ended`.
  Partials flow to `PartialTranscriptSink` as the engine produces them; the final transcript at
  key-up takes the existing `routeFinal` path (cleanup → ladder → failsafe → audit → record).
- **R2 — Feed/session ownership (M2).** One consumer per session; `SpeculativeFeed`'s one-shot
  and per-session reset discipline holds; all terminals cancel/terminate both feed and route
  task synchronously in `deliver` (never an orphan task); a cancelled session never transcribes
  an empty buffer into `.emptySkip` and keeps `.aborted` semantics.
- **R3 — Provisional display only (M2/M3).** Partials never reach `TextInjector`; the
  zero-injection-before-final acceptance remains, now exercised during a live session with the
  stream consumer running. Partials stay bounded (`WidgetTiming.maxPartialCharacters`).
- **R4 — Live bubble (M3).** Under the pill in `RECORDING` and `TRANSCRIBING`; hidden until
  `partialText != nil`; muted/secondary provisional styling; reply-bubble chrome, 420 pt max
  width, scrollable, selectable; panel refits (`fittingSize`); VoiceOver exposes the transcript
  or its state; no focus stealing.
- **R5 — Bubble lifecycle (M3).** Last partial stays through `TRANSCRIBING`; clears when the
  final is delivered and on adoption into any non-dictation state; Escape/cancel collapses
  immediately with the pill; no partial survives into `DELIVERED`/`IDLE`/`CONVERSING`.
- **R6 — Speech toggle (M3).** A persisted setting in `Settings → Speech` ("Show live words
  while recording") default **on**; off hides live partials for the next/current session per
  the settings live-controls precedent; non-streaming engines show no live words regardless
  (D7); the toggle has no effect on final transcription/injection.
- **R7 — Evaluation gate (M1).** The harness compares candidate streaming models against the
  current Parakeet TDT v3 batch final on the fixture suite (WER + exact-text parity), measures
  first-partial latency and revision rate, and records results; M4's default swap is blocked
  unless D8's gate passes. CI never gates on real hardware numbers; records only (house rule).
- **R8 — Engine adoption / fallback (M4).** Gate pass → new streaming-capable engine is the
  English default (new `EngineTier`/`EngineCandidate`, manifest, download, resolver wiring,
  attribution name, picker row) and old engines stay selectable; gate fail → the new model is
  an opt-in tier and the current Parakeet sliding window is tuned (shorter windows measured
  against WER) so default users still get useful partials.
- **R9 — Product docs & probes (M2–M4).** `PRODUCT_SPEC.md` gains the streaming-partials
  contract (new — the `speculative-asr` record found none); `ARCHITECTURE.md` reflects the
  live route; `SMOKE_CHECKLIST.md` gains the first real live-partial observation step;
  probe(s) cover the live path with scripted audio and no real model; G5 pins re-anchored only
  where a deliberate change requires it.

### Should-have

- **S1 — Partial cadence tuning.** Local streaming updates feel smooth (target cadence guided
  by the evaluation; not a CI-gated number).
- **S2 — Settings copy explains the provisional nature** and that only the final is typed.
- **S3 — Copy affordance** (`⌘C`/click) on the live bubble follows the reply-bubble precedent
  if it comes for free with the shared bubble chrome.

### Nice-to-have (explicitly deferred)

- **N1 — Multilingual live streaming** (candidate: Nemotron 3.5 ASR Streaming 0.6B, 32
  locales; a separate unit after English proves out).
- **N2 — Whisper live partials** (throttled re-decode; O(n²) cost; D7 keeps it post-stop).
- **N3 — Other streaming models** (Voxtral Realtime 4B requires MLX/GPU and ~4.6 GB; Moonshine
  v2 is MIT/light but lower accuracy — candidates for a later opt-in tier, not this unit).
- **N4 — Cloud BYOK** (`docs/planning/byok-cloud-stt/`).

---

## User Personas & Scenarios

- **The daily dictator (English, Parakeet-class engine).** Presses ⌥Space, says a sentence;
  the pill shows the waveform/timer and a bubble appears beneath it as the first words arrive
  (muted, scrolling, up to the bound). Releases; the last partial stays while "Transcribing…"
  shows, then the final text is cleaned and typed into the focused field and the bubble
  collapses with the delivered confirmation.
- **The hold-to-talk user.** Same surface; key-up triggers the final; no partial is ever
  pasted into the field.
- **The canceller.** Presses Escape mid-sentence: the bubble and pill collapse immediately;
  nothing is typed; the record closes `.aborted`.
- **The Whisper user.** Selects a Whisper tier: no live words during recording (D7); the
  existing post-stop behavior is byte-identical.
- **The privacy-literal user.** Turns the Speech toggle off: no live words render; final
  dictation is unchanged; zero network still asserted.

---

## Technical Considerations

- **Live path shape.** Keep one session's stream consumer per session: start consuming at
  `.opening`/recording start so chunks flow through the engine's `stream(_:)` continuously;
  on `.ended(.completed)` terminate the feed's stream so the engine emits its final; route that
  final through the existing `routeFinal` decision table. Cancelled/captureUnavailable terminals
  cancel the consumer/feed and keep the batch/abort record classes. This is a real change to
  `AppBootstrap.deliver`'s current "start feed at `.opening`, route at `.ended`" split — see
  `live-stream-pipeline/spec.md`.
- **Latency ledger honesty.** Today's four-span contract measures the ASR span from
  `routeStreaming` entry (key-up). Moving consumption into recording would redefine that span
  as whole-session duration; the existing decision was that pre-key-up speculative work is
  display/accumulation and carries no latency claim. The spec preserves the closed-span
  contract and names how partial work is recorded (e.g. first-partial observation in the
  benchmark/SMOKE, not a new ledger span unless the tech plan finds a clean extension).
- **Engine candidates (from the external research pass).** Nemotron Speech Streaming EN 0.6B
  (cache-aware FastConformer-RNNT, 560/1120/2240 ms tiers, English, punctuation/casing,
  FluidAudio CoreML/ANE port; vendor M5 Pro 560 ms 2.28% WER — verify on our fixtures) and
  Parakeet Unified EN 0.6B (one checkpoint, streaming tiers 320–1120 ms + batch, FluidAudio
  CoreML/ANE). Both require checking whether the pinned FluidAudio `0.15.5` needs a dependency
  bump (`Package.swift` pin + seam lint) before M1/M4.
- **Current engines' streaming semantics.** `ParakeetEngine.stream` uses FluidAudio's
  `SlidingWindowAsrManager` (offline encoder, window defaults) — partials only after ~13 s and
  therefore not useful live; `WhisperCppEngine.stream` re-decodes the growing buffer O(n²).
  Neither is the target live engine under D3/D4.
- **No-branch doctrine.** Callers never branch on `supportsStreaming`; the live route consumes
  `stream(_:)` unconditionally and non-streaming engines degrade by yielding only a final.
- **Module boundaries.** `VoccaCore` stays Foundation-free; `VoccaUI` imports only `VoccaCore`;
  `VoccaASR` adapters import `VoccaCore` (FluidAudio stays confined to its permitted file).
- **Invariants touched deliberately.** `WidgetAction` closed set (no new action needed —
  `.partial` already exists); reducer guards already drop partials outside
  `recording`/`transcribing`; `PRODUCT_SPEC.md` gains the streaming contract; G5 pins likely
  re-anchored where `AppBootstrap`/default engine changes; dictation digests are only changed
  with a recorded deliberate re-anchor.

## Side effects & blast radius

**Checked:**
- Callers of `DictationPipeline.routeStreaming` / `route` / `SpeculativeFeed.start/terminate/cancel`
  are the router, pipeline tests, `StreamingCycleDrive` probe, `SpeculativeFeedIntegrationTests`.
- `partialText` consumers: reducer/store/tests and the network probe only; no view reads it.
- Engine selection/identity consumers: `EngineSelection`, `EngineTier`, `EngineCandidate`,
  `ShippedModelManifest`, `DictationEngineResolver`, picker reducer/view, persisted settings
  decode, transcript attribution, download UI.
- Existing G5 pins / probes that read composed default facts (`PROBE-INTENT-DEFAULT`,
  `PROBE-STREAMING`/`StreamingCycleDrive`, `PROBE-CODING-AGENT`, etc.).

**Found:**
- The live route's timing/ledger interaction and the `.ended`/`cancel` ordering are the
  highest-risk areas (sync terminal at `.ended` vs async final route; must not double-route).
- Engine model downloads are real artifacts with manifests/checksums; a new default means a
  new download path for every user and an upgrade path for existing stored selections.
- Existing streaming adapters remain for post-stop; no change to them in this unit beyond
  what M4 decides.

**Not checked (until the tech plans):**
- Exact FluidAudio API/version changes for Nemotron/Parakeet Unified streaming on the pinned
  macOS deployment target; exact model bundle sizes/licences in Vocca's downloader format.
- Real-device latency/revision feel (only SMOKE can show it; CI cannot).
- Whether `AppBootstrap`'s `partialSink` fold can be toggled without changing existing G5
  facts; verify during M2/M3 planning.

---

## Out of scope

- Any cloud/BYOK provider, network call, API key or egress change (separate unit,
  `docs/planning/byok-cloud-stt/`).
- Injecting or editing partial text in the focused app (permanently widget-only).
- Multilingual live streaming; Whisper live streaming; TTS; cleanup-provider changes.
- Changing the final-injection decision table, failsafe, audit log or injection ladder.
- Re-tuning model accuracy beyond what M1/M4 explicitly measure.

## Open questions for the tech plans (not blocking this PRD)

1. Exact FluidAudio version and streaming manager/adapter for the shortlisted NVIDIA models;
   does the seam's permitted-file list need a new file or does the adapter stay in the
   existing Parakeet file?
2. Where the live route task lives (pipeline vs router) and how cancellation/finalization is
   serialized so exactly one record is finalized on every path.
3. Whether the latency ledger needs a new pre-key-up observation field or stays solely
   benchmark/SMOKE-recorded.
4. Whether the Speech toggle is read per-session or per-fold (settings live-controls
   precedent) and which settings store owns it.
