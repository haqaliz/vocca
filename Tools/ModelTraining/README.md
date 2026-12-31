# ModelTraining (M3 / C18)

Contextual-SFT tooling for the own-speech-model track (P6/M3). Python/ML only — nothing here is
imported by or bundled with the shipped app. Weights and generated audio live outside git.

## Data

`generate_training_corpus.py` builds a deterministic synthetic smoke corpus with **training
voices disjoint from the M0 seed eval voices** (Fred, Tessa, Eddy, Flo, Grandma, Grandpa vs
Samantha, Daniel, Rishi, Moira, Karen), 44 utterances and five context-mixture rows each
(`no_context`, `oracle_only`, `oracle_plus_distractors`, `distractor_only`, `partial_oracle`) =
220 JSONL rows.

```bash
python3 Tools/ModelTraining/generate_training_corpus.py --out-dir .build/m3-data
```

**Licence ledger:** the generated smoke audio uses macOS `say` TTS and is **development/smoke
only — not cleared for distributable model weights** (`LICENSE_LEDGER.json`). A release/published
model requires licence-audited open corpora plus explicitly consented dictation data; the
training script accepts any JSONL rows in the same shape so those can be swapped in.

## Train (contextual SFT)

The training script follows Qwen3-ASR's published SFT recipe
(`QwenLM/Qwen3-ASR/finetuning/qwen3_asr_sft.py`, Apache-2.0) with a LoRA option and `--max_steps`
for local smoke runs. Create the venv outside git:

```bash
uv venv --python 3.12 .build/sft-venv
uv pip install --python .build/sft-venv/bin/python \
  torch transformers peft datasets librosa soundfile qwen-asr accelerate
.build/sft-venv/bin/python Tools/ModelTraining/train_contextual_sft.py \
  --model_path Qwen/Qwen3-ASR-0.6B \
  --train_file .build/m3-data/train.jsonl \
  --output_dir .build/m3-output/lora-run \
  --lora --max_steps 30 --batch_size 1 --grad_acc 4 --lr 2e-4
```

`--max_steps`/`--lora` keep a local smoke run feasible; a production run uses full or larger
LoRA runs with licence-audited data. On a rented CUDA GPU pass `--device cuda --dtype bfloat16`
(`--device auto` now selects CUDA before MPS). Merged inference checkpoints are saved under
`<output_dir>/merged` with the base config/tokenizer files copied so `mlx_qwen3_asr` can load
them locally.

## Import real correction-capture exports

`import_correction_corpus.py` converts M5 correction-capture JSONL (from **Settings → General →
Export corrections**) into a private corpus under `--out-dir`: validated 16 kHz mono 16-bit WAVs,
a DictationBench `manifest.json`, contextual-SFT `train.jsonl`, and `LICENSE_LEDGER.json`.

```bash
python3 Tools/ModelTraining/import_correction_corpus.py \
  --export "$HOME/Downloads/Vocca-corrections-<timestamp>.jsonl" \
  --out-dir .build/private-corpus \
  --speaker founder --split eval --consent \
  --scenario dictation --context-terms "Aria,Maya,Priya,Friday"
```

`--consent` is required; outputs stay local (keep the private root outside git). The importer
is idempotent on re-import, enforces speaker-disjoint splits, rejects invalid WAVs loudly, and
uses `--context-terms` to build oracle/distractor context mixtures (oracle terms are detected
from the corrected transcript).

Run the Python tests:

```bash
cd Tools/ModelTraining && python3 -m unittest discover -s tests -v
```

## Owned technical recordings (consent-gated)

The owned-corpus plan and rights/promotion rules are in
`docs/planning/own-speech-model/data/2026-12-30-owned-technical-corpus-plan.md`.
`Tools/ModelTraining/recording_kit/` holds 40 technical/everyday recording prompts, a
ready-to-read 12-section `session_30min.txt`, a fresh 7-section `holdout_15min.txt` for
held-out evaluation (never train on it), a consent release template (not legal advice), a
metadata template, and speaker instructions.

```bash
python3 Tools/ModelTraining/import_recording_bundle.py \
  --metadata <bundle>/clips.jsonl \
  --out-dir "$HOME/VoccaPrivate/owned-tech" \
  --consent
PYTHONPATH=Tools/DictationBench python3 -m dictation_bench validate \
  --manifest "$HOME/VoccaPrivate/owned-tech/manifest.json"
```

The bundle importer requires `--consent` plus `consent: true` per consent clip (or a non-empty
`license` for `source: "public"`), validates 16 kHz mono 16-bit PCM WAVs and speaker-disjoint
splits via the DictationBench schema, copies audio under the private root, and writes
`manifest.json`, `LICENSE_LEDGER.json`, and `train.jsonl` for train-split clips only. Invalid
input leaves no partial output. Raw recordings and transcripts stay outside git; no scraping or
upload is performed. Before a speaker-disjoint `eval` speaker exists, pass `--allow-train-only`
to build a private training shard; the ledger marks it train-only and `dictation_bench validate`
will still refuse it as a benchmark manifest until an eval speaker is added.

## Open-data corpus + CUDA evaluation

`prepare_open_corpus.py` builds a reproducible, speaker-disjoint LibriSpeech open-data corpus
from the Hugging Face parquet mirror (CC BY 4.0): 16 kHz mono WAVs, `train.jsonl` with
`no_context` + oracle/distractor context rows, an eval JSONL, `stats.json`, and
`LICENSE_LEDGER.json`. Raw data stays under `--out-dir` outside git.

```bash
.build/sft-venv/bin/python Tools/ModelTraining/prepare_open_corpus.py \
  --out-dir .build/private-corpus/open/librispeech-25h \
  --train-shards 4 --target-hours 25 --eval-clips 300 --conditions five \
  --repeat-no-context 2
```

`--conditions two` emits the minimal `no_context` + `context` pair; `--conditions five`
emits the full M3 mixture (`no_context`, `oracle_only`, `oracle_plus_distractors`,
`distractor_only`, `partial_oracle`). `--repeat-no-context N` duplicates only the
`no_context` rows (default 1) to protect no-context performance; versioned row ids keep
duplicates distinct.

On a CUDA GPU run training with `--device cuda --dtype bfloat16` (see above), then evaluate
base vs merged checkpoint. The evaluator reports held-out `clean` WER plus `clean_context`
(oracle/distractor prompts derived deterministically from the eval transcripts), and the M0
seed no-context/full-context conditions:

```bash
python Tools/ModelTraining/evaluate_cuda_checkpoint.py \
  --base /root/vocca/Qwen3-ASR-0.6B \
  --candidate /root/vocca/main-out/merged \
  --eval-clean /root/vocca/data/main/eval/eval_clean.jsonl \
  --seed-manifest /root/vocca/seed/manifest.json \
  --out /root/vocca/eval_results.json
```

Reports:
- 2026-12-29 first open-data H100 run (not promoted):
  `docs/planning/own-speech-model/sft/2026-12-29-open-data-h100-run.md`.
- 2026-12-30 clean run and selection (2-condition + 2× no-context; hosted experimental
  checkpoint and frozen bridge): `docs/planning/own-speech-model/sft/2026-12-30-clean-open-data-sft.md`.

## Evaluate

Use `Tools/ModelEval/evaluate_qwen3_asr.py` on the M0 Dictation Bench manifest with
`--models <path-to-merged-checkpoint>`, and compare against the base model run recorded in
`docs/planning/own-speech-model/spikes/2026-12-29-m1-contextual-engine-spike.md`.
