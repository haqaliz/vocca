# Recording kit — owned technical speech corpus

For **consenting speakers only**. Read `docs/planning/own-speech-model/data/2026-12-30-owned-technical-corpus-plan.md`
first. Do not scrape YouTube or use all-rights-reserved audio.

## What is here

- `prompts.json` — 40 technical/everyday/formatting prompts across `coding`, `harness-skill`,
  `jargon`, `everyday`, `short`, `format`.
- `consent_form_template.md` — release template (not legal advice; counsel should review).
- `clips.template.jsonl` — one-line-per-clip metadata example for the bundle importer.

## Steps per speaker

1. Print/sign the consent form (keep it outside git with the private corpus).
2. Record 30–60 minutes total: read `prompts.json` naturally over several passes, varying names,
   numbers and wording; include at least one quiet pass and one slightly noisy pass if possible.
   Save 16 kHz mono 16-bit PCM WAV clips (example:
   `ffmpeg -i raw.wav -ar 16000 -ac 1 -c:a pcm_s16le clip.wav`).
3. Write a `clips.jsonl` (copy the template): one row per clip with `id`, relative `audio` path,
   verified `transcript`, `speaker`, `split`, `source` (`consent` or `public`), `consent: true`
   for consent clips, `scenario` tags, optional `context_terms` (oracle + useful distractors).
   Keep one speaker entirely in one split: `train` for training speakers; at least one
   **different** speaker in `eval` for speaker-disjoint evaluation.
4. Import:

```bash
python3 Tools/ModelTraining/import_recording_bundle.py \
  --metadata <bundle>/clips.jsonl \
  --out-dir "$HOME/VoccaPrivate/owned-tech" \
  --consent
```

5. Validate with the DictationBench validator:

```bash
PYTHONPATH=Tools/DictationBench python3 -m dictation_bench validate \
  --manifest "$HOME/VoccaPrivate/owned-tech/manifest.json"
```

The importer copies validated WAVs to `<out-dir>/audio/`, writes `manifest.json`,
`LICENSE_LEDGER.json`, and `train.jsonl` (train-split clips only; eval clips stay held out).
Raw audio and personal data must stay outside git; do not upload recordings to a GPU without
separate explicit approval.
