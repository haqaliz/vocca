# Dictation Bench (M0 / C15)

Evaluation harness for the P6 own-speech-model track. It scores any engine's hypotheses against a
corpus manifest and reports error, entity/context-behaviour, latency and memory-friendly metrics.

The **private real-dictation corpus lives outside this repository** (raw personal audio/transcripts
must never be committed). The checked-in `fixtures/seed/` corpus is **synthetic macOS `say` TTS**
added purely so the machinery is runnable and testable on a fresh checkout. Do not quote accuracy
claims from the synthetic seed corpus; record only real-corpus runs as product evidence.

## Quick start

```bash
cd Tools/DictationBench
PYTHONPATH=. python3 -m unittest discover -s tests -v
PYTHONPATH=. python3 -m dictation_bench validate --manifest fixtures/seed/manifest.json
```

Score one or more hypothesis files:

```bash
PYTHONPATH=. python3 -m dictation_bench score \
  --manifest fixtures/seed/manifest.json \
  --engine parakeet=/tmp/vocca-bench/parakeet.json \
  --engine whisper=/tmp/vocca-bench/whisper.json \
  --out-dir /tmp/vocca-bench/report
```

`score` writes `report.md` and `report.json`. It requires a hypothesis object for **every** clip id
in the manifest and rejects extra ids (a missing clip is an error, never a silent partial run).

## Manifest contract (`schema_version: 1`)

```json
{
  "schema_version": 1,
  "name": "my-corpus",
  "description": "...",
  "clips": [
    {
      "id": "unique-clip-id",
      "audio": "audio/clip.wav",
      "transcript": "The human reference transcript.",
      "speaker": "speaker-a",
      "split": "eval",
      "source": "consent",
      "consent": true,
      "scenario": ["everyday", "coding"],
      "context_terms": ["Maya", "Priya", "quarterly"],
      "duration_seconds": 3.2
    }
  ]
}
```

Validation refuses malformed manifests loudly: invalid/duplicate ids, absolute or `..` audio paths,
missing files, non-16 kHz/mono/16-bit WAVs, empty transcripts, invalid split/source, missing
license for `synthetic`/`public`, missing `consent: true` for `source: "consent"`, duplicate context
terms, speaker leakage across splits, and a manifest with no `eval` clip.

- `source`: `synthetic` (license required), `public` (license required), or `consent` (explicit
  `consent: true` required).
- `split`: `train` / `dev` / `eval`; no speaker may appear in more than one split.
- `context_terms`: the dictionary/context entries supplied to the model for that clip. Oracle terms
  are those whose normalized phrase appears in the reference transcript; the rest are distractors.
- `scenario`: free-form tags used for per-slice reporting (`everyday`, `coding`, `harness-skill`,
  `short`, `noisy`, `quiet`, `dictionary`, …).

## Metrics (definitions)

- **WER**: token Levenshtein distance / reference token count, micro-averaged over the slice.
  Token normalization mirrors `Tests/HarnessTests/WER.swift`: lowercase, split on anything that is
  not a letter or apostrophe (so digits/punctuation are separators).
- **B-WER / U-WER**: B-WER is edit errors anchored to oracle reference tokens / oracle token count;
  U-WER is all remaining edit errors (including insertions) / non-oracle reference token count.
- **Entity recall**: recovered oracle phrase occurrences / total oracle phrase occurrences.
- **False-flip rate**: distractor phrases written in the hypothesis / distractor phrases supplied.
- **Context hallucination rate**: clips with at least one distractor written / clips with at least
  one distractor supplied.
- **Context dumps**: clips whose hypothesis contains ≥3 consecutive supplied context entries in the
  supplied order as contiguous normalized tokens.
- **Exact match / ready-to-send**: normalized exact token match; `ready_to_send` is an optional
  boolean per hypothesis from a human/LLM judge — if no clip has a label, the rate is `null` (never
  invented).
- **Latency**: optional `first_partial_ms`, `final_ms`, `load_ms`, `revision_count` per hypothesis;
  p50/p95 use linear interpolation; `load_ms` is taken from the first clip carrying it.

## Hypothesis file contract

```json
{
  "engine": "parakeet-tdt-0.6b-v3",
  "engine_version": "optional",
  "load_ms": 123.4,
  "hypotheses": [
    {"id": "clip-id", "text": "engine output", "final_ms": 42.0,
     "first_partial_ms": 120.0, "revision_count": 2, "ready_to_send": true}
  ]
}
```

A mapping keyed by clip id is also accepted. `EngineRunner` emits the list form.

## Running the real shipped engines (`EngineRunner`)

`EngineRunner` is a standalone Swift package (not a root package target) that drives
`ParakeetEngine`/`WhisperCppEngine` over a manifest and writes the hypothesis JSON. It uses the
models already installed under `~/Library/Application Support/Vocca/models` (or `--models-root`).

```bash
swift build --package-path Tools/DictationBench/EngineRunner -c release
Tools/DictationBench/EngineRunner/.build/release/EngineRunner \
  --engine parakeet \
  --manifest Tools/DictationBench/fixtures/seed/manifest.json \
  --output /tmp/vocca-bench/parakeet.json
Tools/DictationBench/EngineRunner/.build/release/EngineRunner \
  --engine whisper \
  --manifest Tools/DictationBench/fixtures/seed/manifest.json \
  --output /tmp/vocca-bench/whisper.json
```

The engine loads once per process; `final_ms` measures `transcribe(_:)` per clip. Streaming
first-partial metrics are not emitted by this batch runner (they are optional fields for future
streaming runners).

## Regenerating the synthetic seed corpus

```bash
python3 Tools/DictationBench/generate_seed_corpus.py
```

Requires macOS `say`. The output manifest is validated by the unit tests. This corpus is TTS
stand-in only — real dictation recordings belong in a private root referenced via `--root` /
`--manifest` and never in git.
