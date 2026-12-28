# Streaming engine evaluation — verdict (recorded founder run)

**Status:** real-model evaluation **run 2026-12-28** on the founder's Apple Silicon Mac
(arm64, macOS 27.2.1 build 26B131) against the six C2 fixture clips and the installed
Parakeet TDT 0.6B v3 batch baseline. **Both candidates fail the D8 gate; no default swap.**
Per the gate-pending/fail branch, Nemotron Streaming ships as an **opt-in** tier and
`EngineSelection.defaultSelection` stays Parakeet v3; the Parakeet sliding-window path is
tuned and measured below (`live-partials` M4 fail branch).

## Harness

- Adapter seam tests: `Tests/HarnessTests/StreamingEngineEvaluationTests.swift` (scripted
  driver: partials → exactly one final, below-minimum empty final, cancellation, error wrapping,
  load-once/re-warm).
- Gate evaluator: `Sources/VoccaASR/Parakeet/StreamingEvaluation.swift` — D8 pass requires
  candidate mean WER ≤ Parakeet v3 baseline on the same fixtures **and** a recorded first
  partial ≤ 500 ms (missing latency never passes); `revisionCount` is recorded, never gated.
- Env-gated real run: `testTheRealCandidateEvaluationRecordsItsVerdictShape` (visible skip in
  CI). Run with:

  ```
  VOCCA_STREAMING_EVAL=1 \
  VOCCA_MODEL_DIR=<store-shaped Parakeet v3 version directory> \
  VOCCA_STREAMING_MODEL_DIR=<extracted candidate bundle directory> \
  VOCCA_STREAMING_CANDIDATE=nemotron-560|parakeet-unified-320 \
  swift test --filter StreamingEngineEvaluationTests
  ```

  The harness feeds 50 ms chunks at a live cadence for the first ~2 s, so the first-partial
  reading includes real feed time, not only inference.
- Tuned-window record: `ParakeetStreamingWERTests/testTheTunedSlidingWindowIsMeasuredAgainstTheBatchBaseline`
  (`VOCCA_MODEL_DIR`, visible skip), prints `STREAM-TUNE` rows.

## Recorded verdict — D8 candidates

### Nemotron Speech Streaming EN 0.6B (560 ms)

- Model bundle: `FluidInference/nemotron-speech-streaming-en-0.6b-coreml` /
  `nemotron_coreml_560ms` (626,449,022 bytes across 22 files), extracted to a temp directory.
- Per-fixture WER vs Parakeet v3 batch baseline: accented 0.0357 / 0.0 · clean 0.0333 / 0.0 ·
  noisy 0.0333 / 0.0667 · sixty-second 0.0 / 0.0 · spike-clip 0.0333 / 0.0667 ·
  two-hundred-ms 1.0 / 1.0.
- Mean WER: **0.18929** candidate vs **0.18889** baseline (worse). Exact-text fixtures: 0.
- First partial: **614 ms** (limit 500 ms); partial revisions: 154.
- **Verdict: FAIL** — candidate WER worse than baseline and first partial past 500 ms.

### Parakeet Unified EN 0.6B (320 ms, int8 streaming encoder)

- Model bundle: `FluidInference/parakeet-unified-en-0.6b-coreml` streaming 70/2/2 int8 encoder
  + decoder + joint-decision + vocab (595 MB).
- Per-fixture WER: accented 0.0 / 0.0 · clean 0.0333 / 0.0 · noisy 0.0333 / 0.0667 ·
  sixty-second 0.0105 / 0.0 · spike-clip 0.0333 / 0.0667 · two-hundred-ms 1.0 / 1.0.
- Mean WER: **0.18508** candidate vs **0.18889** baseline (better). Exact-text fixtures: 0.
- First partial: **875 ms** across repeats (857-875 ms, per-fixture 853-1078 ms); revisions:
  342. The 320 ms tier's decode+mel cost on this machine keeps the mic-to-display latency over
  the 500 ms limit.
- **Verdict: FAIL** — first partial past 500 ms.

## M4 fail-branch measurement — tuned Parakeet TDT v3 sliding window

The default `SlidingWindowAsrManager` window (11 s chunk / 2 s left / 2 s right) emits its
first partial only after ~13 s of speech. The shipped tuned window is **4 s chunk / 3 s left /
1 s right / 4 s min context** (`ParakeetEngine.liveStreamingWindow`), with chunk deltas
accumulated into cumulative live text (`ParakeetPartialAccumulator`).

| Window (chunk/left/right) | Mean WER (6 fixtures) | First partial (sixty-second, paced 50 ms) |
|---|---|---|
| SDK default (11/2/2) | 0.00087 | 14,130 ms |
| **Tuned (4/3/1, shipped)** | **0.01119** | **5,429 ms** |
| 4/2/1 | 0.0426 | 5,463 ms |
| 3/4/1 | 0.1190 | 4,351 ms |
| 2/4/0.5 | 0.0446 | 2,737 ms |
| 1/4/0.5 | 0.1760 | 1,660 ms |
| 8-12 s left context variants | 0.83-1.70 | 4,332-6,495 ms |

Batch Parakeet v3 baseline on the same fixtures: mean WER 0.18889 (its errors are concentrated
in noisy/spike-clip and the below-minimum two-hundred-ms clip). The tuned window's per-fixture
WER: accented 0.0357, clean 0.0, noisy 0.0, sixty-second 0.0314, spike-clip 0.0,
two-hundred-ms 0.0. The default window remains the most accurate streaming option (0.00087)
but produces no live words for normal-length dictations; the tuned window is the measured
trade-off. No default swap was made.
