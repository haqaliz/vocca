# M4: Experimental model engine — opt-in Qwen3-ASR tier (2026-12-29)

**Status:** shipped as a **developer-preview, opt-in experimental tier**; Parakeet remains the
default; updated 2026-12-30 with a licence-clean LibriSpeech checkpoint hosted at
`haqaliz/vocca-qwen3-asr-contextual-0.6b` and a frozen MLX bridge executable runtime (see
`../sft/2026-12-30-clean-open-data-sft.md`) · **Capability:** C19 / M4
`experimental-model-engine`.

## What shipped

- **Selection vocabulary** (`VoccaCore/EngineSelection.swift`, `PersistedSettings.swift`):
  `EngineCandidate.experimentalQwen` ("Qwen3-ASR Experimental", id
  `qwen3-asr-contextual-0.6b-lora`) + `EngineTier.experimentalQwenContextual` (persisted
  identifier `experimental-qwen-contextual`; storage key `qwen3-asr-contextual-0.6b-lora`). The
  default remains `EngineSelection.defaultSelection == .parakeetV3`.
- **Manifest** (`Sources/VoccaASR/Models/Manifests/qwen3-asr-contextual-0.6b-lora.json`):
  version 1, 8 files, pinned sha256/byteCount including `model.safetensors` (1,564,926,456
  bytes; sha256 `2d3d3034…`). Updated 2026-12-30 to the clean LibriSpeech merged bf16 checkpoint
  hosted at `haqaliz/vocca-qwen3-asr-contextual-0.6b`.
- **Engine** (`Sources/VoccaASR/Experimental/ExperimentalModelEngine.swift`):
  `ExperimentalModelEngine` conforms to `ASREngine` (`supportsStreaming == false`, batch only),
  calls `transcribe(_:context:)` with `DictationContext.promptString`, and degrades to the
  injected fallback (Parakeet) when the model is absent or the local runner fails — the fallback
  transcript carries the fallback engine identity, and no transcript is lost. `PythonMLXExperimentalRunner`
  spawns the local MLX bridge only when this tier is selected; environment/config comes from
  `~/Library/Application Support/Vocca/experimental-asr-runtime.json` or
  `VOCCA_EXPERIMENTAL_ASR_PYTHON`/`VOCCA_EXPERIMENTAL_ASR_BRIDGE`; since 2026-12-30 it also
  accepts a frozen executable (`VOCCA_EXPERIMENTAL_ASR_EXECUTABLE` or `"executable"` in the
  runtime JSON), built by `Scripts/build-experimental-bridge.sh`. It opens no socket itself.
- **Dev bridge** (`Tools/ModelEval/transcribe_bridge.py`): one-shot stdin/stdout JSON bridge
  (`wav_base64` + `context` → `{text, language}`) using the local MLX Python venv; `Session`
  loads the local model directory only.
- **Composition root** (`AppBootstrap.swift`): `ShippedModelManifest.load` and `engine(for:)`
  handle the experimental tier (Parakeet fallback); `repositoryURL(for:)` returns the Hugging
  Face repository base (`https://huggingface.co/haqaliz/vocca-qwen3-asr-contextual-0.6b/resolve/main`);
  `feedSubMinimum` returns false (Parakeet fallback owns its own guard). **G5 digest deliberately
  re-anchored** initially `717ca0bb…` → `b4f699ed…`, then on 2026-12-30 to
  `cbb1e383da9aa1818ca220ab116bc08c440f889be1e45d24e46b199b15198cf0` at the seven pin sites after
  switching to the clean hosted checkpoint.
- **Settings surface**: all existing engine rows derive from `EngineCandidate.allCases`, so the
  Speech tab now shows the **Qwen3-ASR Experimental** row with explicit experimental/fallback
  copy; the tier row shows the model-store badge/download/remove state. Model download is wired
  through the existing `ModelStore` machinery; on this dev machine the row shows installed after
  local provisioning. The download URL is a placeholder until publishable weights exist.
- **Local provisioning script** (`Scripts/provision-experimental-model.sh`): copies the local
  checkpoint (default `.build/models/qwen3-asr-contextual-0.6b-v1`) into the model store
  (including the `verified` marker) and writes the local runtime JSON, choosing the frozen
  executable runtime when built and falling back to Python otherwise.
- **Docs/tests**: `THIRD_PARTY_NOTICES.md` has the Qwen3-ASR experimental tier row;
  `SMOKE_CHECKLIST.md` step 175; `ExperimentalModelEngineTests` (+6, plus frozen-runtime test;
  floor **3443**). `Tools/DictationBench/EngineRunner` supports `--engine experimental` and
  carries manifest `context_terms` into `DictationContext`.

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

- **2026-12-30 update — hosted clean checkpoint + frozen bridge.** The licence-clean
  LibriSpeech checkpoint is published at `haqaliz/vocca-qwen3-asr-contextual-0.6b` (Apache-2.0;
  manifest updated; `AppBootstrap.experimentalModelRepository` points at the HF repo). The local
  runtime can now be a frozen self-contained PyInstaller MLX executable
  (`Scripts/build-experimental-bridge.sh`, runtime JSON `"executable"`), so the Python venv is
  only a fallback. See `../sft/2026-12-30-clean-open-data-sft.md`. The M3 `say` TTS checkpoint
  remains local-only and is not published.
- **Public app still does not bundle the runtime.** The Swift engine spawns the frozen
  executable or local Python process only when selected; the shipped app does not bundle MLX or
  the bridge. A native/bundled production runtime is still required before this tier is a
  product default; Parakeet stays default and the tier remains opt-in experimental.
- **No live partials** on this tier yet (`supportsStreaming == false`); it is a batch/final
  engine. The shipped live preview path is unchanged for default engines.
- **No UI click-through SMOKE** was performed in this run (the app window server path is not
  exercised by CI); the engine path was exercised end-to-end via EngineRunner, and the Settings
  row is covered by headless copy/selection tests.
- **Default unchanged:** Parakeet remains the default; zero network calls in the default config;
  no automatic model download; no cloud in the OSS core. A production M3 rerun (real corpus +
  licence-audited data) is still required before any default swap.
