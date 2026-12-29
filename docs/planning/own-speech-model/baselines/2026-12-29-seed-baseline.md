# Baseline: synthetic seed corpus (2026-12-29)

> **Provenance:** synthetic TTS seed corpus (`Tools/DictationBench/fixtures/seed/manifest.json`),
> 13 clips / 42.5 s / 5 TTS voices, all `split: eval`. Generated with macOS `say`; **not real
> dictation** — this records harness machinery and a baseline for comparison, not an accuracy claim
> about real users. Real dictation corpus runs go under a private root and will be recorded
> separately once recorded.
>
> **Environment:** macOS 27.2 (build from `sw_vers`), Apple M4 Max (32-core GPU), 36 GB unified
> memory. **Commands:** `swift build --package-path Tools/DictationBench/EngineRunner -c release`;
> `EngineRunner --engine parakeet|whisper --manifest Tools/DictationBench/fixtures/seed/manifest.json
> --output /tmp/vocca-bench/<engine>.json`; then `PYTHONPATH=. python3 -m dictation_bench score
> --manifest fixtures/seed/manifest.json --engine parakeet=... --engine whisper=...
> --out-dir ...`. **Model versions:** shipped manifests `parakeet-tdt-0.6b-v3` v1 and
> `whisper-large-v3-turbo` v1. Batch hypotheses only (no streaming first-partial/revision numbers
> recorded in this seed baseline).
>
> **Not measured here:** ready-to-send judge labels (`null`), cloud BYOK providers, Nemotron preview,
> and real-world dictation. **What the baseline shows already:** Parakeet misheard both TTS
> `Maya` and the harness skill names (`vocca-report` / `vocca-next`) — the exact entity failures the
> trained model and context work target; Whisper is slower with worse entity recall on this seed.

- **Corpus:** `vocca-seed-synthetic` — 13 clips, 42.5 s
- **Description:** Checkout-safe synthetic TTS seed corpus. Machinery only - not real dictation; do not quote accuracy claims from it.
- **Splits:** train=0, dev=0, eval=13

**Tags:** coding=3, dictionary=12, everyday=6, harness-skill=2, noisy=1, quiet=1, short=2

## Comparison

| Engine | Clips | WER | B-WER | U-WER | Entity recall | False-flip | Context halluc. | Dumps | Ready-to-send | First-partial p50 ms | Final p50 ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| parakeet | 13 | 0.0635 | 0.1429 | 0.0000 | 0.8182 | 0.0000 | 0.0000 | 0 | — | — | 38.3 |
| whisper | 13 | 0.0714 | 0.1607 | 0.0000 | 0.7576 | 0.0000 | 0.0000 | 0 | — | — | 583.3 |

Definitions: WER/B-WER/U-WER are micro-averaged over normalized tokens; B-WER is over oracle (context terms present in the reference) tokens, U-WER over the rest. Entity recall is recovered/total oracle phrase occurrences. False-flip = distractor phrases written / distractor phrases supplied. Context hallucination = clip rate (`clips with any distractor written / clips with distractors`). Dumps = clips writing ≥3 consecutive supplied context entries in order. Ready-to-send is the judged clip rate when labels are supplied.

## Engine: parakeet

| Slice | Clips | WER | B-WER | U-WER | Entity recall | False-flip | Context halluc. | Dumps | Ready-to-send | First-partial p50 ms | Final p50 ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| all | 13 | 0.0635 | 0.1429 | 0.0000 | 0.8182 | 0.0000 | 0.0000 | 0 | — | — | 38.3 |
| tag:coding | 3 | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0.0000 | 0.0000 | 0 | — | — | 42.3 |
| tag:dictionary | 12 | 0.0531 | 0.1224 | 0.0000 | 0.8333 | 0.0000 | 0.0000 | 0 | — | — | 38.4 |
| tag:everyday | 6 | 0.0615 | 0.1481 | 0.0000 | 0.8421 | 0.0000 | 0.0000 | 0 | — | — | 38.4 |
| tag:harness-skill | 2 | 0.2667 | 0.6667 | 0.0000 | 0.0000 | 0.0000 | 0.0000 | 0 | — | — | 36.3 |
| tag:noisy | 1 | 0.1000 | 0.3333 | 0.0000 | 0.6667 | 0.0000 | 0.0000 | 0 | — | — | 39.8 |
| tag:quiet | 1 | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0.0000 | 0.0000 | 0 | — | — | 40.2 |
| tag:short | 2 | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0.0000 | 0.0000 | 0 | — | — | 32.3 |

| Clip | WER | B-WER | U-WER | Recall | False-flip | Halluc. | Dump | Exact | Final ms | Hypothesis |
|---|---:|---:|---:|---:|---:|---|---:|---|---:|---|
| everyday-samantha | 0.1000 | 0.3333 | 0.0000 | 0.6667 | 0/3 | no | no | no | 54.5 | Please send the quarterly report to MITA before Friday afternoon. |
| everyday-daniel | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/3 | no | no | yes | 38.4 | . Remind me to call Priya about the Monday planning meeting. |
| coding-samantha | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/1 | no | no | yes | 43.3 | . Add a retry loop to the fetch user profile function and handle the timeout error. |
| coding-daniel | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/1 | no | no | yes | 42.3 | . Update the dictation bench schema validator to reject duplicate clip identifiers. |
| harness-samantha | 0.2857 | 0.5000 | 0.0000 | 0.0000 | 0/2 | no | no | no | 36.1 | . Use the Voka Report Skill bug 12. |
| harness-rishi | 0.2500 | 1.0000 | 0.0000 | 0.0000 | 0/2 | no | no | no | 36.5 | . Run the Vokannext skill for this project. |
| short-moira | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/2 | no | no | yes | 32.4 | . Deploy it now. |
| short-karen | 0.0000 | 0.0000 | — | 1.0000 | 0/2 | no | no | yes | 32.2 | . Confirm delete. |
| jargon-daniel | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/1 | no | no | yes | 38.3 | . Check the entity recall and false flip rate on the challenge set. |
| everyday-karen | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/1 | no | no | yes | 37.7 | . Schedule a review with Kai and Tessa on Thursday morning. |
| everyday-moira | 0.1538 | 0.2857 | 0.0000 | 0.6667 | 0/1 | no | no | no | 38.1 | . The quick brown fox jumps over the lazy dog near the riverbank. |
| noisy-everyday | 0.1000 | 0.3333 | 0.0000 | 0.6667 | 0/3 | no | no | no | 39.8 | . Please send the quarterly report to MITA before Friday afternoon. |
| quiet-coding | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/1 | no | no | yes | 40.2 | . Add a retry loop to the fetch user profile function and handle the timeout error. |

## Engine: whisper

| Slice | Clips | WER | B-WER | U-WER | Entity recall | False-flip | Context halluc. | Dumps | Ready-to-send | First-partial p50 ms | Final p50 ms |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| all | 13 | 0.0714 | 0.1607 | 0.0000 | 0.7576 | 0.0000 | 0.0000 | 0 | — | — | 583.3 |
| tag:coding | 3 | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0.0000 | 0.0000 | 0 | — | — | 589.4 |
| tag:dictionary | 12 | 0.0619 | 0.1429 | 0.0000 | 0.7667 | 0.0000 | 0.0000 | 0 | — | — | 582.3 |
| tag:everyday | 6 | 0.0769 | 0.1852 | 0.0000 | 0.7895 | 0.0000 | 0.0000 | 0 | — | — | 586.0 |
| tag:harness-skill | 2 | 0.2000 | 0.5000 | 0.0000 | 0.0000 | 0.0000 | 0.0000 | 0 | — | — | 567.0 |
| tag:noisy | 1 | 0.1000 | 0.3333 | 0.0000 | 0.6667 | 0.0000 | 0.0000 | 0 | — | — | 583.6 |
| tag:quiet | 1 | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0.0000 | 0.0000 | 0 | — | — | 605.8 |
| tag:short | 2 | 0.2000 | 0.3333 | 0.0000 | 0.5000 | 0.0000 | 0.0000 | 0 | — | — | 555.4 |

| Clip | WER | B-WER | U-WER | Recall | False-flip | Halluc. | Dump | Exact | Final ms | Hypothesis |
|---|---:|---:|---:|---:|---:|---|---:|---|---:|---|
| everyday-samantha | 0.1000 | 0.3333 | 0.0000 | 0.6667 | 0/3 | no | no | no | 883.2 |  Please send the quarterly report to myya before Friday afternoon. |
| everyday-daniel | 0.1000 | 0.3333 | 0.0000 | 0.6667 | 0/3 | no | no | no | 569.7 |  Remind me to call CRIO about the Monday planning meeting. |
| coding-samantha | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/1 | no | no | yes | 583.3 |  Add a retry loop to the Fetch User Profile function and handle the timeout error. |
| coding-daniel | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/1 | no | no | yes | 589.4 |  Update the Dictation Bench Schema Validator to reject duplicate clip identifiers. |
| harness-samantha | 0.2857 | 0.5000 | 0.0000 | 0.0000 | 0/2 | no | no | no | 566.7 |  Use the VOCA report skill bug 12. |
| harness-rishi | 0.1250 | 0.5000 | 0.0000 | 0.0000 | 0/2 | no | no | no | 567.2 |  Run the Woken Next skill for this project. |
| short-moira | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/2 | no | no | yes | 556.4 |  Deploy it now. |
| short-karen | 0.5000 | 0.5000 | — | 0.0000 | 0/2 | no | no | no | 554.4 |  Confirm delayed. |
| jargon-daniel | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/1 | no | no | yes | 581.4 |  Check the entity recall and false flip rate on the challenge set. |
| everyday-karen | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/1 | no | no | yes | 588.4 |  Schedule a review with Kai and Tessa on Thursday morning. |
| everyday-moira | 0.1538 | 0.2857 | 0.0000 | 0.6667 | 0/1 | no | no | no | 607.1 |  The quick brown fox jumps over the lazy dog near the riverbank. |
| noisy-everyday | 0.1000 | 0.3333 | 0.0000 | 0.6667 | 0/3 | no | no | no | 583.6 |  Please send the quarterly report to MyHia before Friday afternoon. |
| quiet-coding | 0.0000 | 0.0000 | 0.0000 | 1.0000 | 0/1 | no | no | yes | 605.8 |  Add a retry loop to the Fetch User Profile function and handle the timeout error. |
