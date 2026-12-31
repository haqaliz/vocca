# Owned technical speech corpus — rights, collection and ingestion plan (2026-12-30)

**Status:** plan + feasible local tooling shipped (`Tools/ModelTraining/recording_kit/`,
`Tools/ModelTraining/import_recording_bundle.py`); **no media downloaded or scraped**. ·
**Authority:** `docs/planning/own-speech-model/prd.md` (M0/M3/M5, D4/D6/D9) and Vocca's
local-first/privacy guardrails.

## Goal

Build a private, speaker-diverse, technical-software dictation corpus that Vocca can use to
train and evaluate its own contextual ASR checkpoint, without taking unlicensed media or
pretending a small corpus is a frontier foundation model.

## Hard rules

- **No YouTube scraping / no all-rights-reserved media.** Public availability is not a training
  licence. Use only (a) your own / explicitly consenting speakers' recordings, or (b) material
  with a documented licence that permits training and derivative model distribution, with a
  licence snapshot recorded in the ledger. Respect platform terms.
- **Consent before capture.** Every speaker signs the release template
  (`Tools/ModelTraining/recording_kit/consent_form_template.md`); `--consent` plus `consent: true`
  per clip is required by the importer. No minors, no confidential third-party material, no
  secrets in transcripts.
- **Raw audio, transcripts, and consent records stay outside git** under the private corpus root.
  Exports/uploads never happen automatically; GPU transfer of personal data requires explicit
  approval.
- **Speaker-disjoint splits.** No speaker may appear in more than one of `train` / `dev` / `eval`.
  For a speaker-disjoint personal eval you need at least one **additional consenting speaker**
  assigned to `eval` (or `dev`), not just held-out clips from the founder.
- **No synthetic TTS as publishable data.** macOS `say` smoke audio (M3) remains dev-only and is
  never used in a published checkpoint.
- **Honest evaluation.** Compare against Parakeet / Whisper / Qwen base on the same held-out
  clips; no accuracy claim from generated captions or from the synthetic seed.

## Source tiers

| Tier | Examples | Metadata | Notes |
|---|---|---|---|
| 1. Consented recordings (default) | Founder + consenting developers reading the recording kit or normal dictation via M5 correction capture | `source: "consent"`, per-clip `consent: true`, speaker ID, split, scenario, optional context terms | Best ownership/provenance; no third-party licence questions; supports speaker-disjoint splits |
| 2. Explicitly licensed media | CC-BY talks/podcasts or creators who grant a written licence | `source: "public"`, non-empty `license`, licence snapshot URL/hash in ledger, attribution | Need segmenting + alignment + human review; check third-party music/screen content; not implemented as an automated scraper |
| 3. Internal smoke only | macOS `say` synthetic M3 data | existing `generate_training_corpus.py` ledger | Dev/smoke only; never in published weights |

## Collection protocol (feasible now)

1. Give the speaker `Tools/ModelTraining/recording_kit/` and obtain the signed consent form.
2. Record **30–60 min** per speaker for a first pass (target **2–5 h** founder dictation before a
   publishable personal checkpoint; **10+ h** for stronger evidence). Keep a separate
   **held-out** recording (`recording_kit/holdout_15min.txt`, fresh 168-line/≈15–18 min script)
   out of training for within-speaker evaluation when no second speaker is available; label
   those results within-speaker, never speaker-disjoint:
   - Read the technical prompts in `prompts.json` at a natural pace, several passes; vary names,
     numbers and wording naturally between passes.
   - Cover all scenario tags: `coding`, `harness-skill`, `jargon`, `everyday`, `short`, `format`,
     plus one optional `noisy`/`quiet` pass.
   - Save 16 kHz mono 16-bit PCM WAV clips (e.g. `ffmpeg -i in.wav -ar 16000 -ac 1 -c:a pcm_s16le out.wav`).
   - Write/correct the transcript for each clip in `clips.jsonl` (template provided); correct
     ASR-like slips before import. Keep raw clips under a private root outside git.
3. Assign speaker splits upfront: founder/consenting developers in `train`; at least one other
   speaker in `eval` (and optionally `dev`).
4. Import and validate:

```bash
python3 Tools/ModelTraining/import_recording_bundle.py \
  --metadata <bundle>/clips.jsonl \
  --out-dir "$HOME/VoccaPrivate/owned-tech" \
  --consent
PYTHONPATH=Tools/DictationBench python3 -m dictation_bench validate \
  --manifest "$HOME/VoccaPrivate/owned-tech/manifest.json"
```

M5 correction-capture exports remain a separate, already-shipped path:
`Tools/ModelTraining/import_correction_corpus.py --export ... --consent`.

If only the first speaker is available, add `--allow-train-only` to build a private training
shard now; the ledger marks it train-only and the DictationBench validator still requires a
speaker-disjoint `eval` clip before the corpus is benchmark-valid.

### Bundle input schema (`clips.jsonl`, one JSON object per line)

```json
{
  "id": "dev-a-coding-001",
  "audio": "recordings/dev-a/dev-a-coding-001.wav",
  "transcript": "Rename the config loader and validate the merge strategy.",
  "speaker": "dev-a",
  "split": "train",
  "source": "consent",
  "consent": true,
  "scenario": ["coding"],
  "context_terms": ["config loader", "merge strategy", "Aria", "Maya"]
}
```

- `audio` is relative to the metadata file directory; paths escaping the bundle are rejected.
- `split` ∈ `train | dev | eval`; speaker leakage across splits is rejected.
- `source: "consent"` requires `consent: true` and CLI `--consent`.
- `source: "public"` requires a non-empty `license` string.
- `scenario` is a non-empty list of tags; `context_terms` is optional (oracle terms are detected
  from the transcript at training-row build time; distractors should be supplied where useful).
- `import_recording_bundle.py` validates 16 kHz mono 16-bit PCM WAVs, copies audio into
  `<out-dir>/audio/`, writes `manifest.json`, `LICENSE_LEDGER.json`, and `train.jsonl` for
  **train-split clips only** (eval clips never leak into SFT rows). Invalid input leaves no
  partial output.

## Ingestion pipeline status

| Stage | Status | Tool / note |
|---|---|---|
| Consent + metadata capture | **Shipped template/kit** | `recording_kit/consent_form_template.md`, `clips.template.jsonl`, `prompts.json` |
| WAV validation + manifest + ledger + SFT rows | **Shipped (consented/public bundle)** | `import_recording_bundle.py` (stdlib only + DictationBench validator) |
| M5 correction JSONL → private corpus | **Shipped** | `import_correction_corpus.py` |
| Long-video segmenting / diarization / forced alignment / human review UI | **Not implemented** | Only after a licensed source exists; no scraper is planned |
| Open-data baseline prep + CUDA eval | **Shipped** | `prepare_open_corpus.py`, `evaluate_cuda_checkpoint.py` |

## Benchmark / promotion gate

Every candidate checkpoint is evaluated on a held-out real dictation manifest (speaker-disjoint
where claimed) and compared to the current default and base candidates:

- **Required:** no-context WER must not regress (agreed tolerance); contextual WER and entity
  recall must hold or improve; false-flip and context-hallucination must not increase.
- **Also reported:** latency/memory on Apple Silicon, speaker/language slices, and provenance
  ledger/counts. No publication from synthetic-only or generated-caption references.
- **Default policy:** Parakeet remains default until a separate, explicit default-swap decision
  passes on the Vocca Dictation Bench; new checkpoints publish only as opt-in experimental until
  then.
- **Runtime/licence gate for public packaging:** before bundling the frozen MLX/PyInstaller bridge
  for users, finish the third-party notice/licence pass (MLX MIT, `mlx-qwen3-asr` Apache-2.0,
  `qwen3-asr-mlx` MIT, PyInstaller GPLv2+ exception, plus bundled Python/numpy/soundfile
  licences). The current model repository ships weights/card only; the public app does not bundle
  the bridge.

## Calendar targets (planning estimates, not guarantees)

Assuming 20–30 min of captured dictation per day:

- **30–60 min:** first export/ingestion smoke (2–4 days).
- **2–5 h:** first real personal fine-tune and held-out evaluation (~1–2 weeks).
- **10+ h:** stronger evidence (~3–5 weeks).
- **+1 consenting speaker (30–60 min):** one additional session, required for speaker-disjoint
  personal evaluation.

## Open questions before spending more compute

1. Will the first trusted speaker pool be founder-only or include colleagues/friends? (Need
   consent forms + speaker-disjoint eval speaker.)
2. Do we want a licensed-media ingestion path (CC-BY talks/podcasts) once a concrete source and
   licence is approved? That needs segmenting/alignment/review work.
3. Is the target a better contextual experimental checkpoint, or a funded move toward
   from-scratch/continued-pretraining scale (M7)? The latter needs a separate compute/data plan;
   do not start it on the current 25 h open corpus.
