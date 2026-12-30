# PRD: own-speech-model

> **Program:** Vocca's own speech model and accuracy flywheel (`own-speech-model`) · **Owner:**
> aliz · **Date:** 2026-12-29 · **Status:** planned — execute one milestone at a time via
> `/vocca-next`.
> **Source:** founder planning session 2026-12-29; external research on Wispr Flow's Canto,
> Blynt's contextual post-training, Apple's frontier ASR training paper, and the Qwen3-ASR /
> Nemotron 3.5 model cards (links in §12).
> **Authority:** `docs/ROADMAP.md` **P6**; `docs/technical/CAPABILITY_ROADMAP.md` **C15–C21**;
> `CLAUDE.md` scope and guardrails; `docs/technical/ARCHITECTURE.md` (I2 zero-network default,
> H8 transport confinement); `docs/product/PRODUCT_SPEC.md`.

---

## Problem statement

Vocca's dictation quality is capped by the open models it ships. Parakeet TDT 0.6B v3 is fast
and local, but it mishears the words users care most about — names, project and file names,
coding jargon, harness skill names — and no amount of post-hoc cleanup can fix a word that was
already streamed into the focused input field. The user dictionary is a replacement pass after
ASR; it cannot influence recognition.

Wispr Flow's answer is **Canto** (Canto-1, then Canto-2): its own speech model, post-trained from
a pretrained speech/text model with supervised fine-tuning and GRPO reinforcement learning, then
context-trained so a personal dictionary and usage corrections improve recognition without
hallucinating dictionary words. Canto's advantage is not a secret algorithm — Wispr publishes the
recipe — it is **data, context training, and a real-world evaluation set**. Their Canto-2 post is
explicit: pretraining on millions of hours, SFT on audio/transcript pairs, RL with GRPO
(1 − WER reward), Entity-GRPO + attention shaping for dictionary context, corrections learned
from opt-in user edits, and evaluation on real dictation plus a challenge set of noise,
whisper, far-field, and short utterances.

For Vocca the goal is not to out-pretrain a funded cloud lab. It is to **own a speech model for
Vocca's use cases** — local-first dictation, coding/harness prompts, private project context and
personal vocabulary — that is measurably better than today's default and competitive with
Wispr-class dictation on Vocca's own benchmark. That is reachable with open-weight base models
and post-training; a from-scratch foundation model is not the first move.

**What happens if we don't do this:** Vocca stays a wrapper over whatever generic open model
ships next; accuracy gaps on personal vocabulary and coding context persist; privacy-preserving
local dictation cannot use context the way a cloud product can; and the BYOK cloud lane —
sending audio off the Mac — remains the only route to meaningfully better recognition.

---

## Program decisions

| # | Decision | Choice |
|---|---|---|
| D1 | Start from scratch? | **No.** Post-train open-weight speech models. A frontier-class from-scratch model is a multi-million-hour, multi-GPU-fleet effort; not a solo-founder first move. Revisit only at **M7**. |
| D2 | Base candidates | **Qwen3-ASR 0.6B / 1.7B** (Apache-2.0, contextual biasing, streaming/offline API, fine-tunes exist) and **NVIDIA Nemotron 3.5 ASR Streaming 0.6B** (OpenMDW-1.1, NeMo fine-tuning/word boosting). Parakeet TDT 0.6B v3 stays the shipped default until a candidate passes the gate. **M1** picks the base and runtime with a recorded verdict. |
| D3 | Default engine | **Parakeet stays the default** until a model beats it on the Vocca Dictation Bench and stays within the latency budget. The trained model ships first as an **opt-in experimental tier**; a default swap is a separate, explicit founder decision. |
| D4 | Local-first / privacy | Zero-network default is untouchable. No corpus audio, transcripts, dictionary terms, or context leave the Mac without an explicit, separate opt-in. Training corpora are not committed to git. The model download is opt-in and occurs only on a user action. |
| D5 | Context | Context is assembled **locally** from the user dictionary, the focused project, and the local harness skill catalog, bounded and ranked, secret-excluding, and never uploaded. Training contexts are synthetic mixtures built from the same format the app uses at inference. |
| D6 | Evaluation first | **M0** is the benchmark: real dictation corpus, speaker-disjoint splits, entity/context metrics, ready-to-send scoring, latency, memory. No model claim without a bench report. Public leaderboards are a sanity check, never the target. |
| D7 | Training order | **Contextual SFT before RL.** RL/GRPO only after an SFT checkpoint exists and opt-in correction data is captured. Never RL from an untested base. |
| D8 | Where training lives | Training/eval tooling is Python/ML work under `Tools/` (or a dedicated training directory) and **not shipped in the app bundle or Swift library targets**. Weights live outside git (private storage / Hugging Face release later). Licence ledger accompanies every dataset and base model. |
| D9 | User corrections | A dedicated **opt-in capture** milestone (**M5**), default **off**, local-only storage with preview/delete/export; no automatic upload and no training on default user data. |
| D10 | Scale / hosted tier | Deferred to **M7**. The local core stays free; any hosted model is an additive paid tier on the existing `ASREngine` seam, never a replacement for local. |

---

## Guardrails (do not violate)

1. **Zero network calls in the default configuration.** A new model is a normal download like
   Parakeet/Nemotron — only after explicit user action — and all existing zero-network probes
   stay green. No launch-time or idle connections.
2. **A transcript is never lost.** The experimental engine inherits the same fallback/failsafe
   rules: model missing, load failure, runtime crash, or timeout degrades to the current local
   engine and never drops or blocks the transcript.
3. **No cloud in the OSS core.** Training may use rented cloud GPUs, but the shipped app never
   calls a training service. BYOK remains the only cloud path and stays off by default.
4. **No silent data collection.** Capturing audio/transcripts/corrections for training is
   explicit opt-in, off by default, separately explained, locally inspectable/deletable, and
   never bundled with model download or updates.
5. **No secrets in context.** Context extraction excludes keys/secrets/dotfiles and never reads
   file contents; it uses names/metadata from consent-gated project scope.
6. **Honest claims.** No accuracy number is quoted without a bench report (date, corpus counts,
   split, environment, model version). Do not claim parity with Canto until a report shows it on
   Vocca's own benchmark; Canto's numbers are self-reported except where independently noted.
7. **Licence hygiene.** Every base model and dataset is logged with licence, provenance, and
   allowed use; training data must not contaminate Apache-2.0 Vocca with incompatible terms.
8. **Existing products and gates stand.** This track does not clear any P0–P5 gate; it runs as a
   founder-directed P6 research/ML track alongside them. `CLAUDE.md` scope, test floor, and
   deliberate G5 re-anchors still apply to every unit.

---

## Milestones overview

| Milestone | Slug / capability | Depends on | Status | Exit gate |
|---|---|---|---|---|
| **M0** | `dictation-bench` · C15 | — | **Shipped 2026-12-29** | Reproducible bench + initial corpus + baseline report for shipped engines + metric tests; private corpus outside git |
| **M1** | `contextual-engine-spike` · C16 | M0 | **Shipped 2026-12-29** | Recorded candidate/context/runtime report + verdict naming base model and runtime path; no default change |
| **M2** | `context-vocabulary` · C17 | M0 (parallel M1) | **Shipped 2026-12-29** | Deterministic bounded local context builder + additive seam + tests; secret/consent exclusions proven |
| **M3** | `contextual-sft` · C18 | M1, M2 | **Shipped 2026-12-29 (smoke; production gate open)** | Reproducible contextual SFT checkpoint + bench report; no-context WER not regressed; context metrics improved |
| **M4** | `experimental-model-engine` · C19 | M2, M3 | **Shipped 2026-12-29 (dev-preview)** | Opt-in experimental local engine tier integrated, tested, downloadable; Parakeet still default |
| **M5** | `correction-capture` · C20 | M0 | **Shipped 2026-12-29** | Default-off local opt-in correction capture + inspect/delete/export; no network; tests prove no files when off |
| **M6** | `grpo-post-training` · C21 | M3, M5 | **Shipped 2026-12-29 (smoke; negative/no-promotion)** | Forced-aligner/edit-grafting pipeline + GRPO/Entity-GRPO checkpoint + bench report with incremental gain |
| **M7** | Scale decision gate (deferred) | M4–M6 + data threshold | Deferred | Written go/no-go on larger model, continued pretraining, or hosted tier — no code until criteria met |

**M0 delivery note (2026-12-29):** `Tools/DictationBench` (Python stdlib harness + 18 tests),
`EngineRunner` (standalone Swift tool driving shipped Parakeet/Whisper engines), synthetic
checkout-safe seed corpus (13 clips/42.5 s), baseline report
`baselines/2026-12-29-seed-baseline.md` (+ `.json`). Real private dictation corpus still needs the
founder's recordings (the harness accepts a private manifest/root; synthetic baseline is machinery
only and not an accuracy claim).

**M1 delivery note (2026-12-29):** `Tools/ModelEval` MLX spike + streaming probe; 0.6B-8bit and
1.7B-4bit evaluated across 9 context conditions on the synthetic seed corpus. Report + compact
summary in `spikes/2026-12-29-m1-contextual-engine-spike.md` (+ `-m1-summary.json`). Verdict:
Qwen3-ASR-0.6B (Apache-2.0, MLX/8-bit) as primary M3 base, 1.7B-4bit as accuracy upgrade target;
contextual SFT required (distractor-only prompt causes false flips/hallucinations; large context
lists hurt latency/quality); Nemotron/NeMo word boosting not evaluated (runtime absent).

**M2 delivery note (2026-12-29):** `DictationContext`, `DictationContext.Entry/Source`,
`DictationContextBuilder` (`VoccaCore/DictationContext.swift`) + additive `ASREngine`
context-aware `transcribe(_:context:)` default; `ProjectVocabularyReader`
(`VoccaContext/Skills/ProjectVocabularyReader.swift`, metadata-only via `HarnessSkillFileSystem`);
`DictationContextTests` (+7, floor 3427); `ARCHITECTURE.md` amended. No composition-root wiring
and no engine consumes context yet (M4 wires the experimental engine; cleanup dictionary path
unchanged).

**M3 delivery note (2026-12-29):** `Tools/ModelTraining` generator/trainer + synthetic smoke
corpus (44 clips/220 rows, training voices disjoint from M0 seed, exact-transcript overlap check
removed) +
decoder-only LoRA SFT checkpoint + report `sft/2026-12-29-m3-contextual-sft.md` (+ summary,
manifest, ledger, train metadata). On the 13-clip M0 seed: no-context WER 0.0635→0.0556;
full-context WER 0.0238→0.0079, entity recall 0.9394→0.9697; distractor-only false-flip/halluc
0.087/0.154→0. **Smoke gate passes; production gate open** (no real/consented data; `say` TTS
weights are dev-only, not publishable). Checkpoint outside git at
`.build/m3-output/lora-clean-decoder-1ep/merged` (sha256 `fba93b67…`, 2.9 GB); M4 may integrate
only as Experimental, Parakeet stays default.

**M4 delivery note (2026-12-29, dev-preview):** `EngineCandidate/EngineTier.experimentalQwen*`,
pinned manifest (`qwen3-asr-contextual-0.6b-lora.json`), `ExperimentalModelEngine` with Parakeet
fallback and context-aware `transcribe(_:context:)`, `PythonMLXExperimentalRunner` + local
`Tools/ModelEval/transcribe_bridge.py`, Settings Speech row copy, `Scripts/provision-experimental-model.sh`,
`THIRD_PARTY_NOTICES.md`/SMOKE step 175, report `m4/2026-12-29-m4-experimental-model-engine.md`.
G5 re-anchored deliberately (`717ca0bb…` → `b4f699ed…`); tests +6; floor 3433. Real
EngineRunner SMOKE passed (3 seed clips, local bridge, experimental identity). **Limits:** no
published weights (dev-only TTS provenance), Python/MLX runtime required in dev (not bundled),
batch-only/no live partials, no UI click-through SMOKE; Parakeet remains default.

**M3/M4 follow-up (2026-12-30):** clean LibriSpeech-only SFT (2-condition + 2× no-context;
20,940 rows, 5,235 steps, 30m56s on `RAG-test` H100; no synthetic TTS) selected for the opt-in
experimental tier after held-out 300-clip test-clean WER improved 0.0208→0.0192 (no-context) and
0.0206→0.0190 (context), false-flip 0; M0 synthetic seed regressed (no-context 0.0635→0.0794,
full-context 0.0238→0.0397; recorded). Checkpoint hosted at
`haqaliz/vocca-qwen3-asr-contextual-0.6b` (Apache-2.0; sha256 `2d3d3034…`); manifest + G5
re-anchored (`1f1ba908…`→`cbb1e383…`); frozen MLX bridge (`Scripts/build-experimental-bridge.sh`)
replaces the Python venv sidecar locally; Parakeet remains default; no real/consented user
dictation data yet. Report `sft/2026-12-30-clean-open-data-sft.md`.

**Recommended execution order:** **M0 → M1 → M2 → M3 → M4 → M5 → M6** (M1/M2 are independent and
may swap if the data/ML schedule prefers; M5 can start after M0 if capture work is cheap while
M3 trains). M7 is not a build unit — do not start it before M6 and the opt-in data threshold.
**M0–M6 are shipped (M3 smoke gate; M4 dev-preview; M6 negative/no-promotion smoke); M7 is the
deferred scale decision gate — no build unit until M6 plus the opt-in data threshold.**

---

## Milestone details

### M0 — `dictation-bench`: the Vocca Dictation Bench

**Why.** Wispr's edge begins with evaluation on real dictations, not public read-speech sets.
We need a local, reproducible yardstick before touching a model: it tells us whether M3/M6
actually helped, catches regressions, and gives honest numbers for docs.

**What we build.**

- A **corpus schema + manifest validator** (checked into repo) and a **private corpus** seeded
  from the founder and consenting testers. Target: **2–5 hours at M0**, grow toward **10+ hours**
  over M0–M6. Speaker-disjoint train/eval splits; no speaker in both. Categories: everyday
  dictation, coding / Claude Code / Codex / OpenCode prompts, harness-skill invocations, short
  1–2 word utterances, noisy/quiet/whisper/far-field audio, names/project/file/dictionary terms.
- A **benchmark runner** (CLI; reuse the existing `Tests/HarnessTests/WER.swift` normalization,
  latency fixture harness, and cleanup scoring patterns where possible). It takes an engine
  adapter or recorded hypotheses and emits a Markdown + JSON report.
- **Metrics:**
  - WER (normalized, existing convention);
  - **B-WER** (oracle/context terms) and **U-WER** (all other words);
  - **entity recall** (% of oracle terms recovered), **false-flip rate** (context entries
    substituted where not spoken);
  - **context-hallucination rate** (turns with any distractor written) and **context dumps**;
  - **ready-to-send / zero-edit rate** (human or LLM judge; reported separately, methodology
    recorded);
  - **streaming:** first-partial latency, revision rate, finalization latency;
  - **runtime:** peak memory, disk footprint, load time.
- **Baselines recorded** for: Parakeet TDT 0.6B v3 (default, with live-window preview), whisper.cpp
  large-v3-turbo, optional Nemotron preview if installed, rules cleanup + user dictionary, and
  optional BYOK cloud providers (founder-run with real keys; never in CI, numbers labelled
  vendor/own run honestly).
- **Storage/privacy:** raw audio/transcripts live outside git under a configurable private root;
  only aggregate, non-identifying `baselines/` reports are committed. Tester consent recorded;
  schemas reject missing consent for non-public clips; no secrets in transcripts (redaction
  review step).

**Acceptance / exit gate (test-first).** Schema validation tests reject malformed manifests,
invalid splits, speaker leakage, missing consent, bad tags. Metric unit tests cover WER,
B-WER/U-WER, entity recall, false-flip, hallucination/dump counting, and scorer determinism.
A real run on the initial corpus produces a committed baseline report with command, date,
machine/OS, model versions, counts, and numbers. Existing app tests/zero-network probes stay
green; no app runtime change.

**Does not claim:** any model is better yet; any external leaderboard parity; any corpus size
beyond what was actually recorded.

---

### M1 — `contextual-engine-spike`: pick the base model, runtime, and context strategy

**Why.** Choosing a base model by reading model cards is how projects burn months. We need
same-corpus numbers on Vocca's bench, including the reality of Apple Silicon latency and
streaming, and a measured answer to "does inference-time context help or hallucinate?" before
committing to training.

**What we build.**

- Extend the M0 runner with **candidate engine adapters** (Python/ML tooling, outside the app):
  **Qwen3-ASR 0.6B and 1.7B** (HF Transformers / MLX; context biasing; batch and vLLM streaming
  where available) and **NVIDIA Nemotron 3.5 ASR Streaming 0.6B** (NeMo), plus Parakeet/Nemotron
  word boosting via NeMo if practical. Licences/weights are downloaded outside git.
- **Context experiments:** no context; distractors only; oracle + distractors; hard phonetic
  distractors; 100 / 500 / 1000 / 2000-entry lists; partial oracles. Report B-WER, U-WER, entity
  recall, false-flip, hallucination/dump rate, ready-to-send. Streaming evaluated separately from
  batch (a hallucinated prefix can persist across chunks).
- **Apple Silicon runtime spike:** load time, peak memory, disk size, final latency, streaming
  first-partial latency and revision rate for quantized variants (e.g. fp16 / 8-bit / 4-bit)
  versus accuracy. Explicitly verify Qwen3-ASR's streaming story on local hardware — its official
  streaming path may be a vLLM re-decode and macOS MLX ports may be batch/segment only; record
  whether a local streaming path exists or whether it must be a final-only engine paired with a
  fast preview engine.
- **Verdict doc** under `docs/planning/own-speech-model/` (or `reports/`): candidate table,
  environment, recommended base model + runtime + quantisation + training route, and licence
  notes.

**Acceptance / exit gate.** Same-corpus comparison table for every candidate; recorded metrics
and latency/memory; a founder-accepted verdict naming the M3 base + runtime. Tools checked in,
weights not; no default app behavior change; zero-network tests green.

**Does not claim:** that a candidate beats Parakeet yet; that context prompting can replace
context training (vanilla prompting can make real-audio WER worse via hallucinations — see
Blynt); that cloud or vendor numbers are reproduced.

---

### M2 — `context-vocabulary`: the local DictationContext

**Why.** Training contexts must match inference contexts, and Vocca's unique advantage over
cloud dictation is private local context: the user dictionary, the active project, and the
harness skill catalog already on the Mac. Building the canonical context now gives M3 a real
training input format and M4 an inference input.

**What we build.**

- A Foundation-free, deterministic **context model** (working name `DictationContext`): ordered,
  bounded entries with phrase text, source/provenance, optional weight; deterministic ranking;
  caps refuse never clamp. Format is canonical and serialisable for both app and training tools.
- **Sources:**
  - user dictionary entries (existing store);
  - active project vocabulary from existing active-project / context consent seams — project
    name, a small ranked set of file/directory names/identifiers, build/package names — names and
    metadata only, never file contents;
  - harness skill names/aliases from the existing local skill catalog (frontmatter-only, dictation
    only);
  - optional recent corrections only if M5 consent is on (wired later; default absent).
- **Safety:** obey existing per-app context consent; no context without consent; exclude
  dotfiles, `.env*`, key/certificate-like names and secret-looking tokens; cap length and entry
  count (small default list; large lists hurt recall — see Canto-2/Blynt); never persist beyond
  the session; never log entries; zero network.
- **Additive seam:** a context channel on the ASR wiring/candidate adapter path (default empty;
  existing engines ignore it until an experimental model consumes it). If wiring touches
  `ASREngine` or pipeline types, keep it additive and pinned by tests; update `ARCHITECTURE.md`.
- Fixture corpus of context snapshots (synthetic + redacted) for tests and M3 training-data
  construction.

**Acceptance / exit gate (test-first).** Tests prove deterministic ordering, bounds/caps, consent
denial → empty, secret/dotfile exclusion, no file-content reads, no network, and no secrets in
logs. Canonical fixture snapshots pin the format. Existing default path is byte-identical when no
context is present; zero-network and transcript-loss tests green. Docs updated for the new context
surface (internal/API, not necessarily a settings UI yet).

**Does not claim:** that current shipped engines use the context; that private context is used
for training without separate opt-in (it is not).

---

### M3 — `contextual-sft`: train the contextual checkpoint

**Why.** Vanilla dictionary prompting on real, short, noisy audio hallucinates terms even when
they were not spoken. Contextual SFT with realistic mixtures — no context, distractor-only,
oracle + distractors, hard near-misses — is the highest-leverage training step and transfers
across domains. It is the first model that can plausibly beat the default on Vocca's own terms.

**What we build.**

- **Training tooling** under `Tools/ModelTraining/` (Python; not in app targets): data prep,
  context-mixture builder, training configs, evaluation hook to the M0 bench, reproducibility
  manifest (base checkpoint, dataset hashes, licence ledger, hyperparameters, machine/GPU).
- **Data mix:** licence-audited open speech corpora (e.g. LibriSpeech/LibriHeavy, Common Voice,
  FLEURS, VoxPopuli, SPGISpeech, GigaSpeech, AMI, Earnings-22 as licences allow — recorded in
  the ledger), synthetic/augmented data (TTS + noise/volume/SpecAugment; synthetic speech is
  supplementary, not the main eval), and consented founder/tester dictations. Test split stays
  speaker-disjoint and untouched in training.
- **Contexts** produced from M2's canonical builder + synthetic entity catalogs: no context,
  distractors-only, oracle+distractors, partial oracle, phonetically similar distractors, varying
  list sizes; keep the mixture parameters configurable and recorded.
- **Training:** SFT of the M1-chosen base (LoRA and/or full fine-tune of adapter/decoder; encoder
  and model scope per M1 verdict and available compute). Checkpoint stored outside git; model card
  started.
- **Evaluation report:** base vs SFT on M0 bench — no-context WER, with-context WER/B-WER/U-WER,
  entity recall, false-flip, hallucination/dumps, ready-to-send; streaming separately; headroom
  notes. Go/no-go recommendation for M4 and a documented default-swap gate.

**Acceptance / exit gate.** Reproducible training run and checked-in configs; dataset/licence
manifest; bench report with deltas and environment; **no-context WER must not regress** versus
the base candidate (bounded tolerance agreed from M0/M1 baseline, e.g. ≤0.2 absolute), and
with-context entity recall/WER must improve without raising false-flips/hallucinations beyond the
agreed bar. If the model does not clear the bar, the report says so and M4 only proceeds as an
explicitly labelled experiment if the founder chooses — never silently shipped as a default.

**Does not claim:** parity with Canto; a fixed WER number before measured; that public benchmarks
improve.

---

### M4 — `experimental-model-engine`: ship the opt-in local tier

**Why.** A checkpoint in a bucket does not help users. This milestone turns it into a real local
engine behind the existing `ASREngine` seam, keeping Parakeet as the safe default and proving
runtime/latency/fallback on Apple Silicon.

**What we build.**

- **Runtime integration** chosen by M1: CoreML / MLX / quantised runtime for the selected model;
  if the model is final-only or too slow for live partials, pair it with the existing fast
  streaming preview engine (Nemotron/Parakeet window) and swap the final text through the
  existing live-edit reconciliation — no partial ever bypasses the injection ladder.
- **Model packaging/download:** manifest with model identity, version, size, checksum,
  licence/attribution; reuse the existing model store/download/verify machinery; download only
  on explicit user action; no network at launch or idle; download progress/cancel/remove.
- **Settings → Speech:** an **Experimental** engine row (off by default / not selected), clear
  label and model card/size/licence, switchable at session boundaries, remove model; existing
  engines remain selectable; absence/failure falls back visibly and safely.
- **Bench on the real runtime:** p50/p95 final latency, first-partial latency, revision rate,
  peak memory, disk, energy observation; update baseline report with the shipped runtime, not
  just offline tooling. SMOKE steps for real-machine run.
- **Docs:** README/Product Spec/Speech tab copy, `ARCHITECTURE.md`, model attribution in
  `THIRD_PARTY_NOTICES.md` or equivalent, release notes; zero-network default and egress audit
  unchanged. C14's broader provider/registry proof remains separate; this reuses the existing
  model store.

**Acceptance / exit gate (test-first).** Stubbed engine/runtime tests: model absent or load
failure → default engine used, transcript delivered; download/verify/switch/remove round-trip;
mid-session switch refused; experimental engine goes through the same final/cleanup/injection/
failsafe path; zero-network probes green with default and with an uninstalled experimental tier;
existing full suite/test floor adjusted deliberately. A real-machine SMOKE recording exists.
Parakeet remains default in this milestone.

**Does not claim:** default replacement; that the runtime matches offline tool numbers (report
the real runtime numbers); that weights are shipped inside the `.app` (they are a separate
opt-in download).

---

### M5 — `correction-capture`: the opt-in data flywheel

**Why.** Wispr's strongest signal is opt-in corrections from real dictations: the model learns
the words and audio conditions actual users hit, not public read speech. For Vocca this must be
built privacy-first or not at all.

**What we build.**

- **Opt-in capture** (default **off**): a separate Settings consent with plain copy naming exactly
  what is stored locally (audio clip, engine hypothesis, final/edited text, timestamp, optional
  context metadata), retention cap and per-record preview/delete. No automatic upload; no
  background recording; enabling capture does not enable any network path.
- **Correction capture design** (tech plan decides the least intrusive reliable path): capture
  the final text; where read-back is available (e.g. AX-verified fields) detect edits, otherwise
  provide a local review sheet for the user to correct the last dictation; preserve the link
  between clip audio, model output, and corrected target.
- **Local dataset store + export:** versioned schema, speaker/consent metadata, redaction/
  review, export as a bundle only by explicit user action (file picker); no cloud uploader in
  this milestone. Forced-alignment/edit-grafting prep is M6.
- **Tests/privacy proofs:** no files/dirs created when off; zero network in both states;
  delete/wipe removes audio/transcripts/metadata; logs contain no content; schema rejects
  missing consent.

**Acceptance / exit gate.** Tests prove default off → zero capture artifacts and zero network;
opt-in write/read/delete/export round-trip; UI copy pins and SMOKE flow; docs/PRODUCT_SPEC update;
existing tests green. Data is local-only; any future hosted upload is a separate founder decision.

**Does not claim:** that capture is on by default; that contributions are uploaded; that edit
detection is perfect (review fallback is explicit).

---

### M6 — `grpo-post-training`: learn from complete transcripts and corrections

**Why.** RL closes the gap between teacher-forced training and autoregressive decoding and lets us
optimise the outcomes that matter: entity recall without false flips, noisy/short audio, and
corrections. Wispr's Canto-1/Canto-2 results show GRPO + entity rewards + attention shaping and
edit-grafting are the differentiating training stages; Apple's frontier paper shows RL adds a
real but bounded gain over SFT. Do it only after M3 is solid and M5 provides data.

**What we build.**

- **Correction-data pipeline:** forced alignment (e.g. Qwen3-ForcedAligner-0.6B or chosen
  model's aligner) + edit-grafting logic that separates a likely ASR error from a rewrite/mind
  change (confidence/location/shape signals, matching Wispr's published approach) with tests for
  both cases. Build speaker-disjoint train/val splits; combine open/synthetic/consented data.
- **RL pipeline:** GRPO with `1 − WER` reward, plus Entity-GRPO-style rewards (entity recall
  bonus, false-flip penalty) and context mixtures/distractors; streaming-aware evaluation; record
  rollouts/temperature/KL/SpecAugment settings; checkpoint selection against held-out bench, not
  training loss.
- **Evaluation report:** M3 SFT vs M6 RL on the M0 bench (overall/challenge/context/streaming),
  paired bootstrap/confidence where feasible, hallucinations/dumps, ready-to-send, latency
  unchanged; model card + data provenance updated. Artifact plugs into M4's runtime path.
- **Decision gate:** promote the RL checkpoint only if it improves the bench without
  hallucination/false-flip or latency regressions; otherwise keep SFT.

**Acceptance / exit gate.** Forced-align/edit-grafting unit tests (ASR error vs rewrite);
reproducible RL config/run; bench report with incremental gain and confidence; no data/licence
ledger gaps; no app code changes (artifact-only update through M4). Update docs/status with the
measured result, including if the gain is small or negative.

**Does not claim:** that RL will match Canto; that one run is statistical proof; that RL can fix
missing data.

---

### M7 — Scale decision (deferred gate)

**Why.** Only after M6 do we know whether the local post-training path delivers enough accuracy
and whether opt-in data is accumulating. This milestone is a written decision, not code.

**Evaluate:** Vocca-bench gap to target/competitors on our segments; opt-in data volume/quality;
compute cost vs benefit of larger models / continued pretraining / distillation from bigger
teachers; a hosted "Vocca model" tier on the existing `ASREngine` seam funded by users; team and
funding capacity; licence and open-core implications.

**Exit:** written go/no-go with criteria and budget. Any larger-model work becomes its own
capability entry before it is built. The local core stays free and un-degraded.

**M6 delivery note (2026-12-29, smoke/negative):** `Tools/ModelTraining/edit_grafting.py` (+6
Python unit tests), `grpo_post_training.py` proto-GRPO (decoder LoRA, `1−WER` + entity reward,
group-relative advantage-weighted NLL), 8-step smoke checkpoint outside git
(`.build/m6-output/grpo-smoke/merged`), report `m6/2026-12-29-m6-grpo-post-training.md` +
metadata/summary. Headline conditions unchanged vs M3 SFT, slight regressions on
distractors_only/context_100, false-flips/hallucination remain 0, context_2000 stress improved;
**not promoted** — M3 SFT remains the M4 model. Limits: deterministic target/confused candidates
(not policy rollouts), forced-aligner model not run (heuristic hook + optional confidences),
synthetic TTS data only.

---

## Evaluation & data rules (cross-cutting)

- **Corpus privacy.** No raw personal audio/transcripts/context in git. Private root path via
  env/CLI; `baselines/` commits only aggregate metadata/results. Consent record required per
  speaker; redact obvious secrets before review; deletion on request.
- **Splits.** Speaker-disjoint train/eval; never tune or train on the eval set; keep a held-out
  challenge slice unexamined until final reporting. Public datasets are optional cross-checks,
  not the deliverable metric.
- **Metric reuse.** Reuse existing WER normalization in `Tests/HarnessTests/WER.swift`, cleanup
  pairwise scorer patterns, latency fixtures, and streaming evaluation conventions rather than
  inventing parallel definitions. Entity/context metrics (`B-WER`, `U-WER`, recall, false-flip,
  hallucination, dumps) follow the contextual-ASR definitions (oracle = context term actually
  said; distractor = context term not said).
- **No numbers invented.** Record machine, OS, model versions, date, quantization, corpus counts
  with every report. Report negatives.

**M5 delivery note (2026-12-29):** `CorrectionCaptureStore` (default off; `corrections/consent.json`
+ `records.json` + `recordings/<id>.wav`; edit/delete/clear/export JSONL; 200-record cap) and
`CorrectionCaptureEngine` wrapper wired through `AppBootstrap.makeResolver` (same store for
Settings); General tab section with toggle/edit/delete/export/clear copy; `SettingsBindings`
closures; tests +5; floor 3438; G5 re-anchored deliberately (`b4f699ed…` → `5f77ca4b…`). Limits:
captures raw ASR + audio (cleaned final/AX edit detection deferred), no audio playback, export to
Downloads on explicit click, no UI click-through SMOKE (written as SMOKE 176).

**M5 follow-on (2026-12-29):** `CorrectionCaptureRecord.cleanedTranscript` +
`CorrectionCaptureStore.recordDeliveredFinalText` + `CorrectionCaptureInjector` (wired in
`AppBootstrap.pipelineAssembly`) now attach the delivered cleaned final text to the latest
capture while preserving raw ASR text and manual corrections; export adds `cleaned_transcript`.
`Tools/ModelTraining/import_correction_corpus.py` (+5 Python tests) imports exported JSONL into
a consent-gated, speaker-disjoint private corpus: WAVs + DictationBench manifest + contextual
SFT rows (optional context-term mixtures) + `LICENSE_LEDGER.json`. Tests +4; floor 3442; G5
`AppBootstrap.swift` re-anchored `5f77ca4b…` → `1f1ba908…`. AX edit detection still deferred;
no real recordings collected yet.

---

## Technical considerations

- **Base/runtime:** Qwen3-ASR 0.6B/1.7B (Apache-2.0) is the natural first SFT base because it is
  context-capable, streaming/offline in its own ecosystem, and already has community fine-tunes;
  on Apple Silicon its "streaming" may be re-decode-only, so M1 verifies whether it serves as a
  final engine while Parakeet/Nemotron preview supplies live partials. Nemotron 3.5 Streaming
  0.6B (OpenMDW-1.1, released with a fine-tuning toolkit) is the streaming-first alternative.
  Parakeet stays the default comparison and fallback.
- **Training compute:** M3 can start as a small SFT/LoRA experiment on rented GPUs with a
  curated dataset; M6 GRPO is heavier (rollout generation, many candidate transcripts per
  sample). Apple's frontier paper used 64 H100s and 10M hours for a full from-scratch pipeline —
  we do post-training on an existing model, but still budget for real GPU time and data
  annotation. Do not promise a cost until M1/M3 spikes report.
- **Context hallucination/streaming:** Blynt's experiments show vanilla Qwen3-ASR with context
  hurt WER on real short/noisy audio (25.3% → 29.8%) due to context hallucinations, while
  contextual SFT reduced WER to 5.6% with 1.0% hallucinations and zero dumps; streaming can
  re-lock a hallucinated prefix. Therefore M2/M3 must train and evaluate context mixtures and
  streaming separately; post-hoc dictionary replacement is not sufficient.
- **Scoring "ready-to-send":** WER weights a name error as one word; Wispr and Voice Arena use
  zero-edit/ready-to-send as the product metric. Use a versioned human/LLM judge protocol and
  record both; do not conflate them.
- **Repository placement:** keep training/eval Python/tooling out of app targets and CI test
  floor; add only what Swift units need (context types, engine adapter, tests) to the package
  with lint/style compliance. Never commit model weights or private corpora.

---

## Risks / open questions

| Risk | Mitigation |
|---|---|
| Data volume too low to match Canto-class real-dictation accuracy | Start with curated open+synthetic+founder corpus; prove gains on vocca segments; M5 flywheel; M7 decide scale; do not promise universal parity |
| Base model can't run locally fast enough | M1 runtime spike gates base selection; keep final-only model paired with fast preview; quantisation; opt-in tier |
| Context hallucination/false flips harm UX | M2 bounds/secret exclusions; M3 context mixtures + false-flip metrics; M6 entity penalties; streaming tests |
| Privacy breach via capture/training data | Default off, local-only, preview/delete, no auto upload, zero-network tests, consent records, no raw data in git |
| Licence contamination | Licence ledger per base/dataset; review OpenMDW/Apache obligations before shipping downloads |
| Ground-truth edits noisy (rewrites vs ASR errors) | Forced aligner + edit-grafting tests; manual review fallback; M6 evaluation compares against clean references |
| Scope creep into hosted/cloud | M7 gate; local-first guardrails; core test blockers stay in CI |

**Open questions to settle inside their milestone (not blockers now):** exact training-compute
budget (M1/M3), which open datasets make the final mix (M3), runtime (M1), correction-detection
mechanism (M5 tech plan), default-adoption threshold (M3 report/founder decision), whether/how
fine-tuned weights are published (M4/M6; base licence respected).

---

## Execution via `/vocca-next`

1. Run `/vocca-next` — the planned next item is **M0 `dictation-bench`**; hand off with
   `vbf feat dictation-bench`.
2. After each unit merges, update its milestone status here and in `docs/ROADMAP.md` /
   `CAPABILITY_ROADMAP.md`; the next `/vocca-next` picks the next unshipped milestone of this
   track (M1 → M2 → M3 → M4 → M5 → M6; M1/M2 may swap; M7 is deferred).
3. Any unit that changes app behavior still follows the normal repo rules: test-first, floor
   updates, G5 re-anchors only when deliberate, zero-network and transcript-loss invariants
   green, docs updated.

---

## Sources (checked 2026-12-29)

- Wispr Flow, *Canto: a speech model built for the real world* — https://wisprflow.ai/canto
- Wispr Flow, *Canto-2: A step closer to "ready-to-send" across languages* —
  https://wisprflow.ai/canto-2
- Wispr Flow, *Best speech-to-text models compared for 2027* —
  https://wisprflow.ai/dictation-blogs/best-speech-to-text-models-compared
- Blynt, *Contextual post-training: how we reduced context hallucinations* (Dec 2026) —
  https://blynt.ai/research/contextual-post-training
- Aldeneh et al. (Apple), *How to Train a Frontier LLM-based ASR Model* (arXiv 2612.15931) —
  https://arxiv.org/html/2612.15931
- Qwen3-ASR-1.7B model card (Apache-2.0) — https://huggingface.co/Qwen/Qwen3-ASR-1.7B
- Nemotron 3.5 ASR streaming 0.6B — https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b
- NeMo word boosting — https://docs.nvidia.com/nemo-framework/user-guide/latest/nemotoolkit/asr/asr_customization/word_boosting.html
- Existing Vocca research: `reports/Streaming ASR models for Vocca.md`,
  `research_notes/Streaming ASR models for Vocca/`
