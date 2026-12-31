# Recording kit — owned technical speech corpus

For **consenting speakers only**. Read `docs/planning/own-speech-model/data/2026-12-30-owned-technical-corpus-plan.md`
first. Do not scrape YouTube or use all-rights-reserved audio.

## What is here

- `session_30min.txt` — **the ready-to-read session**: 12 sections × 24 lines (~30 min at a
  natural pace with 1–2 s pauses), grouped by scenario. Record the whole thing as ONE audio
  file, with 1–2 s pauses between lines and ~5 s between sections.
- `session_30min.jsonl` — machine-readable mapping of those 288 lines (sections, scenarios,
  transcripts) for later alignment/import.
- `holdout_15min.txt` / `holdout_15min.jsonl` — fresh **held-out** sentences (7 sections ×
  24 = 168 lines, ≈15–18 min), intentionally different from `session_30min`. Record as one
  file later for evaluation only; never use it for training.
- `prompts.json` — 40 technical/everyday/formatting prompts across `coding`, `harness-skill`,
  `jargon`, `everyday`, `short`, `format` (short/ad-hoc sessions).
- `consent_form_template.md` — release template (not legal advice; counsel should review).
- `clips.template.jsonl` — one-line-per-clip metadata example for the bundle importer.

## Steps per speaker

1. Print/sign the consent form (keep it outside git with the private corpus).
2. For a ~30–40-minute session, open `session_30min.txt` and record **one single audio file**
   containing all 12 sections, pausing 1–2 seconds between numbered lines and ~5 seconds
   between sections. If you want 45–60 min, continue with a second pass in the same file after
   a 10-second pause. For shorter ad-hoc sessions, read `prompts.json` over several passes.
   Include at least one quiet pass and one slightly noisy pass if possible. Any format is fine
   (`.m4a`, `.wav`, etc.); we convert, segment and align before import.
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

If you only have the founder/first speaker so far, add `--allow-train-only` to build a private
training shard; add a speaker-disjoint `eval` speaker and re-import before benchmarking.

5. Validate with the DictationBench validator:

```bash
PYTHONPATH=Tools/DictationBench python3 -m dictation_bench validate \
  --manifest "$HOME/VoccaPrivate/owned-tech/manifest.json"
```

The importer copies validated WAVs to `<out-dir>/audio/`, writes `manifest.json`,
`LICENSE_LEDGER.json`, and `train.jsonl` (train-split clips only; eval clips stay held out).
Raw audio and personal data must stay outside git; do not upload recordings to a GPU without
separate explicit approval.
