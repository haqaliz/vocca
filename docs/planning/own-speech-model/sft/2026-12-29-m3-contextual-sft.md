# M3: Contextual SFT — Qwen3-ASR-0.6B decoder LoRA (2026-12-29)

**Status:** smoke checkpoint trained + evaluated; **M3 synthetic-smoke gate passes**, production
gate still open (no real/consented dictation, no licence-audited open corpus yet) ·
**Capability:** C18 / M3 `contextual-sft`.

> **Honesty boundary.** This run uses a **synthetic macOS `say` TTS smoke corpus** (44 clips /
> 220 context-mixture rows; training voices disjoint from the M0 seed eval voices; texts checked
> for exact eval-transcript overlap). It is pipeline evidence and a directional checkpoint only —
> **not** an accuracy claim for real users, and the weights are **not cleared for distribution**
> because of the TTS source (`LICENSE_LEDGER.json`). A released model must rerun this pipeline on
> licence-audited open corpora + explicitly consented dictation.

## Artifacts

- Tools: `Tools/ModelTraining/generate_training_corpus.py`,
  `Tools/ModelTraining/train_contextual_sft.py`, `Tools/ModelTraining/README.md`
  (training script adapted from QwenLM/Qwen3-ASR's Apache-2.0 `qwen3_asr_sft.py`).
- Dataset manifest: `2026-12-29-m3-corpus-manifest.json` (44 clips, 44 items, 5 context conditions
  each = 220 rows: `no_context`, `oracle_only`, `oracle_plus_distractors`, `distractor_only`,
  `partial_oracle`).
- Licence ledger: `2026-12-29-m3-license-ledger.json` (TTS dev/smoke only; no founder/consented
  data yet).
- Training metadata: `2026-12-29-m3-train-metadata.json`.
- Compact evaluation summary: `2026-12-29-m3-summary.json`.
- **Checkpoint (outside git):** `.build/m3-output/lora-clean-decoder-1ep/merged`
  (`model.safetensors` 2.9 GB from fp32 export; sha256
  `fba93b670a77ce0fc04e6760ec1afffedae9ed689fb792e320f63832ebd02c71`).
  Base snapshot used for training: `.build/models/Qwen3-ASR-0.6B` (Qwen3-ASR-0.6B, Apache-2.0).

## Training run (accepted clean run)

- Base: `Qwen3-ASR-0.6B` (local snapshot), device MPS (Apple M4 Max), dtype float32,
  Torch 2.16.0, Transformers 4.57.6, PEFT 0.22.0.
- Method: **decoder-only LoRA** (`thinker.model.layers.*` projections, r=8, α=16, dropout 0.05;
  5,046,272 trainable params / 0.64%), 1 epoch, batch 1, grad accumulation 4 (55 optimizer steps,
  220 samples), lr 5e-5 linear with 5% warmup, seed 20261229. Runtime 35.0 s wall; trainer
  `train_runtime` 30.4 s (`log_history` recorded in metadata).
- Loss at logged steps: 0.49 (step 10) → 0.86 (20) → 0.39 (30) → 0.21 (40) → 0.29 (50), mean
  `train_loss` 0.439; it is a small smoke run, not a converged production training curve.
- Why decoder-only: an earlier all-modules LoRA run regressed no-context WER
  (0.0635→0.0714) on eval voices — adapting the audio encoder to synthetic training voices
  damaged acoustic generalization. Decoder-only preserved it.
- Training corpus has **no exact transcript overlap** with the 13-clip M0 seed eval corpus (checked
  after regenerating the initially overlapping draft; only the clean corpus and its run are
  evidence here).

## Evaluation on the M0 seed corpus (batch, MLX runtime)

Base and SFT models are both loaded locally through `mlx_qwen3_asr` at float16; the seed corpus is
the same 13-clip synthetic TTS set (not real dictation).

| Model / condition | Terms mean | WER | B-WER | U-WER | Entity recall | False-flip | Halluc. | Dumps | Final p50 ms | Final p95 ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Base Qwen3-ASR-0.6B / no_context | 0.0 | 0.0635 | 0.1250 | 0.0143 | 0.8182 | 0.0000 | 0.0000 | 0 | 113.3 | 140.7 |
| Base Qwen3-ASR-0.6B / full_context | 6.4 | 0.0238 | 0.0357 | 0.0143 | 0.9394 | 0.0000 | 0.0000 | 0 | 120.0 | 147.2 |
| Base Qwen3-ASR-0.6B / oracle_only | 4.2 | 0.0317 | 0.0536 | 0.0143 | 0.9091 | 0.0000 | 0.0000 | 0 | 113.3 | 140.3 |
| Base Qwen3-ASR-0.6B / distractors_only | 2.2 | 0.0397 | 0.0714 | 0.0143 | 0.9091 | 0.0870 | 0.1538 | 0 | 121.7 | 150.9 |
| Base Qwen3-ASR-0.6B / hard_distractors | 8.8 | 0.0635 | 0.1071 | 0.0286 | 0.8485 | 0.0000 | 0.0000 | 0 | 144.3 | 178.7 |
| Base Qwen3-ASR-0.6B / context_100 | 102.1 | 0.0238 | 0.0357 | 0.0143 | 0.9394 | 0.0000 | 0.0000 | 0 | 158.1 | 185.5 |
| Base Qwen3-ASR-0.6B / context_500 | 502.1 | 0.0317 | 0.0536 | 0.0143 | 0.9091 | 0.0000 | 0.0000 | 0 | 317.1 | 339.6 |
| Base Qwen3-ASR-0.6B / context_1000 | 1002.1 | 0.0238 | 0.0536 | 0.0000 | 0.9394 | 0.0000 | 0.0000 | 0 | 667.6 | 710.0 |
| Base Qwen3-ASR-0.6B / context_2000 | 2002.1 | 0.0317 | 0.0536 | 0.0143 | 0.9394 | 0.0000 | 0.0000 | 0 | 1852.1 | 1891.2 |
| SFT decoder LoRA / no_context | 0.0 | 0.0556 | 0.1071 | 0.0143 | 0.8485 | 0.0000 | 0.0000 | 0 | 117.3 | 144.1 |
| SFT decoder LoRA / full_context | 6.4 | **0.0079** | **0.0179** | 0.0000 | **0.9697** | 0.0000 | 0.0000 | 0 | 118.6 | 148.7 |
| SFT decoder LoRA / oracle_only | 4.2 | 0.0238 | 0.0536 | 0.0000 | 0.9091 | 0.0000 | 0.0000 | 0 | 117.0 | 149.3 |
| SFT decoder LoRA / distractors_only | 2.2 | 0.0476 | 0.0893 | 0.0143 | 0.8788 | **0.0000** | **0.0000** | 0 | 127.5 | 162.2 |
| SFT decoder LoRA / hard_distractors | 8.8 | 0.0635 | 0.1250 | 0.0143 | 0.8182 | 0.0000 | 0.0000 | 0 | 141.3 | 175.2 |
| SFT decoder LoRA / context_100 | 102.1 | 0.0079 | 0.0179 | 0.0000 | 0.9697 | 0.0000 | 0.0000 | 0 | 219.3 | 319.0 |
| SFT decoder LoRA / context_500 | 502.1 | 0.0159 | 0.0357 | 0.0000 | 0.9394 | 0.0000 | 0.0000 | 0 | 414.6 | 522.1 |
| SFT decoder LoRA / context_1000 | 1002.1 | 0.0159 | 0.0357 | 0.0000 | 0.9394 | 0.0000 | 0.0000 | 0 | 861.9 | 921.5 |
| SFT decoder LoRA / context_2000 | 2002.1 | 0.3889 | 0.0357 | 0.6714 | 0.9394 | 0.0870 | 0.0769 | 0 | 2346.9 | 4127.9 |

**Streaming probe** (`mlx_qwen3_asr` windowed re-decode, 1 s chunks, full context, 3 seed clips):
SFT `everyday-samantha` first partial 153.2 ms / total 375.1 ms; `everyday-daniel` 70.4 /
301.2 ms; `coding-samantha` 71.0 / 379.8 ms; final texts correct, rewrite events 2–3. Same
windowed-re-decode caveat as M1; not a real-dictation streaming accuracy number.

## Findings

1. **The clean SFT checkpoint improves the M0 acceptance metrics on the synthetic bench:**
   - no-context WER 0.0635 → **0.0556** (not regressed; entity recall 0.8182 → 0.8485);
   - full-context WER 0.0238 → **0.0079**, B-WER 0.0357 → **0.0179**, entity recall 0.9394 →
     **0.9697**, false-flip/hallucination still 0;
   - oracle-only WER 0.0317 → 0.0238; context_100/500/1000 also improve; latency roughly
     unchanged at small context sizes.
2. **Distractor robustness improved but with a small WER trade:** distractors-only false-flip
   0.087 → **0** and hallucination 0.154 → **0**, while its WER moved 0.0397 → 0.0476 and recall
   0.9091 → 0.8788. Hard-distractor recall fell 0.8485 → 0.8182. This is a real trade to monitor
   with more data, not hidden.
3. **Large context still breaks the model:** `context_2000` WER 0.3889 and false-flip 0.087 on
   SFT (same failure family as M1's 1.7B 4-bit at 1000/2000). M2's 64-entry cap and M3 data
   mixture bands need to stay enforced; do not ship 2000-entry prompts.
4. **Rejected ablations** (recorded, not promoted):
   - full-module LoRA 2 ep (clean data): no-context WER 0.0714 (regressed), full 0.0238 with
     worse B-WER; rejected;
   - decoder-only LoRA 2 ep at lr 1e-4: no-context 0.0635, full 0.0397 (regressed); rejected.
   The accepted run is decoder-only, 1 ep, lr 5e-5. (An earlier draft corpus had short eval-like
   phrases and was discarded before the clean regeneration.)
5. **Runtime/checkpoint size:** merged fp32 checkpoint 2.9 GB on disk; MLX float16 load used
   ~3.3 GB RSS in this run (L2/Metal cache effects), load 0.2–0.6 s warm, warmup ~150 ms. M4
   should package/quantise (e.g. 8-bit) and measure its own real-runtime footprint.

## Go / no-go for M4

- **Go for M4 experimental-model-engine integration** with the opt-in, non-default experimental
  tier: the checkpoint clears the M3 smoke gate (no-context WER not regressed; with-context
  WER/B-WER/recall improved; false-flip/hallucination zero on context conditions; latency
  acceptable on short clips).
- **Not a production/default swap:** no real dictation corpus, no consented/open-licensed
  training mix, and weights are dev/smoke-only due to `say` TTS provenance. M4 must label the
  model Experimental, keep Parakeet default, and not publish these weights as a release model.
  A production M3 rerun (real corpus + licence-audited data) is required before any default swap.
- **Open item for M4:** package checkpoint into the existing model-store manifest/download path
  (weights are not hosted yet; a local-only experimental install path or a separate dev URL can
  be used, but no default network call).

## Reproduce

```bash
# venv (outside git)
# .build/sft-venv: uv venv --python 3.12 .build/sft-venv && uv pip install --python .build/sft-venv/bin/python torch transformers peft datasets librosa soundfile qwen-asr accelerate
python3 Tools/ModelTraining/generate_training_corpus.py --out-dir .build/m3-data
.build/sft-venv/bin/python Tools/ModelTraining/train_contextual_sft.py \
  --model_path .build/models/Qwen3-ASR-0.6B \
  --train_file .build/m3-data/train.jsonl \
  --output_dir .build/m3-output/lora-clean-decoder-1ep \
  --lora --lora_scope decoder --epochs 1 --batch_size 1 --grad_acc 4 \
  --lr 5e-5 --dtype float32 --warmup_ratio 0.05 --log_steps 10
.build/ml-venv/bin/python Tools/ModelEval/evaluate_qwen3_asr.py \
  --manifest Tools/DictationBench/fixtures/seed/manifest.json \
  --models .build/m3-output/lora-clean-decoder-1ep/merged \
  --out-dir /tmp/vocca-m3-eval-final
```
