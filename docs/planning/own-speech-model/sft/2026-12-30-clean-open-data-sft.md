# Clean open-data SFT — 2026-12-30

**Status:** clean LibriSpeech-only checkpoint promoted to Vocca's **opt-in experimental tier**
(not the default; Parakeet remains default) and published at
`https://huggingface.co/haqaliz/vocca-qwen3-asr-contextual-0.6b` (Apache-2.0). No real user
dictation data is included; the synthetic TTS seed regressed in the contextual condition and
that result is recorded below.

## Environment

- GPU: 1× NVIDIA H100 80GB HBM3, DigitalOcean `nyc2`, image `gpu-h100x1-base`, $4.41/hr.
- Software: PyTorch 2.16.0+cu132, Transformers 4.57.6, PEFT 0.22.0, qwen-asr 0.0.6.
- Base: Qwen3-ASR-0.6B (Apache-2.0). Decoder-only LoRA (196 target modules, 5,046,272 trainable
  parameters, 0.64%), r=8, alpha=16, dropout 0.05, bf16, batch 2 × grad accumulation 2,
  lr 5e-5 linear with 5% warmup, 1 epoch, seed 20261229 — same recipe as the 2026-12-29 run.
- Every droplet was named `RAG-test` and destroyed immediately after use; no GPU droplet remains.

## Run history and cost

| Attempt | Data / config | Training | Eval | Outcome |
|---|---|---|---:|---|
| M3-mixed 5-condition (aborted) | 34,900 LibriSpeech rows + 1,100 repeated M3 TTS rows | stopped at ~10 min | — | Aborted/discarded: macOS `say` TTS provenance is not cleared for published weights. |
| Clean 5-condition + 2× no-context | 41,880 rows, 10,470 steps (60m24s), train loss 3.855 | 14:40:53–15:41:17 UTC | 3m52s | **Not promoted** (all conditions regressed vs base on held-out / seed). |
| Clean 2-condition + 2× no-context | 20,940 rows, 5,235 steps (30m56s), train loss 3.912 | 15:51:01–16:21:57 UTC | 3m46s | **Selected** as the experimental checkpoint. |

Cost: ~$11.0 total GPU rental for 2026-12-30 across the three attempts (droplet lifetimes
41m14s + 68m46s + 39m18s at $4.41/hr); droplets deleted immediately.

## Selected dataset

- LibriSpeech `train.clean.100` (OpenSLR 12, CC BY 4.0), first 6,980 clips / 25.001 h / 63
  speakers, 16 kHz mono 16-bit WAV.
- Ground truth format: `language English<asr_text><sentence-cased transcript>`.
- 20,940 training rows: every clip appears **twice with `prompt=""` (no context)** and once with
  `prompt` = one oracle term from its transcript + three distractors drawn from a transcript word
  pool. No synthetic TTS data and no user dictation data.
- Held-out evaluation: 300 speaker-disjoint `test-clean` clips (6,156 reference tokens), plus
  deterministic held-out contextual prompts (one oracle + three distractors per clip; 300 oracle
  / 900 distractor phrase occurrences), plus the 13-clip M0 synthetic TTS seed (no-context and
  full-context).
- Data is regenerated with
  `prepare_open_corpus.py --train-shards 4 --target-hours 25 --eval-clips 300 --conditions two --repeat-no-context 2`.

## Evaluation (token-normalized WER)

| Test set / condition | Base WER | Selected SFT WER | Base recall | SFT recall | Base false-flip | SFT false-flip |
|---|---:|---:|---:|---:|---:|---:|
| Held-out test-clean, no context (300 clips) | 0.0208 | **0.0192** (128→118 edits) | — | — | — | — |
| Held-out test-clean, oracle + distractors (300 clips) | 0.0206 | **0.0190** (127→117 edits) | 0.9833 | 0.9800 (295→294 / 300) | 0.0 | 0.0 |
| M0 synthetic seed, no context (13 clips) | 0.0635 | 0.0794 (8→10 edits) | 0.8182 | 0.7576 | 0.0 | 0.0 |
| M0 synthetic seed, full context (13 clips) | 0.0238 | 0.0397 (3→5 edits) | 0.9394 | 0.8788 | 0.0 | 0.0 |

The rejected clean 5-condition run scored: clean WER 0.0208→0.0224, contextual
0.0206→0.0211, seed no-context 0.0635→0.0873, seed full-context 0.0238→0.0476.

### Promotion decision

- **Promoted to opt-in experimental tier** on the held-out real-speech criteria set for this
  follow-up: no-context WER improved (0.0208→0.0192), held-out contextual WER improved
  (0.0206→0.0190), and false-flip stayed at 0.0.
- **Not promoted to default**: Parakeet remains the default. The synthetic seed (13 clips, 126
  tokens) regressed on both no-context and full-context, and the held-out gains are small
  (10 fewer edits per condition). Entity recall on held-out context dipped 0.9833→0.9800.
- No real/consented user dictation corpus was used; this remains an open M3 production gate
  item, and the model card states the limitation explicitly.

## Published artifact and packaging

- **Weights:** Hugging Face `haqaliz/vocca-qwen3-asr-contextual-0.6b`, merged bf16 checkpoint,
  `model.safetensors` 1,564,926,456 bytes, sha256
  `2d3d3034673cb4dd5e047607911ff932a9e5b5ffecad377ed46c0f3c0a20ae57` (8 model files +
  `README.md` model card + `LICENSE`).
- **Manifest:** `Sources/VoccaASR/Models/Manifests/qwen3-asr-contextual-0.6b-lora.json` now pins
  the new `model.safetensors` sha256/byteCount; the other seven files are unchanged.
- **Repository URL:** `AppBootstrap.experimentalModelRepository` now points at
  `https://huggingface.co/haqaliz/vocca-qwen3-asr-contextual-0.6b/resolve/main`. G5
  `AppBootstrap.swift` digest re-anchored deliberately
  (`1f1ba908…` → `cbb1e383da9aa1818ca220ab116bc08c440f889be1e45d24e46b199b15198cf0`, seven pin
  sites).
- **Local runtime:** `ExperimentalModelEngine` now accepts a frozen executable runtime
  (`VOCCA_EXPERIMENTAL_ASR_EXECUTABLE` or `"executable"` in
  `~/Library/Application Support/Vocca/experimental-asr-runtime.json`);
  `Scripts/build-experimental-bridge.sh` builds the self-contained PyInstaller MLX bridge;
  `Scripts/provision-experimental-model.sh` installs the checkpoint and points the runtime at
  the frozen bridge when present (Python venv remains a fallback).
- **Tests:** `ExperimentalModelEngineTests` manifest pin and frozen-executable test updated;
  test floor **3443**. Full Swift suite green (**3,443 tests, 0 failures**); Python ModelTraining
  tests **19 pass**.
- **Real-machine smoke (2026-12-30):** provisioned the checkpoint into
  `~/Library/Application Support/Vocca/models/qwen3-asr-contextual-0.6b-lora/1` (verified sha256
  matches manifest), runtime JSON points at the frozen bridge executable. The frozen bridge
  returned `Please send the quarterly report to maya before friday afternoon.` in 1.17 s cold /
  0.47 s warm on the seed clip. `EngineRunner --engine experimental` on all 13 seed clips
  succeeded: attribution `qwen3-asr-contextual-0.6b-lora`, per-clip final latency 411.6–588.5 ms,
  Swift prepare `load_ms` 0.44 ms. (Seed outputs lowercase proper nouns; training target
  normalization lowercased transcripts before sentence-initial capitalization.)
- **Local artifacts (outside git):** `.build/gpu-runs/2026-12-30-two-condition-nocontext2/`
  (adapter tar, logs, metadata, eval results, `engine-runner-smoke.json`),
  `.build/gpu-runs/2026-12-30-five-condition/` (rejected run artifacts),
  `.build/bridge-dist/vocca-experimental-bridge/` (302 MB frozen runtime), and
  `/Volumes/Lacie/vocca/` for corpora and model checkpoints.

## Licence

- Base checkpoint: Qwen3-ASR-0.6B, Apache-2.0.
- Training corpus: LibriSpeech (OpenSLR 12), CC BY 4.0. No audio/transcripts redistributed;
  model card records the attribution and transformations.
- No M3 macOS `say` TTS audio or founder/consented data is present in this checkpoint.

## Reproduce

```bash
.build/sft-venv/bin/python Tools/ModelTraining/prepare_open_corpus.py \
  --out-dir .build/private-corpus/open/librispeech-25h \
  --train-shards 4 --target-hours 25 --eval-clips 300 \
  --conditions two --repeat-no-context 2

.build/sft-venv/bin/python Tools/ModelTraining/train_contextual_sft.py \
  --model_path .build/models/Qwen3-ASR-0.6B \
  --train_file .build/private-corpus/open/librispeech-25h/train.jsonl \
  --output_dir <out> --lora --lora_scope decoder --epochs 1 \
  --batch_size 2 --grad_acc 2 --lr 5e-5 --dtype bfloat16 --device cuda

python Tools/ModelTraining/evaluate_cuda_checkpoint.py \
  --base .build/models/Qwen3-ASR-0.6B --candidate <out>/merged \
  --eval-clean .build/private-corpus/open/librispeech-25h/eval/eval_clean.jsonl \
  --seed-manifest Tools/DictationBench/fixtures/seed/manifest.json \
  --out <out>/eval_results.json
```
