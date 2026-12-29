# M1: Contextual engine spike — Qwen3-ASR on MLX (2026-12-29)

**Status:** complete (verdict recorded) · **Capability:** C16 / M1 `contextual-engine-spike` ·
**Corpus:** synthetic checkout-safe seed corpus (`Tools/DictationBench/fixtures/seed/`, 13
clips / 42.5 s / 5 TTS voices, all `eval`). **This is machinery evidence on TTS audio, not an
accuracy claim about real dictation** — real private-corpus runs are still pending founder
recordings.

**Environment:** macOS 27.2.1 arm64, Apple M4 Max (32-core GPU, 36 GB unified memory);
`qwen3-asr-mlx`-family runtime `mlx-qwen3-asr` 0.4.4 (MLX 0.33.0); base weights
`mlx-community/Qwen3-ASR-0.6B-8bit` and `moona3k/mlx-qwen3-asr-1.7b-4bit` (Apache-2.0).
**Scripts:** `Tools/ModelEval/evaluate_qwen3_asr.py`,
`Tools/ModelEval/measure_qwen3_streaming.py`. **Hypotheses/reports:** raw run output in
`/tmp/vocca-m1-*`; compact summary committed as `2026-12-29-m1-summary.json`.

## Batch results (no context vs context conditions)

| Model / condition | Terms mean | WER | B-WER | U-WER | Entity recall | False-flip | Halluc. | Dumps | Final p50 ms | Final p95 ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Qwen3-ASR-0.6B-8bit / no_context | 0.0 | 0.0635 | 0.1250 | 0.0143 | 0.8182 | 0.0000 | 0.0000 | 0 | 92.8 | 129.6 |
| Qwen3-ASR-0.6B-8bit / full_context | 6.4 | 0.0238 | 0.0357 | 0.0143 | 0.9394 | 0.0000 | 0.0000 | 0 | 89.6 | 103.3 |
| Qwen3-ASR-0.6B-8bit / oracle_only | 4.2 | 0.0317 | 0.0536 | 0.0143 | 0.9091 | 0.0000 | 0.0000 | 0 | 82.5 | 101.8 |
| Qwen3-ASR-0.6B-8bit / distractors_only | 2.2 | 0.0397 | 0.0714 | 0.0143 | 0.9091 | 0.0870 | 0.1538 | 0 | 88.0 | 104.7 |
| Qwen3-ASR-0.6B-8bit / hard_distractors | 8.8 | 0.0635 | 0.1071 | 0.0286 | 0.8485 | 0.0000 | 0.0000 | 0 | 96.8 | 118.1 |
| Qwen3-ASR-0.6B-8bit / context_100 | 102.1 | 0.0238 | 0.0357 | 0.0143 | 0.9394 | 0.0000 | 0.0000 | 0 | 120.5 | 137.1 |
| Qwen3-ASR-0.6B-8bit / context_500 | 502.1 | 0.0317 | 0.0536 | 0.0143 | 0.9091 | 0.0000 | 0.0000 | 0 | 280.7 | 304.3 |
| Qwen3-ASR-0.6B-8bit / context_1000 | 1002.1 | 0.0397 | 0.0714 | 0.0143 | 0.9091 | 0.0000 | 0.0000 | 0 | 574.2 | 605.3 |
| Qwen3-ASR-0.6B-8bit / context_2000 | 2002.1 | 0.0317 | 0.0536 | 0.0143 | 0.9394 | 0.0000 | 0.0000 | 0 | 1599.1 | 1687.5 |
| Qwen3-ASR-1.7B-4bit / no_context | 0.0 | 0.0476 | 0.0893 | 0.0143 | 0.8788 | 0.0000 | 0.0000 | 0 | 115.3 | 145.0 |
| Qwen3-ASR-1.7B-4bit / full_context | 6.4 | 0.0238 | 0.0357 | 0.0143 | 0.9697 | 0.0000 | 0.0000 | 0 | 119.7 | 145.3 |
| Qwen3-ASR-1.7B-4bit / oracle_only | 4.2 | 0.0238 | 0.0357 | 0.0143 | 0.9697 | 0.0000 | 0.0000 | 0 | 117.9 | 145.4 |
| Qwen3-ASR-1.7B-4bit / distractors_only | 2.2 | 0.0317 | 0.0536 | 0.0143 | 0.9394 | 0.0000 | 0.0000 | 0 | 118.4 | 143.8 |
| Qwen3-ASR-1.7B-4bit / hard_distractors | 8.8 | 0.0397 | 0.0714 | 0.0143 | 0.9091 | 0.0000 | 0.0000 | 0 | 126.8 | 161.7 |
| Qwen3-ASR-1.7B-4bit / context_100 | 102.1 | 0.0238 | 0.0357 | 0.0143 | 0.9697 | 0.0000 | 0.0000 | 0 | 200.9 | 224.9 |
| Qwen3-ASR-1.7B-4bit / context_500 | 502.1 | 0.0238 | 0.0357 | 0.0143 | 0.9697 | 0.0000 | 0.0000 | 0 | 596.9 | 704.1 |
| Qwen3-ASR-1.7B-4bit / context_1000 | 1002.1 | 0.3571 | 0.0357 | 0.6143 | 0.9697 | 0.0435 | 0.0769 | 0 | 1293.2 | 1686.6 |
| Qwen3-ASR-1.7B-4bit / context_2000 | 2002.1 | 1.0397 | 0.0536 | 1.8286 | 0.9394 | 0.1304 | 0.2308 | 0 | 3266.9 | 4271.5 |

Runtime (process-level, per model run):

| Model | Load ms | Warmup ms | Max RSS (bytes) |
|---|---:|---:|---:|
| Qwen3-ASR-0.6B-8bit | 5031.0 | 144.0 | 1,209,532,416 |
| Qwen3-ASR-1.7B-4bit | 1089.6 | 194.7 | 1,516,699,648 |

**Reference baseline (M0 seed baseline, batch):** Parakeet WER 0.0635 / B-WER 0.1429 /
entity recall 0.8182; whisper WER 0.0714 / B-WER 0.1607 / recall 0.7576. Parakeet p50 38.3 ms.

## Streaming probe (windowed re-decode, full context, 1 s chunk)

`mlx-qwen3-asr`'s streaming is **windowed re-decode with text-prefix rollback**, not a stateful
streaming encoder. Three seed clips per model:

| Model | Clip | First partial ms | Total ms | Rewrite events | Final text correct? |
|---|---|---:|---:|---:|---|
| 0.6B-8bit | everyday-samantha | 134.3 | 303.5 | 2 | yes (Maya recovered with context) |
| 0.6B-8bit | everyday-daniel | 54.8 | 230.6 | 2 | yes |
| 0.6B-8bit | coding-samantha | 54.5 | 289.2 | 3 | yes |
| 1.7B-4bit | everyday-samantha | 163.9 | 418.6 | 2 | yes |
| 1.7B-4bit | everyday-daniel | 78.1 | 340.6 | 2 | yes |
| 1.7B-4bit | coding-samantha | 78.1 | 441.7 | 3 | yes |

Streaming metrics report partial stability 1.0 on these short clean/TTS clips and finalization
deltas of 0–4 chars; `rewrite_events` count prefix changes between chunks. This is not yet a
real-dictation streaming accuracy measurement, and the preview/final pairing with Parakeet or
Nemotron remains a product decision.

## Findings

1. **Qwen3-ASR is competitive on the seed corpus and context-capable.** 0.6B-8bit with no
   context matches Parakeet's WER (0.0635) and improves entity B-WER (0.1250 vs 0.1429);
   1.7B-4bit is better still (WER 0.0476, recall 0.8788). Both are Apache-2.0 and run locally
   on this M4 Max through MLX, at ~1.2–1.5 GB peak RSS in quantized form.
2. **Context helps when it is truthful, and can hurt when it is only distractors.** Full
   context cuts 0.6B WER from 0.0635 to 0.0238 and lifts entity recall 0.8182 → 0.9394. But
   distractors-only on 0.6B produced an 8.7% false-flip rate and 15.4% context-hallucination
   rate. That is the empirical case for M3's contextual SFT with no-context/distractor/oracle
   mixtures rather than shipping a raw dictionary prompt.
3. **Large context lists are expensive and can break generation.** 0.6B latency grows from
   ~90 ms at 6 terms to ~280 ms at 500, ~574 ms at 1000 and ~1.6 s at 2000; 1.7B-4bit degrades
   catastrophically at 1000/2000 terms (WER 0.357/1.040, false-flip 4.4%/13.0%) with runaway
   output. M2 caps at 64 entries by default; M3 should train/evaluate at realistic list sizes
   (target ≤100) and treat 500+ as stress-only. This corroborates Wispr's own dictionary-size
   finding.
4. **The context prompt format is space-separated terms** (matching the official Qwen3-ASR
   context interface); no special template is needed beyond the context string.
5. **Local runtime is fast on the seed clips** (0.6B p50 ~90–120 ms; 1.7B ~120–200 ms) and
   the MLX streaming probe reaches first partial in 55–164 ms on 1 s chunks. These are TTS/short
   clips; real dictation and longer utterances still need the M0 private corpus and M4
   real-runtime evaluation.
6. **Not evaluated in this spike:** Nemotron 3.5 ASR Streaming 0.6B / NeMo word boosting
   (the NeMo/FluidAudio training and boosting stack is not installed on the evaluation Mac;
   deferred to a dedicated spike/M3 if needed), Parakeet word boosting, real dictation corpus
   runs, and streaming error rates on real audio. Cloud BYOK providers were baselined only in
   M0's optional path and are not part of this verdict.

## Verdict (base model + runtime for M3)

- **Primary training/evaluation base for M3: Qwen3-ASR-0.6B** (Apache-2.0). It matches the
  shipped default on the seed baseline, accepts context directly, runs locally in ~1.2 GB RSS
  at 8-bit, and is the fastest iteration path. **Qwen3-ASR-1.7B-4bit is the accuracy upgrade
  target** to re-check after the 0.6B recipe works (better no-context WER/recall, ~1.5 GB RSS,
  ~1.3× latency on most seed conditions).
- **Runtime path: MLX via `mlx-qwen3-asr`** on Apple Silicon; quantized 8-bit 0.6B / 4-bit
  1.7B; its streaming is windowed re-decode (`Session.init_streaming/feed_audio/
  finish_streaming`), promising on seed clips but not yet a substitute for a native-streaming
  preview engine — M4 will pair/compare with the shipped Parakeet/Nemotron preview.
- **Context strategy:** build M2's canonical `DictationContext` (bounded 64 entries); train M3
  with contextual mixtures (no context, distractors-only, oracle+distractors, hard near-misses,
  partial oracles, list sizes 0–200) and evaluate batch + streaming separately. Do not ship a
  raw dictionary prompt without SFT.

## Reproduce

```bash
# venv (outside git): uv venv --python 3.12 .build/ml-venv && uv pip install --python .build/ml-venv/bin/python mlx-qwen3-asr
.build/ml-venv/bin/python Tools/ModelEval/evaluate_qwen3_asr.py \
  --manifest Tools/DictationBench/fixtures/seed/manifest.json --out-dir /tmp/vocca-m1
.build/ml-venv/bin/python Tools/ModelEval/measure_qwen3_streaming.py --clips 3 --out /tmp/vocca-m1/streaming-0.6b.json
```
