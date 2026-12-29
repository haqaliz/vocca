# M5: Correction capture — default-off local opt-in data flywheel (2026-12-29)

**Status:** shipped (local-only capture/consent/review/delete/export) · **Capability:** C20 / M5
`correction-capture`.

## What shipped

- **Store** (`Sources/VoccaBootstrap/CorrectionCapture.swift`):
  `CorrectionCaptureStore` actor under `~/Library/Application Support/Vocca/corrections/`.
  - **Default off**: absence of `consent.json` is off; `isEnabled()`/`summaries()`/`capture()`
    create no directory or file while off. Enabling is an explicit toggle that writes
    `consent.json` first.
  - **Records**: `records.json` (JSON array of `CorrectionCaptureRecord`: id, createdAt, engineID,
    rawTranscript, correctedText, audioFile) + `recordings/<uuid>.wav` (16 kHz mono 16-bit PCM,
    capped at 120 s of samples per record). Hard cap 200 records (refuses, never overwrites).
  - **Operations**: `capture(engineID:rawTranscript:samples:)`, `summaries()`,
    `updateCorrectedText(id:text:)`, `delete(id:)` (record + its audio file), `clear()` (records +
    all audio), `exportJSONL()` (explicit local bundle with corrected text and base64 audio).
  - **No network code in the store/engine**: nothing uploads; export returns bytes only.
- **Engine wrapper** (`CorrectionCaptureEngine`): decorates any `ASREngine`; forwards
  `prepare`/`transcribe`/`transcribe(_:context:)`/`stream` unchanged and captures the final
  transcript + audio buffer **only when consent is on**. Capture errors are swallowed so capture
  can never break dictation. Wired through `AppBootstrap.makeResolver` (same store instance used
  by Settings).
- **Settings surface** (`Sources/VoccaUI/Settings/CorrectionCaptureSettings.swift`, added to
  Settings → General): default-off toggle with plain local-only copy, a list of captured records
  with editable **Corrected text** field, per-row **Delete**, **Export corrections** (writes
  `~/Downloads/Vocca-corrections-<timestamp>.jsonl` and shows the path), and **Clear all**.
  `SettingsBindings` gained the seven correction-capture closures with safe defaults (claim
  nothing/change nothing) for headless harnesses.
- **G5:** `AppBootstrap.swift` changed deliberately (capture store + wrapper wiring); digest
  re-anchored `b4f699ed…` → `5f77ca4b236c4201d3d7f197ab9a30149f04785b991318bef462e4071d4b2562`
  at the seven pin sites. `DictationPipeline.swift` unchanged
  (`1a39fd1b…`).

## Verification

- `CorrectionCaptureTests` (+5; floor **3438**): default-off writes no files and captures nothing;
  opt-in capture/update/export/delete round-trip (including audio file removal); clear removes
  records and audio; engine wrapper writes nothing when off; wrapper captures raw text + audio
  when on. Full suite green: **3438 tests, 0 failures, 27 skipped**; zero-network probes green
  (default path unchanged; no network types in capture).
- Local unit-level proof only this run; no UI click-through SMOKE (written as SMOKE 176; the
  settings view is compiled and the flow is covered by store/wrapper tests).

## Honest limits / not claimed

- The wrapper captures the **raw ASR final** and audio; the **cleaned final text** from the
  cleanup stage and automatic cross-app edit detection (AX read-back diffing) are **not** wired
  yet. The review field starts at the raw text and the user can correct it locally (manual
  correction sheet). Automatic correction extraction and forced alignment remain M6 work.
- Audio preview/playback in Settings and a save-panel chooser are deferred; export writes a JSONL
  bundle to Downloads on explicit click.
- No data has been collected yet; consent is default off. The real flywheel requires explicit
  user opt-in and (later) a hosted/opt-out upload decision that has not been made.
- `CorrectionCaptureStore` lives in `VoccaBootstrap` (Foundation/FileManager allowed there) to
  avoid adding a new FileManager seam/module; it has no SwiftUI/AppKit dependency and is tested
  through `@testable`/public API in HarnessTests.
