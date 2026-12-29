# ModelEval (M1 / C16)

Standalone ML evaluation tooling for the own-speech-model track. Nothing here ships in the
Vocca app bundle or is imported by a Swift target.

## Setup (Apple Silicon)

`mlx-qwen3-asr` is a community MLX reimplementation of Qwen3-ASR (Apache-2.0 inference code;
base weights Apache-2.0). Keep it in a local venv outside git:

```bash
uv venv --python 3.12 .build/ml-venv
uv pip install --python .build/ml-venv/bin/python mlx-qwen3-asr
```

Models download into the Hugging Face cache on first load; weights are never committed.

## Run the M1 spike

```bash
.build/ml-venv/bin/python Tools/ModelEval/evaluate_qwen3_asr.py \
  --manifest Tools/DictationBench/fixtures/seed/manifest.json \
  --out-dir /tmp/vocca-m1
```

Default models: `mlx-community/Qwen3-ASR-0.6B-8bit` and `moona3k/mlx-qwen3-asr-1.7b-4bit`.
Default context conditions: `no_context`, `full_context`, `oracle_only`, `distractors_only`,
`hard_distractors`, `context_100`, `context_500`, `context_1000`, `context_2000`.

Outputs per-run hypotheses JSON (`hypotheses/<model>__<condition>.json`), plus `summary.json` and
`summary.md` with WER/B-WER/U-WER, entity recall, false-flip/hallucination/dump counts, final
latency p50/p95, model load/warmup time and max RSS.

`context_*` conditions fill the context list from the macOS system word list (fallback built-in
list) to test dictionary-size pressure; `hard_distractors` picks near-spelling words with
`difflib` around the oracle terms. These are stress conditions, not claims about real user
dictionaries.

## Candidate notes

- Qwen3-ASR 0.6B / 1.7B: Apache-2.0, contextual-biasing prompt control, streaming/offline API.
  On this repo's MLX path the community runtime's streaming is windowed re-decode
  (`mlx_qwen3_asr.Session.init_streaming/feed_audio/finish_streaming`) — not yet evaluated here.
- Nemotron 3.5 ASR Streaming 0.6B (OpenMDW-1.1) is the streaming-first alternative; evaluating it
  needs the NeMo/FluidAudio stack and is recorded as not run in the M1 report if unavailable.
- Parakeet/Whisper batch baselines are produced by `Tools/DictationBench/EngineRunner`.
