# Aspect spec — `streaming-engine-evaluation`

**Parent PRD:** `docs/planning/live-partials/prd.md` · **Modules:** `VoccaASR`,
`Tests/HarnessTests`, docs/SMOKE (harness only) · **Depends on:** nothing (M1 runs in parallel
with M2/M3; M4 consumes its verdict) · **Milestone:** M1.

## Problem slice

Vocca's current Parakeet streaming adapter is an offline encoder in a sliding window
(FluidAudio `SlidingWindowAsrManager`; SDK defaults 11 s chunk + 2 s context → first partial
~13 s away), and Whisper's adapter re-decodes the whole growing buffer. Neither is a native
streaming engine. The external research pass names two NVIDIA FluidAudio/CoreML candidates
that are natively streaming and already ANE-capable:

- **Nemotron Speech Streaming EN 0.6B** — cache-aware FastConformer-RNNT, English,
  punctuation/casing, tiers 560/1120/2240 ms; vendor/FluidAudio M5 Pro 560 ms 2.28% WER
  (LibriSpeech test-clean), ~130 MB streaming footprint.
- **Parakeet Unified EN 0.6B** — one checkpoint for streaming tiers (320–1120 ms) + offline
  batch; punctuation/casing/ITN; FluidAudio CoreML; sttbench first partial 813 ms at 320 ms.

Neither model's accuracy, final-vs-batch parity, first-partial latency or revision behaviour
has been measured on Vocca's own fixtures, and the repo pins FluidAudio `0.15.5` while newer
streaming ports landed in later FluidAudio releases (latest 0.18.x; public
`StreamingAsrManager` protocol exposes `StreamingNemotronAsrManager` /
`StreamingUnifiedAsrManager`; `SlidingWindowAsrManager` is explicitly the non-streaming
pseudo-mode). This aspect produces the measurement that decides whether a swap is allowed
under D8.

## In-scope requirements

1. **Dependency/API spike.** Determine the minimum FluidAudio bump that exposes the two
   candidate streaming engines (and their model bundles) on the current macOS deployment
   target; record the pin/APIs/permitted-file implications before writing the harness. Do not
   upgrade the pinned dependency in this aspect unless the spike lands as its own reviewed
   change (keep M1 shippable without changing the default engine).
2. **Streaming adapter path(s).** Add/verify an `ASREngine` implementation per candidate
   behind the existing seam contract (partials → exactly one final; below-minimum empty final;
   cancellation) without changing callers; follow the H8b FluidAudio permitted-file lint
   (amend deliberately if a new file is required) and the no-branch doctrine.
3. **Evaluation harness.** Extend the existing env-gated real-engine harness pattern
   (`EquivalenceRealEngineRunner` / `ParakeetStreamingWERTests` / `EquivalenceMeasurement`)
   to run each candidate's stream over the C2 fixture audio and compare against the current
   Parakeet TDT v3 batch transcript:
   - WER and exact-text equality (final vs batch) per fixture;
   - first-partial latency and partial cadence (measured on the founder's machine — recorded,
     never CI-gated);
   - partial revision rate / stability observation (count of changed text across updates);
   - disk footprint/model download size and observed process footprint.
4. **Gate verdict record.** A named, dated result in the harness output + SMOKE checklist (and
   a short record file under this aspect directory) stating pass/fail per candidate against
   D8: **WER parity-or-better with Parakeet v3 on our fixtures + first partial within ~500 ms**.
   If neither passes, record the fail and the numbers; M4's fallback path applies.
5. **No default change here.** Selection, picker rows, manifests/downloads and `AppBootstrap`
   wiring are M4. M1 must leave the shipped default and zero-network facts unchanged.

## Out of scope

- Switching the default engine, model download manifests, picker UI (M4).
- Whisper, multilingual streaming, cloud providers, live UI.
- Gating CI on any real-model/hardware number (repo rule: record, never gate).

## Acceptance criteria (written first — RED)

- `A1` — The spike result records the minimum FluidAudio version and exact streaming API +
  model bundle IDs for both candidates (or why one cannot be evaluated).
- `A2` — A seam-contract test suite proves each candidate adapter yields partials then exactly
  one final, empty-final below minimum, and cancellation, over a scripted/stub context (no
  real model in CI).
- `A3` — The env-gated harness runs (visible skip when `VOCCA_MODEL_DIR`/fixtures are absent)
  and records per-fixture WER, exact-text final-vs-batch parity, first-partial latency and
  revision count for both candidates vs Parakeet v3.
- `A4` — The verdict record explicitly states pass/fail for each candidate against D8 and is
  referenced by M4; it quotes the recorded numbers with machine/date provenance.
- `A5` — Default composed facts unchanged after M1; zero-network probe green; the FluidAudio
  seam lint stays green (permitted file set accounts for any new adapter file).
- `A6` — No provider/network symbols introduced; no `URLSession`; test floor raised by the new
  tests.

## Dependencies / sequencing

- Independent of `live-stream-pipeline` and `live-transcript-bubble`; can run in parallel.
- Blocks `streaming-engine-adoption` (its pass/fail verdict is M4's input).
- Candidate model bundles must be provisioned for the founder's machine only; fixtures are
  the existing C2 audio suite (`Scripts/provision-asr-fixtures.sh` precedent).

## Open questions (decide in tech plan)

- Does the FluidAudio bump belong inside M1 (evaluated as a branch) or as a prerequisite that
  M4 makes? Decide from the spike's risk to the pinned build.
- Should the harness use the existing C2 WER fixture suite only, or add a few short
  (2–5 s) dictation clips specifically to measure first-partial latency?
- Is a low-latency/small fallback (Moonshine streaming MIT, or Parakeet EOU 120M at
  160/320 ms with no punctuation/casing and higher WER) worth a harness datapoint, or out of
  scope for M1? (Parakeet TDT v3's sliding-window tuning stays the D8 fail fallback per M4.)
- Where does the verdict record live long-term (STATUS.md entry + this aspect directory vs
  `docs/planning/live-partials/streaming-engine-evaluation/verdict_*.md`)?
