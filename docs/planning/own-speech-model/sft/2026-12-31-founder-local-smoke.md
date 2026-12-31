# Local founder-data smoke SFT — 2026-12-31

**Status:** local-only, exploratory smoke; **not promoted, not published, no GPU rented**.
Strong within-speaker holdout gain; general open-speech WER regressed. The result shows the
pipeline works but single-speaker data needs regularisation/mixing before any claim.

## Inputs

- Founder recording: `~/Downloads/recordings.m4a` (33m31s), converted/segmented/aligned into
  287 clips / 21.7 min active speech / 1,435 rows (5 context conditions each); stored privately
  under `/Volumes/Lacie/vocca/private-corpus/owned-tech/`. Missing script line removed
  (`founder-s10-l23`).
- Internal holdout: 48 clips (every 5th line, 12 sections) = within-speaker, **not
  speaker-disjoint**. Used only for this local smoke, never for a public claim.
- Base checkpoint for the smoke: clean published SFT checkpoint
  `qwen3-asr-contextual-0.6b-v1` (bf16, hosted HF `haqaliz/vocca-qwen3-asr-contextual-0.6b`).
- Training rows: 239 train clips × 5 conditions = **1,195 rows**; no audio uploaded.
- Hardware: local Apple M4 Max, MPS, torch 2.16.0, dtype float32; decoder-only LoRA r=8,
  alpha=16, dropout 0.05, 1 epoch, batch 2 × grad accum 2, lr 5e-5, warmup 0.05, seed 20261229.
  Runtime **111.5s**, 299 optimizer steps, final train loss 3.576.
- Output (private, outside git): `/Volumes/Lacie/vocca/models/owned-smoke-20261231/`.

## Evaluation (MLX `mlx-qwen3-asr`, local)

| Corpus / condition | Current clean SFT WER | Founder-only smoke WER | Mixed smoke WER | Current recall | Founder-only / mixed recall | False-flip |
|---|---:|---:|---:|---:|---:|---:|
| Founder internal holdout, no context (48 clips) | 0.1096 | 0.0299 | **0.0279** | 0.9583 | 1.0000 / 1.0000 | 0 / 0 |
| Founder internal holdout, full context (48 clips) | 0.1036 | 0.0299 | **0.0259** | 0.9792 | 1.0000 / 1.0000 | 0 / 0 |
| LibriSpeech test-clean, no context (300 clips) | 0.0193 | 0.0250 | 0.0206 | 0.9641 | 0.9542 / 0.9641 | 0 / 0 |
| LibriSpeech test-clean, full context (300 clips) | 0.0187 | 0.0244 | 0.0201 | 0.9771 | 0.9771 / 0.9739 | 0 / 0 |

- Founder holdout: founder-only and mixed WER dropped ~3.4–4.0× and entity recall reached 100%
  on the unseen scripted lines.
- General open speech: founder-only **regressed** by +0.0057 absolute (~+29% relative) WER in
  both conditions; mixing 3,024 open rows cut that to **+0.0013 / +0.0014 absolute** (~+6.7% /
  +7.5% relative) — still a regression, so **not promoted**. Latency p50 current 191/246 ms vs
  mixed 313/295 ms; RSS 1.76→3.34 GB (fp32 merged smoke vs bf16 current; bf16 export would
  reduce both).
- Interpretation: a small single-speaker LoRA overfits the founder's voice/script quickly;
  mixing with open speech and using a fresh independent recording are required before any
  public claim. This matches the planned gate: keep Parakeet default and weights local/private.

## Next experiments (no GPU required for the next step)

1. Mix founder rows with a larger open-speech subset / lower LR / early stop and re-evaluate on
   the same internal holdout + LibriSpeech regression set (see mixed run below when complete).
2. Have the founder record `recording_kit/holdout_15min.txt` (fresh 168-line, ~15–18 min script)
   as a separate session for a cleaner within-speaker held-out check.
3. Recruit one real consenting second speaker for true speaker-disjoint evaluation before
   publishing any personalized checkpoint.
4. Continue real dictation via Correction capture for the actual distribution.

## Mixed local run

A second local MPS run combined the same 1,195 founder rows with 3,024 open rows (1,008
LibriSpeech clips across 63 speakers, 2-condition + 2× no-context) = 4,219 rows, same recipe,
from the current clean SFT checkpoint. Runtime 1,291.4s (1,055 steps; 0.817 steps/s on MPS,
local input/output on the external Lacie volume), final train loss 4.717, dtype float32.
Output is private under `/Volumes/Lacie/vocca/models/owned-smoke-mixed-20261231/`.

## Decision

**Not promoted / not published.** Both local smoke runs are private experiments only; no GPU
was rented and no audio left the Mac/Lacie. Mixing open rows removed most of the general-WER
regression but not all; more open data, more founder sessions, and a fresh independent holdout
(or real second speaker) are needed before any checkpoint update. The public hosted checkpoint
remains unchanged; Parakeet remains default.

Local evaluation artifacts: `.build/evals/2026-12-31-smoke-holdout/`,
`.build/evals/2026-12-31-smoke-librispeech/`, `.build/evals/2026-12-31-smoke-holdout-all/`,
`.build/evals/2026-12-31-smoke-librispeech-mixed/`;
training logs/metadata: `.build/gpu-runs/2026-12-31-local-smoke/`.
