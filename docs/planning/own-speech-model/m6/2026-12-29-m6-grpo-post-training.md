# M6: GRPO post-training — pipeline + smoke result (2026-12-29)

**Status:** pipeline shipped + smoke run recorded; **negative/no-promotion result** for the
checkpoint (M3 SFT remains the candidate for M4) · **Capability:** C21 / M6 `grpo-post-training`.

> **Honesty boundary.** This is a smoke validation of the edit-grafting + proto-GRPO machinery on
> synthetic data. No real/consented corrections were available; candidate rollouts in this smoke
> are deterministic target/confused pairs rather than policy-sampled transcripts; the optional
> Qwen3-ForcedAligner model was not downloaded/run (heuristic surface/confidence plumbing is in
> place for it). The resulting checkpoint is **not promoted** over the M3 SFT checkpoint.

## What shipped

- **Edit-grafting** (`Tools/ModelTraining/edit_grafting.py` + `tests/test_edit_grafting.py`):
  token-diff between raw hypothesis and user-corrected text; each edit span is classified as a
  likely ASR correction vs a user rewrite (small span/character similarity or low supplied
  confidence → graft; larger/paraphrase spans → reject and keep raw). Optional
  `word_confidences` input is the hook for forced-alignment confidence; the smoke path uses the
  pure heuristic. Six unit tests cover normalization mirroring, typo/name grafting, short
  false-start deletion, rejected large rewrite, low-confidence override, and mixed
  correction+rewrite (only the correction is grafted).
- **Proto-GRPO trainer** (`Tools/ModelTraining/grpo_post_training.py`): loads an SFT checkpoint,
  attaches decoder-only LoRA (r=8/α=16), builds per-row groups of candidate transcripts, scores
  each with `1 − WER` plus a 0.5-weighted entity reward (oracle recall bonus / distractor
  false-flip penalty), computes group-relative advantages, and optimizes the advantage-weighted
  NLL (`advantage * NLL` summed over the group) with gradient clipping. Saves a merged
  checkpoint and `grpo_metadata.json` (rewards/advantages/weighted loss per step).
- **Smoke run:** base `.build/m3-output/lora-clean-decoder-1ep/merged`, 4 mixture rows, 8
  optimizer steps, 2 candidates/group, lr 3e-5, float32 MPS, seed 20261229; 4.1 s training,
  checkpoint `.build/m6-output/grpo-smoke/merged` (not promoted; outside git). Metadata committed
  at `2026-12-29-m6-grpo-metadata.json`; compact eval table at `2026-12-29-m6-summary.json`.

## Smoke evaluation (same 13-clip synthetic seed, MLX float16)

| Condition | SFT WER | GRPO WER | SFT recall | GRPO recall | SFT false-flip | GRPO false-flip | SFT p50 ms | GRPO p50 ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| no_context | 0.0556 | 0.0556 | 0.8485 | 0.8485 | 0.0000 | 0.0000 | 117.3 | 112.7 |
| full_context | 0.0079 | 0.0079 | 0.9697 | 0.9697 | 0.0000 | 0.0000 | 118.6 | 111.5 |
| oracle_only | 0.0238 | 0.0238 | 0.9091 | 0.9091 | 0.0000 | 0.0000 | 117.0 | 110.2 |
| distractors_only | 0.0476 | **0.0556** | 0.8788 | **0.8485** | 0.0000 | 0.0000 | 127.5 | 117.2 |
| hard_distractors | 0.0635 | 0.0635 | 0.8182 | 0.8182 | 0.0000 | 0.0000 | 141.3 | 125.6 |
| context_100 | 0.0079 | **0.0159** | 0.9697 | **0.9394** | 0.0000 | 0.0000 | 219.3 | 146.3 |
| context_500 | 0.0159 | 0.0159 | 0.9394 | 0.9394 | 0.0000 | 0.0000 | 414.6 | 292.8 |
| context_1000 | 0.0159 | 0.0159 | 0.9394 | 0.9394 | 0.0000 | 0.0000 | 861.9 | 568.5 |
| context_2000 | 0.3889 | **0.0238** | 0.9394 | **0.9091** | 0.0870 | **0.0000** | 2346.9 | 1629.7 |

**Read:** no incremental gain on the headline conditions (no-context/full-context/oracle-only
unchanged); small regressions on defects/distractors-only and context_100; false-flip and
hallucination stayed 0; latency was slightly lower in this run; the context_2000 stress result
improved sharply but is a single tiny run and not promoted as a claim. The PRD's acceptance
allows an honestly reported negative/neutral RL result; the M6 checkpoint is **not** promoted
over M3 SFT and the M4 manifest remains pinned to the M3 checkpoint.

## Limitations / next steps before a production RL run

- Candidate rollouts must be **sampled from the policy** (temperature sampling with proper
  per-token log-probs and KL/reference regularization) rather than deterministic target/confused
  pairs; the current weighted-NLL loop is a proto-GRPO gradient check only.
- Use the **Qwen3-ForcedAligner-0.6B** (or equivalent) word timings/confidences to feed
  `graft_correction(word_confidences:)`; integrate with M5 local exports and consent.
- Use real/consented correction data + licence-audited open corpora; current smoke uses the
  dev-only TTS smoke corpus (`say`) and is not for distribution.
- Run enough steps/rows to measure deltas with confidence intervals; record a negative result as
  such (this run did).

## Reproduce

```bash
cd Tools/ModelTraining && python3 -m unittest discover -s tests -v
.build/sft-venv/bin/python Tools/ModelTraining/grpo_post_training.py \
  --model_path .build/m3-output/lora-clean-decoder-1ep/merged \
  --train_file .build/m3-data/train.jsonl \
  --output_dir .build/m6-output/grpo-smoke \
  --rows 4 --steps 8 --dtype float32
.build/ml-venv/bin/python Tools/ModelEval/evaluate_qwen3_asr.py \
  --manifest Tools/DictationBench/fixtures/seed/manifest.json \
  --models .build/m6-output/grpo-smoke/merged --out-dir /tmp/vocca-m6-eval
```
