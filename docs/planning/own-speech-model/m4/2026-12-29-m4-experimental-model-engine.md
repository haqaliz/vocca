# M4: Experimental model engine — opt-in Qwen3-ASR tier (2026-12-29)

**Status:** shipped as a **developer-preview, opt-in experimental tier**; Parakeet remains the
default; model weights are not published (M3 smoke weights are dev-only TTS provenance) ·
**Capability:** C19 / M4 `experimental-model-engine`.

## What shipped

- **Selection vocabulary** (`VoccaCore/EngineSelection.swift`, `PersistedSettings.swift`):
  `EngineCandidate.experimentalQwen` ("Qwen3-ASR Experimental", id
  `qwen3-asr-contextual-0.6b-lora`) + `EngineTier.experimentalQwenContextual` (persisted
  identifier `experimental-qwen-contextual`; storage key `qwen3-asr-contextual-0.6b-lora`). The
  default remains `EngineSelection.defaultSelection == .parakeetV3`.
- **Manifest** (`Sources/VoccaASR/Models/Manifests/qwen3-asr-contextual-0.6b-lora.json`):
  version 1, 8 files, pinned sha256/byteCount including `model.safetensors` (3,129,778,392
  bytes; sha256 `fba93b67…`). The fixed digests are the M3 smoke checkpoint; these weights are
  **not published** yet.
- **Engine** (`Sources/VoccaASR/Experimental/ExperimentalModelEngine.swift`):
  `ExperimentalModelEngine` conforms to `ASREngine` (`supportsStreaming == false`, batch only),
  calls `transcribe(_:context:)` with `DictationContext.promptString`, and degrades to the
  injected fallback (Parakeet) when the model is absent or the local runner fails — the fallback
  transcript carries the fallback engine identity, and no transcript is lost. `PythonMLXExperimentalRunner`
  spawns the local MLX bridge only when this tier is selected; environment/config comes from
  `~/Library/Application Support/Vocca/experimental-asr-runtime.json` or
  `VOCCA_EXPERIMENTAL_ASR_PYTHON`/`VOCCA_EXPERIMENTAL_ASR_BRIDGE`. It opens no socket itself.
- **Dev bridge** (`Tools/ModelEval/transcribe_bridge.py`): one-shot stdin/stdout JSON bridge
  (`wav_base64` + `context` → `{text, language}`) using the local MLX Python venv; `Session`
  loads the local model directory only.
- **Composition root** (`AppBootstrap.swift`): `ShippedModelManifest.load` and `engine(for:)`
  handle the experimental tier (Parakeet fallback); `repositoryURL(for:)` returns the documented,
  not-yet-populated release URL; `feedSubMinimum` returns false (Parakeet fallback owns its own
  guard). **G5 digest deliberately re-anchored**: `717ca0bb…` → `b4f699ed1dfe52b5e8b054851ff904c14b74a1ce2ebb67182dc4b5e2ceeb7dd3`
  at the seven pin sites (the only AppBootstrap change was adding the experimental branch).
- **Settings surface**: all existing engine rows derive from `EngineCandidate.allCases`, so the
  Speech tab now shows the **Qwen3-ASR Experimental** row with explicit experimental/fallback
  copy; the tier row shows the model-store badge/download/remove state. Model download is wired
  through the existing `ModelStore` machinery; on this dev machine the row shows installed after
  local provisioning. The download URL is a placeholder until publishable weights exist.
- **Local provisioning script** (`Scripts/provision-experimental-model.sh`): copies the local M3
  smoke checkpoint into the model store (including the `verified` marker) and writes the local
  runtime JSON. This is a developer-only path, not a redistribution channel.
- **Docs/tests**: `THIRD_PARTY_NOTICES.md` gets the Qwen3-ASR/dev-preview row; `SMOKE_CHECKLIST.md`
  step 175; `ExperimentalModelEngineTests` (+6; floor 3433). `Tools/DictationBench/EngineRunner`
  now supports `--engine experimental` and carries manifest `context_terms` into `DictationContext`.

## Real-machine SMOKE (EngineRunner, 2026-12-29)

Provisioned the dev checkpoint with `Scripts/provision-experimental-model.sh`, then ran the
actual `ExperimentalModelEngine` through `EngineRunner` on three seed clips (full context terms):

| Clip | Engine | Latency | Transcript |
|---|---|---:|---|
| everyday-samantha | experimental | 1002.3 ms | `Please send the quarterly report to Maya before Friday afternoon.` |
| everyday-daniel | experimental | 522.8 ms | `Remind me to call Priya about the Monday planning meeting.` |
| coding-samantha | experimental | 524.0 ms | `Add a retry loop to the fetch user profile function and handle the timeout error.` |

`load_ms` 0.5 ms was the Swift-side prepare (the Python bridge loads the model per invocation;
first call 1002 ms includes process/model warm-up). The Swift engine successfully invoked the
local MLX bridge, received a transcript, and attributed it to `qwen3-asr-contextual-0.6b-lora`.
The same bridge was separately exercised with the M3 checkpoint on the full seed bench (see
`../sft/2026-12-29-m3-contextual-sft.md`).

## Verification

- `ExperimentalModelEngineTests`: manifest pin/tier agreement; absent model → fallback transcript
  with fallback identity; present model → runner receives context prompt and experimental
  identity; runner failure → fallback transcript; selection/copy agreement; WAV header check.
- Full Swift suite: **3433 tests, 0 failures, 27 skipped** (floor 3433); zero-network probes green
  on the default configuration (experimental engine is never constructed unless selected).
- `provision-experimental-model.sh` ran locally; model store verified marker + runtime JSON
  present; EngineRunner smoke recorded above (`2026-12-29-m4-smoke.json`).

## Limitations / what is not claimed

- **No published model weights.** The M3 checkpoint is derived from macOS `say` TTS smoke data
  and is not licensed for redistribution; the release URL is a placeholder. A user cannot
  download this tier from a fresh checkout — only a developer with the local `.build` checkpoint
  can provision it. This is why the tier is labeled **Experimental** and is **not** a product
  release.
- **Python/MLX sidecar required in dev.** The Swift engine spawns a local Python process only
  when selected; the shipped app does not bundle Python/MLX. A production runtime (native
  Swift/MLX or CoreML) is still required before this tier can ship to users.
- **No live partials** on this tier yet (`supportsStreaming == false`); it is a batch/final
  engine. The shipped live preview path is unchanged for default engines.
- **No UI click-through SMOKE** was performed in this run (the app window server path is not
  exercised by CI); the engine path was exercised end-to-end via EngineRunner, and the Settings
  row is covered by headless copy/selection tests.
- **Default unchanged:** Parakeet remains the default; zero network calls in the default config;
  no automatic model download; no cloud in the OSS core. A production M3 rerun (real corpus +
  licence-audited data) is still required before any default swap.
