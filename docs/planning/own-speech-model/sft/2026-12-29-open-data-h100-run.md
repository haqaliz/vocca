# Open-data GPU SFT run — Qwen3-ASR-0.6B decoder LoRA (2026-12-29)

**Status:** pipeline validated on real open speech; **not promoted** — no general-WER gain on the
held-out open set and a small no-context WER regression on the 13-clip M0 seed.

## Environment

- GPU: 1× NVIDIA H100 80GB HBM3, DigitalOcean `nyc2`, image `gpu-h100x1-base`, billed $4.41/hr.
- Software: PyTorch 2.16.0+cu132, Transformers 4.57.6, PEFT 0.22.0, qwen-asr 0.0.6.
- Base: Qwen3-ASR-0.6B (Apache-2.0), local snapshot on droplet, 1.8 GB.
- Method: decoder-only LoRA (196 target modules, 5,046,272 trainable params, 0.64%), r=8,
  alpha=16, dropout 0.05, bf16, batch 2 × grad accumulation 2, lr 5e-5 linear 5% warmup,
  1 epoch, seed 20261229.

## Data

- LibriSpeech `train.clean.100` (HF parquet mirror, CC BY 4.0), first 6,980 clips / 25.0 h
  (1–20 s clips), 63 speakers, 16 kHz mono 16-bit WAV.
- Targets sentence-cased with a trailing period; two rows per clip: `no_context` and `context`
  (one oracle term from the transcript + 3 random distractors from a transcript word pool) =
  **13,960 rows**.
- Eval: 80 held-out LibriSpeech `test-clean` clips (2 speakers, speaker-disjoint from train);
  plus the 13-clip synthetic M0 seed (`no_context` and `full_context`).

## Timing and cost

- Training wall: 00:11:46 → 00:32:32 UTC = **20m46s**; trainer `train_runtime` 1233.7s
  (20m34s), 3,490 optimizer steps = 2.829 steps/s, 11.316 samples/s, final train loss 3.944.
- Evaluation wall: **45s** (base 31.7s, SFT 13.4s).
- Droplet lifecycle: ~39m55s total (including setup, data prep, a 10-minute local rsync mistake);
  estimated cost **~$2.93** at $4.41/hr. Droplet deleted immediately after run; no GPU left running.
- Local artifact: `.build/gpu-runs/2026-12-29-main/main-out-adapter.tar.gz` (18 MB LoRA adapter),
  `train_metadata.json`, `eval_results.json`, `main_train.log`, `eval.log`. The 2.9 GB merged
  checkpoint was not copied back (DO→local transfer measured ~1.3 MB/s); it was deleted with the
  droplet and can be re-merged from base + adapter.

## Evaluation (WER after token normalization)

| Test set / condition | Base WER | SFT WER | Base entity recall | SFT entity recall |
|---|---:|---:|---:|---:|
| LibriSpeech test-clean (80 clips, 1,331 ref tokens) | 0.0240 | 0.0240 | — | — |
| M0 seed no_context (13 clips, 126 ref tokens) | 0.0635 | 0.1032 | 0.8182 | 0.7273 |
| M0 seed full_context (13 clips, 126 ref tokens) | 0.0238 | 0.0079 | 0.9394 | 0.9697 |

False-flip rate on the seed remained 0.0 for both conditions.

## Decision and limits

- **Not promoted.** Held-out open-speech WER did not improve; the synthetic seed no-context WER
  regressed (8 → 13 edits / 126 tokens), while full-context improved (3 → 1 edits). The seed is
  only 13 clips and the open eval only 80 clips, so these are directional, not precision numbers.
- The run validates CUDA training, context-row construction, evaluation, and cleanup at low cost.
- Next quality step: retune the mixture (5 context conditions, more no-context weight, include
  the M3 synthetic corpus / real corrections), evaluate on a larger held-out slice, and repeat
  with a small budget run; only promote/deploy after no-context WER holds and context metrics
  improve on held-out real data.
