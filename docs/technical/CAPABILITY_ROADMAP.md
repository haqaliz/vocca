# Vocca: Capability Roadmap

The phase plan in [`docs/ROADMAP.md`](../ROADMAP.md) says *what we're proving and when*. This document is the layer beneath it: the **sequenced, one-at-a-time backlog of capabilities** that actually get built, each one independently shippable and each one leaving Vocca more capable than before.

Everything here stays inside the locked scope — macOS only, local Kokoro TTS, fully open-source core, dictation before assistant, no cloud in the OSS core. See the guardrails at the end.

---

## How to read this

- Capabilities are labelled **C1 … C21** in build order. Each is **independently shippable**: it can be merged, released, and used on its own, and nothing after it is required for it to be worth having. **C15–C21 are the P6 model track** (`docs/ROADMAP.md` P6, `docs/planning/own-speech-model/prd.md`), a founder-directed ML/data track that runs alongside product hardening and never clears a P0–P5 gate.
- **Phase tags** map each capability to `ROADMAP.md`. Windows are sequencing guidance, not commitments — real user pull reorders freely.
- Every capability is built **test-first**. Each one names its acceptance as a test we write before the code.
- Every capability names its **pluggable seam** — the interface it establishes or extends — because the seams are what let a better local model, a community contribution, or the future hosted model slot in without a rewrite.

### The single framing

Two invariants govern every capability below, and any capability that violates one is wrong regardless of how useful it seems:

1. **A transcript is never lost.** Every path terminates somewhere the user can recover their words.
2. **The default path makes zero network calls.** Egress is opt-in, badged at the point of use, and never silent.

Beyond those, each capability either makes the loop *more reliable* (injection, engines, failsafes), makes it *feel faster* (warm start, streaming, speculative ASR), or makes it *do more* (voice loop, context, actions). A better base model should make each of these stronger, never redundant — because our value is the integration, not the checkpoint.

### The seam discipline

**A seam with one implementation is not a seam; it's an assertion.** Every interface below ships with **at least two real implementations** before we claim it's pluggable. This is not architectural vanity — it is the only honest test that the later hosted model can slot in, and it's the first thing a skeptical contributor will check.

---

## C1. Audio capture + global hotkey · P0, week 1

**Why it matters.** This is the front door. If the hotkey is flaky or a session gets stuck recording, nothing downstream can rescue it — and a mic that stays hot without the user knowing is a privacy failure in a tool whose entire pitch is privacy.

**What we build:**
- A global `⌥Space` hotkey via a `CGEvent` tap, with key-down starting capture and key-up ending it. **No VAD or endpointing in P0** — in hold-to-talk the user's finger is the endpointer, so "it cut me off mid-sentence" is structurally impossible. Hold-to-talk is the default and **a toggle alternative ships alongside it**, as one configuration of the same state machine: `PRODUCT_SPEC.md:257` makes that an accessibility requirement rather than a preference. Toggle has no physical fact behind it, so it keeps the ceiling, the tap-disabled stop and the system triggers, and is bounded by the ceiling alone in the case where its stopping press is never seen — see `docs/planning/audio-capture-hotkey/session-lifecycle/spec.md`.
- `AVAudioEngine` capture at the ASR's native sample rate (16 kHz mono), into a ring buffer sized for a bounded maximum utterance.
- A floating always-on-top SwiftUI widget: idle pill → live waveform while recording → spinner while transcribing → collapse.
- **Hard session invariants:** capture cannot outlive key-up; a lost key-up event (app switch, sleep, hotkey stolen) triggers a watchdog that ends the session cleanly rather than recording indefinitely.
- Microphone permission requested with copy that says what we do and don't do with audio.

**Acceptance (test-first):** A scripted harness fires 100 synthetic key-down/key-up pairs at varying durations (80 ms to 60 s) and asserts exactly 100 sessions started, 100 ended, zero overlapping, zero orphaned. A separate test kills the key-up mid-session and asserts the watchdog closes capture within its timeout. Buffer contents are asserted against known-length fixtures, so a sample-rate or channel-count regression fails loudly.

**Pluggable seam:** `AudioCapture` — yields `AudioBuffer` chunks and a session lifecycle. Establishing it now means the P3 streaming/full-duplex capture is a second implementation rather than a rewrite of the hot path.

**Dependencies:** none. This is the first brick.

*(Amended by the `hotkey-rebinding` unit, 2026-08-30: **M10 "Rebindable hotkey" shipped**, closing
the last unbuilt must-have of the C1 PRD and the recorded mitigation for risk **C1-E** —
`⌥Space` is Alfred's default and a common Raycast binding, so the chord was never Vocca's to
assume. `⌥Space` is now the shipped default rather than the only option: it is persisted,
rebindable from Settings → General without a restart, and a rebind is refused while a session is
in flight. Single-key bindings are permitted from a named safe set, which is what
`PRODUCT_SPEC.md:322` means by "for users who can't hold chords". Note the limit the mitigation
does **not** reach: no API enumerates hotkeys another process registered, so the two apps C1-E
names are structurally invisible — rebinding lets a user move off a collision Vocca cannot
detect.)*

---

## C2. Local ASR behind `ASREngine` · P0, week 2

**Why it matters.** This is the capability the whole product is named after. It also has to be the *fastest credible option*, because latency is one of the two make-or-break battles and ASR owns most of the budget.

**What we build:**
- The `ASREngine` protocol: `transcribe(AudioBuffer) async throws -> Transcript`, where `Transcript` carries text, per-segment timings, a confidence signal where the engine exposes one, and the engine identity that produced it.
- **Parakeet TDT 0.6B v3 via [FluidAudio](https://github.com/FluidInference/FluidAudio)** as the first implementation — CoreML on the Apple Neural Engine. Chosen for RTF ~0.042 on M4 (~24× realtime), a ~2 GB unified-memory floor, 25 European languages with automatic detection, and ANE offload that keeps power draw low enough for all-day use.
- Model download-on-first-run with a progress UI, integrity verification, and a resumable transfer. Models live in Application Support, not in the bundle, so the app download stays small.
- Warm-model residency: the engine loads **once, at first use**, and stays resident — the
  first use is allowed to be slow. Launch preload ("first dictation after launch is not the
  slow one") is **C7's** deliverable, measured against the 20%-of-steady-state metric there.
  *(Amended by the `local-asr` capability: the earlier wording promised the C7 outcome with
  only a load-once mechanism, which cannot deliver it.)*

**Acceptance (test-first):** Fixed audio fixtures (clean speech, accented speech, background noise, a 60-second utterance, a 200 ms utterance) transcribe to expected text within a WER tolerance, **with the network interface down** — the offline assertion is part of the test, not a manual check. A test asserts the engine reports its identity in the `Transcript`, so downstream code can never silently attribute output to the wrong engine.

**Pluggable seam:** `ASREngine`. **This is the seam the hosted tier slots into.** A hosted provider is added alongside the local ones — never in place of them.

**Dependencies:** C1.

---

## C3. Second ASR engine — whisper.cpp · P0, week 2

**Why it matters.** Two independent reasons, and either alone would justify it. First, **it proves the seam is real** — the single most important structural claim in the project, and the one a contributor or an acquirer will test first. Second, it is genuine insurance: Whisper has roughly four production-ready inference paths on Apple Silicon (whisper.cpp, WhisperKit, MLX-Whisper, faster-whisper) against Parakeet's one-to-two community ports. That ecosystem gap is measured in years, and being stranded on a single unmaintained CoreML port is a real failure mode for a project that intends to be around a while.

**What we build:**
- **whisper.cpp large-v3-turbo** behind the same `ASREngine` protocol, via a thin C interoperability bridge, Metal-accelerated.
- Engine selection in settings, switchable without restart, with an honest description of the tradeoff (Parakeet: faster; Whisper: broader language and accuracy coverage).
- A per-engine model-tier choice, so constrained machines can drop to a smaller Whisper model rather than falling off a cliff.

**Acceptance (test-first):** The **same fixture suite from C2 runs against both engines** — one test body, parameterized over implementations. Both must pass their WER tolerances. A separate test swaps the engine at runtime mid-session-boundary and asserts no caller above the seam observes anything except a different `engineIdentity` on the transcript. If adding an engine requires touching a call site, the seam has failed and the test says so.

**Pluggable seam:** `ASREngine`, now proven rather than asserted.

**Dependencies:** C2.

*(Amended by the `settings-live-controls` unit, 2026-08-29: the second bullet — "engine selection
in settings, switchable without restart" and the per-engine model-tier choice — **is built**. Five
hardcoded `EngineSelection.defaultSelection` sites now read a persisted selection; a change is
refused mid-session and applies at the next session boundary, preparing the newly selected engine
eagerly. Building it exposed that the two Whisper tiers shared one model directory and one verified
marker, which is why storage is now keyed by `EngineTier.storageID` rather than by the engine id
both tiers share. **The whisper WER run is still unexecuted** — `SMOKE_CHECKLIST.md` step 19 — so
the engine is selectable and its accuracy remains unmeasured, and the Speech tab says exactly
that.)*

---

## C4. The system-wide injection ladder · P0, week 3

**Why it matters.** This is make-or-break battle #2, and it is where the documented behavior of macOS is actively hostile. `AXUIElementSetAttributeValue` on `kAXSelectedTextAttribute` **returns success while inserting nothing** in a large class of apps — Electron, custom text views, browser-based editors. An AX-primary design therefore has a silent-data-loss failure mode: the user talks for thirty seconds, gets an empty field, and has no transcript to recover. That is the worst bug this product can have, so the ladder is built to make it impossible rather than unlikely.

**What we build — the ladder, in order:**

| Rung | Method | When |
|------|--------|------|
| 1 | AX `kAXSelectedTextAttribute` | **Only** for apps on a verified allowlist, because AX lies |
| 2 | Clipboard + synthesized ⌘V | The workhorse. Save pasteboard → set → paste → restore |
| 3 | `CGEvent` keystroke synthesis | Slow, last-ditch, for fields that refuse paste |
| 4 | **Widget failsafe** | Text held in the widget, ⌘C copies it. **Every path ends here or better** |

- **Secure Input detection** (`IsSecureEventInputEnabled`) short-circuits directly to rung 4 with an explicit message naming the reason — "this looks like a password field, press ⌘C to copy instead." An honest refusal beats a mysterious no-op.
- **Clipboard hygiene:** save → set → paste → settling delay → restore, written to tolerate clipboard managers (Raycast, Alfred, Paste, Maccy) racing us for pasteboard ownership.
- **Verification where possible:** after an AX insert, re-read the field and confirm the text arrived. If it didn't, fall through — this is precisely the check that turns AX's silent lie into a caught failure.

**Acceptance (test-first):** A UI-automation harness drives the P0 app matrix (native AppKit, Electron, browsers including Google Docs' custom editor, terminals, IntelliJ) and asserts injected text appears verbatim. **The load-bearing test is the failure path:** a fault-injection harness forces each rung to fail in sequence — including AX's *silent* failure, simulated as success-with-no-insert — and asserts that in every combination the transcript is recoverable from the widget. Transcript loss is asserted at exactly zero; there is no tolerance band on this test.

**Pluggable seam:** `TextInjector` — `inject(String, into: TargetContext) -> InjectionResult`, where the result names which rung succeeded. C8 consumes those results to build per-app strategy memory.

**Dependencies:** C1. (Independent of C2/C3 — injection is testable against canned strings before ASR exists, and should be.)

---

## C5. Deterministic cleanup + custom dictionary · P1, week 5

**Why it matters.** Most of the gap between raw ASR and text a person would have typed is mechanical: fillers, missing punctuation, capitalization, and proper nouns the model has never seen. Closing that gap with **rules costs ~0 MB and <5 ms** and keeps the default install small and the privacy promise literally true. Reaching for an LLM first would be the expensive way to solve the cheap part of the problem.

**What we build:**
- The `CleanupProvider` protocol: `clean(Transcript, context: CleanupContext) async -> String`.
- A rules implementation: filler removal (um, uh, er, like, you know — frequency-tuned, not blanket), sentence segmentation and terminal punctuation, capitalization, spoken-punctuation commands ("new line", "period"), and number/unit normalization.
- A **user dictionary**: ordered replacement rules for names, jargon, and code identifiers, with case-sensitivity and word-boundary control, editable in settings and stored as plain readable JSON the user can hand-edit or version-control.
- **The timeout policy that makes cleanup safe:** any cleanup exceeding its budget yields the *raw* transcript to the injector. Cleanup must never be able to lose or block text — it is an enhancement layer, and it is architecturally forbidden from being a failure point.

**Acceptance (test-first):** A table-driven suite of raw-transcript → expected-clean pairs covering each rule class in isolation and in combination. A dedicated test asserts a deliberately hung provider still results in the raw transcript reaching the injector within the timeout. A user-dictionary test asserts rules apply in declared order and that a rule can't corrupt text outside its match. And an **evaluation harness** runs a held-out set of real dictation samples, scoring blind pairwise preference of cleaned over raw — the number the P1 gate is judged on.

**Pluggable seam:** `CleanupProvider`. **The second seam the hosted tier slots into** — a trained cleanup/rewrite model is one more implementation behind this interface.

**Dependencies:** C2.

---

## C6. LLM cleanup — Ollama and BYOK · P1, weeks 6–7

**Why it matters.** Rules can't do tone, reflow, or intent-aware rewriting. An LLM can. The design question was never *whether* to offer it but *how to offer it without the privacy promise quietly eroding into "cloud by default because pasting an API key is easier than installing Ollama."* Hence: both rungs are opt-in, and the cloud rung is permanently, visibly badged.

**What we build:**
- **Ollama provider** behind `CleanupProvider`: model discovery, a prompt tuned for cleanup-not-creativity, streaming disabled (we need the whole result before injection anyway), and graceful degradation to rules when Ollama is absent, cold, or slow.
- **BYOK provider**: provider-agnostic endpoint + key config, stored in the Keychain, off by default.
- **The egress badge**: whenever a cloud provider is active, a persistent, non-dismissable indicator in the widget. It appears at the moment text would leave the machine, not buried in a settings panel.
- Per-mode provider selection, so a user can run rules for dictation and an LLM for the P3 assistant without one choice contaminating the other.

**Acceptance (test-first):** Provider tests run against a stubbed Ollama endpoint asserting correct request shape, timeout, and fallback-to-rules on every failure mode (absent, cold, slow, malformed response). The BYOK provider is tested against a stub asserting the key never appears in logs or crash reports. **The permanent release blocker lives here:** a test runs a full dictation cycle in the default configuration with a network interposer asserting **zero outbound connections**. This test is never relaxed, and any change that breaks it is a positioning failure, not a test failure.

**Pluggable seam:** `CleanupProvider`, now with three implementations — rules, local LLM, remote. The remote implementation is also the working proof that a hosted provider integrates cleanly.

**Dependencies:** C5.

---

## C7. Latency instrumentation, warm start, and widget-only streaming · P2, weeks 7–9

**Why it matters.** "It feels fast" is not a metric, and you cannot defend a latency budget you have never measured. This capability turns perceived latency into a number with named spans, so a regression has an address. The streaming piece then buys the *feel* of instant response — deliberately **without** injecting partial text into the target app, because revising text in someone else's field means select-back-and-replace, which breaks in Electron, terminals, and Google Docs exactly where it's least forgivable.

**What we build:**
- **Local-only** latency histograms — never transmitted, inspectable by the user — broken into capture-close, ASR, cleanup, and injection spans, so a p95 regression names its own culprit.
- **Warm start:** model resident and pre-warmed at launch and after idle, so the first dictation after launch is not an outlier.
- **Speculative ASR:** begin transcribing the buffer while the user is still speaking; finalize on key-up. Most of the ASR cost moves off the critical path, which is where the bulk of the p50 win comes from.
- **Widget-only streaming partials:** live text scrolls in the widget as the user talks. The target app stays untouched until the final, atomic injection.

**Acceptance (test-first):** A benchmark harness replays fixture audio end-to-end and asserts p50 ≤ 400 ms and p95 ≤ 800 ms for a 10-second utterance, **failing CI on regression**. A warm-start test asserts first-dictation-after-launch latency lands within 20% of steady-state. A test asserts that during streaming, **zero injection calls occur before key-up** — the guard that keeps partials out of other people's text fields permanently.

**Pluggable seam:** `ASREngine` gains an optional streaming capability, declared by the engine and degraded gracefully when absent (whisper.cpp batches; Parakeet streams). Callers never branch on engine identity.

**Dependencies:** C2, C4.

*(Amended by the `latency-instrumentation` unit, 2026-08-14: the latency-histogram half
shipped — spans, session records, the in-memory ledger, the benchmark harness with its
regression gate, and the env-gated real run. Amended by the `warm-start-streaming` unit,
2026-08-25: the warm-start launch preload is pinned and gated against the 20%-of-steady-state
bound, and the widget-only streaming *mechanism* shipped — the pipeline streaming route, the
widget-only partial sink, and the permanent zero-injection-before-final guard. What remains of
C7: the speculative pre-key-up feed, the real `supportsStreaming == true` engine adapters
(whisper.cpp batches; Parakeet streams), and re-warm-after-idle; `ARCHITECTURE.md` open
question 2 (speculative final-vs-batch equivalence) stands unmeasured. Amended by the
`speculative-asr` unit, merged 2026-09-01: **the remainder shipped** — the pre-key-up feed
(ring-drain producer, router wiring, production partial sink, terminal-complete cancellation,
sub-minimum suppression), both real streaming adapters (`supportsStreaming == true`; Parakeet
via `SlidingWindowAsrManager` on SDK defaults, whisper by repeated `whisper_full` with the
final batch-by-construction), the open-question-2 equivalence measurement as an env-gated
real-run harness (GO/NO-GO/VOID verdicts, **recorded, never gated** — the verdict table is
empty until the founder's first real run, and a NO-GO blocks claiming the latency win, never
shipping the feed), and re-warm-after-idle (5-minute idle policy behind the `EngineRewarmable`
seam). The benchmark gate's closed four-span contract deliberately stays post-key-up, named
rather than silently drifted. Amended by the `daily-use-ledger` unit, 2026-09-07: the
**"inspectable by the user"** half of this capability's first bullet is now true. The ledger's
records fold into bounded per-day aggregates persisted at
`~/Library/Application Support/Vocca/usage.json` — shape only, 30 days, clearable — and a sixth
Settings tab, **Usage**, reads them. The histogram stores bucket counts rather than percentiles,
because percentiles do not average and a window figure has to be computable; its bounds travel in
the file, so a later change to them loads empty and loudly rather than silently re-reading old
buckets as different latencies. The unit also found that the transcript-loss metric this
instrumentation exists to serve was **not computable**: `SessionOutcomeClass.failed` covered six
sites of which one lost a transcript, and `.lost` now separates them. **No gate passes** — the
numbers are recorded, never gated, and no real session has been folded on this machine.)*

---

## C8. Injection matrix + per-app strategy memory · P2, weeks 9–11

**Why it matters.** C4 built the ladder; this makes it *learn*. Retrying a rung that has failed for a given app on every single dictation is latency the user pays repeatedly for information we already have. And the matrix itself is what converts "injection works pretty well" into a defensible number — the one we publish in P5.

**What we build:**
- The P0 matrix expanded past **20 apps**, run as a semi-automated harness against each release.
- **Per-bundle-ID strategy memory:** persist which rung succeeded per app; start there next time; re-probe occasionally so an app update that fixes AX support is eventually noticed rather than permanently written off.
- Seeded defaults for known-hostile apps, so a first-time user of Google Docs doesn't pay the discovery cost.
- A user-visible per-app override, for the cases our heuristics get wrong.
- Verified coexistence with clipboard managers (Raycast, Alfred, Paste, Maccy).

**Acceptance (test-first):** The matrix harness asserts ≥95% first-method-success across the 20-app set with memory active. A memory test asserts a learned strategy is tried first on the next dictation, that a subsequent failure demotes it, and that re-probing eventually rediscovers a rung that starts working again. A clipboard test asserts pasteboard contents survive 100 consecutive dictations with a clipboard manager running.

**Pluggable seam:** `InjectionStrategyStore` — the persisted per-app policy, separated from `TextInjector` so the learning logic is testable without driving real apps.

**Dependencies:** C4.

---

## C9. Kokoro voice output · P3, week 12

**Why it matters.** The first half of the voice loop, and the first capability that isn't dictation. Kokoro is the right default not because it's the most expressive local TTS but because it's small, fast to first audio, and — uniquely among the mainstream options — **Apache-2.0 and cleanly commercially safe** (XTTS v2 is non-commercial; Chatterbox and Qwen3-TTS are heavier and aimed at cloning we don't need). For a voice loop, time-to-first-audio beats timbre.

**What we build:**
- The `SpeechSynthesizer` protocol: `speak(String) -> AudioStream`, with cancellation as a first-class operation because C10's barge-in depends on halting mid-utterance.
- **Kokoro-82M** as the first implementation, with voice selection and rate control.
- **macOS `AVSpeechSynthesizer`** as the shipped second implementation. It proves the seam and gives a zero-download fallback so a fresh install can talk before any model finishes downloading.
- Sentence-level chunking so speech begins before the full reply is synthesized.

**Acceptance (test-first):** Both implementations run the same parameterized suite: known text produces non-empty audio of plausible duration; **cancellation halts output within 50 ms** (the precondition for barge-in); the synthesizer is safe to cancel and immediately re-invoke without deadlock or audio-session corruption. Time-to-first-audio is benchmarked with a ≤300 ms assertion.

**Pluggable seam:** `SpeechSynthesizer`, proven by two implementations at ship.

**Dependencies:** none blocking (independently shippable — "Vocca can read your selection aloud" is a useful release on its own, before any conversational loop exists).

*(Amended by the `kokoro-voice-output` unit, 2026-09-12: the first half shipped — the seam
(`AudioChunk`, `VoiceIdentity`, `SpeechSynthesizer` with cancellation as a first-class
operation, the ≤50 ms halt contract), the `SentenceChunker`, and the system renderer as the
first real implementation; TTFA measured ~178.8 ms, recorded never gated; the parameterized
suite runs over a stub in CI and the renderer env-gated. Amended by the `kokoro-binding`
implementation unit, 2026-09-14: **C9 is complete** — `KokoroEngine` (Kokoro-82M on
CoreML/ANE via Jud/kokoro-coreml, the recorded runtime decision) ships as the second real
implementation behind the seam, provisioned through the C2 store with the path injected from
the composition root, one voice (af_heart), zero-egress. Three vetting corrections recorded:
the phonemizer is the port's bundled English G2P + BART fallback (not Misaki); the dependency
tree declares swift-tools-version 6.2 (CI moved Xcode 16 → 26); the model artifact is the
models-2026-03-23 tarball. KOKORO-TTFA measured 232.5 ms warm, recorded never gated.)*

---

## C10. Streaming turn-taking + barge-in · P3, weeks 13–15

**Why it matters.** This is the "smarter than SKI" capability. Push-to-talk is fine for dictation and wrong for conversation; a real voice loop needs to know when you've *finished a turn*, which is not the same as knowing when you've stopped making noise. The 2026 consensus pattern is exactly this pairing — a lightweight VAD for frame-level speech/silence plus a small end-of-utterance model scoring "did they finish?" on top — and it's the pattern LiveKit Agents and Pipecat both converged on.

**What we build:**
- **Silero VAD** for frame-level speech/silence, wrapped behind `VoiceActivityDetector`.
- **FluidAudio's Parakeet EOU 120M** behind `TurnDetector`: on a candidate pause, score P(user finished) over the current utterance; below threshold keep listening, above threshold commit the turn.
- **Barge-in:** full-duplex audio. User speech detected during TTS playback ducks and halts output within 200 ms, discards the interrupted reply cleanly, and resumes capture without losing the interrupting words.
- **Echo rejection**, so Vocca never transcribes its own voice — verified on speakers, not just headphones, because headphones make this problem disappear and speakers are how people actually use it.
- **Hold-to-talk remains available forever** as the escape hatch. When endpointing misjudges, the user must always have a mode where their finger is the ground truth.

**Acceptance (test-first):** A recorded conversational set with human-labelled turn boundaries asserts ≥95% correct turn commitment, scored with **false cutoffs weighted 5× worse than late commits** — being interrupted mid-sentence is the failure users won't forgive, and the metric has to say so. A barge-in test injects user speech during synthetic TTS playback and asserts halt within 200 ms with the interrupting audio fully captured. An echo test plays known TTS output through a loopback and asserts zero transcription of it.

**Pluggable seam:** `VoiceActivityDetector` and `TurnDetector` as separate interfaces — deliberately separate, because they answer different questions and the EOU model will be replaced on a faster cycle than the VAD.

**Dependencies:** C1, C2, C9.

*(Amended by the `turn-taking-barge-in` implementation unit, 2026-09-15: **the capability's
machinery shipped, seam-only** — `VoiceActivityDetector` (`SileroVAD` in `VoccaASR/VAD/` via
FluidAudio's `VadManager`, staged CoreML bundle provisioned through the C2 store;
`EnergyVAD` fallback), `TurnDetector` (`SilenceThresholdDetector` shipped; **`ParakeetEOU`
PENDING — recorded Branch B**, FluidAudio 0.15.7's EOU is a byproduct of the
ASR-integrated `StreamingEouAsrManager`, no standalone scored surface), `ContinuousAudioSource`
+ `StreamingCapture` (the voice loop's continuous capture, a third graph instance — the
dictation rings byte-for-byte untouched, digest-pinned), `PlaybackEngine` + `SystemPlayback`
(`VoccaAudio/Playback/`'s first file, duck + halt-to-silence over the injected clock,
AVFoundation expected-set reviewed amendment), the `TurnTakingLoop` coordinator (synchronous,
owner-isolated, the `SessionMachine` shape) with the hard `EchoGate` (energy-correlation +
reference-cancellation residue line), and the `TurnCommitmentScorer` (5·F+2·M+1·L, inclusive
0.95 bar) over the scripted conversational corpora (passing 1.0000 / planted false-cutoff
0.0000 / late-commit 0.2500 — the planted corpus genuinely fails). The composed headless
acceptance halts at the contract thresholds (70 ms = 0 + 50 cancel + 20 duck, over the
injected clock), PROBE-TURN drives the loop's fallback default work inside the zero-network
interposer, and SMOKE steps 131-133 are written and runnable. **No gate passes; no
user-visible surface ships in this unit** — playback/ducking and the loop are wired into
nothing until C11's CONVERSING surface; turn-commitment, halt and echo numbers are recorded,
never gated.)*

---

## C11. Dual mode — dictate vs converse · P3, week 16

**Why it matters.** Small capability, outsized consequence. If the user can ever be unsure whether they're dictating into a field or talking to the agent, they will eventually say something to Vocca that lands in a Slack message to their boss. Mode ambiguity here is not a UX papercut; it's the failure that gets the tool uninstalled.

**What we build:**
- Two distinct hotkeys with two unmistakably different widget states — different color, different shape, different sound. Not a subtle badge on the same pill.
- **No implicit mode switching, ever.** Vocca never infers which mode you meant from what you said.
- Per-mode configuration: different cleanup providers, different ASR engines if the user wants them.
- A visible indicator of the injection *target* in dictate mode ("→ Slack"), so the destination is confirmed before speech, not discovered after.

**Acceptance (test-first):** A test asserts that in converse mode **no `TextInjector` call is ever made** — the structural guarantee that agent conversation cannot leak into an app field, enforced by type or by assertion rather than by discipline. A mode-transition test asserts state is fully reset between modes with no carryover of buffer, transcript, or target.

**Pluggable seam:** `SessionMode` as an explicit state machine, with the injection path only reachable from the dictate state.

**Dependencies:** C4, C10.

*(Amended by the `dual-mode` implementation unit, 2026-09-16: **C11 is complete.** The
`SessionMode` state machine is real (`SessionModeMachine` in `VoccaCore/Mode/` — the closed
7-row transition table: no implicit switching, no mid-session switching, one active capture,
no session outlives a system trigger), the `⌥⇧Space` converse chord is persisted and
rebindable with the collision refusal, the CONVERSING widget surface ships the five
simultaneous cues, the C10 loop is wired (`ConverseLoopDriver` — utterance → ASR →
per-mode cleanup → `ReplyGenerator` → synth/playback with the echo-gate reference → barge-in
cancel+duck), per-mode cleanup selection is real (`CleanupContext.mode` consumed,
`cleanup-config.json` `converseProvider`), and the machine's owner routing closes the chord →
machine → driver → widget chain with the menu-bar toggle and system-trigger stops. The
structural acceptance holds: converse can never reach `TextInjector` (the prohibition lint
+ the mode-routing tests), and the mode-transition reset is pinned (the epoch-minted
`ModeSession`). The reply generator is an **honest stand-in** (`EchoReplyGenerator` —
deterministic, local, zero-network); the real agent is C13's. Per-mode ASR engine selection
stays deferred (recorded follow-on — `EngineSelection` remains single-valued). Reply text
rendering stays deferred to the C13 design pass (`PRODUCT_SPEC.md:379`). No gate passes;
the P3 gate's spoken-exchange leg is SMOKE 134, machinery-verified never gated.)*

---

## C12. Context provider — active app and selection · P4, weeks 17–18

**Why it matters.** The step from "voice assistant" to "voice assistant that knows what you're looking at." Asking "summarize this" only means something if Vocca can see the selection. It is also the capability with the sharpest privacy edge in the whole roadmap — reading other apps' content is exactly the power a privacy-first tool must be most careful with, and must be most visible about.

**What we build:**
- `ContextProvider` yielding active bundle ID, window title, and current selected text via AX.
- **Per-app opt-in** for context capture. Default is off for every app; the user grants each one deliberately. No blanket "allow all."
- A **visible indicator whenever context is being read**, plus a global kill switch reachable in one action.
- Context is **never persisted** beyond the current turn and never leaves the machine — including when a BYOK cleanup provider is active, where context is excluded from the payload unless separately and explicitly permitted.

**Acceptance (test-first):** A test asserts correct app/selection resolution across the C8 app matrix at ≥95%. A **privacy test asserts that with context capture off for an app, no AX read of that app's content occurs at all** — not read-then-discard, but never read. A second asserts context never appears in a BYOK request payload without the separate explicit grant. These two tests are the ones that make the privacy claim auditable rather than promised.

**Pluggable seam:** `ContextProvider`. Notably, **this seam has no hosted counterpart by design** — context is read locally, always, and the hosted tier never sees it.

**Dependencies:** C4 (shares AX infrastructure).

*(Amended by the `context-provider` unit, 2026-09-18: **C12 is complete.** The seam is real
(`ContextProvider` in `VoccaCore/Context/` with `NullContext` — the shipped default, reads
nothing — and `AccessibilityContext` in the new `VoccaContext` module behind its own reviewed
per-seam AX + Secure Input permits; the two-implementation doctrine met, both local, hosted
tier No — by design). The privacy contract is auditable, not promised: the never-read gate
(`ContextConsentGate` — decline before any AX call, the consent store `context-consent.json`
bundle-IDs-only, atomic, capped, byte-pinned) and the never-in-payload pin (the BYOK payload
gains context only under the explicit AND-gate — per-app consent **and** the global
off-by-default grant — bounded to 4 KB, the Ollama payload pinned never-carries). The surface
is real and wired: the persistent context badge (never lights on Secure Input), the one-action
menu-bar kill switch with mid-turn discard, the General-tab Context section, the Cleanup-tab
grant toggle, and the Apps-tab per-app consent UI (default off, no blanket allow) — closed by
the integrator-directed `wiring-close` slice (the `mode-routing` precedent; G5 re-anchor #5).
`PROBE-CONTEXT` drives the shipped composition inside the zero-network interposer. The ≥95%
matrix-resolution acceptance runs as a scripted 22-row corpus in CI (planted 0.909 fails
loudly; boundary 21/22 passes) with the real run env-gated — **recorded, never gated; no
resolution percentage exists until a real run** (`SMOKE_CHECKLIST.md` 139-143). No gate
passes; the fourth unit built ahead of the uncleared P2/P3 gates under the recorded posture.)*

*(Amended by the `active-project-detection` unit, 2026-10-01: **the cwd metadata read
ships** — the context half's metadata lane, its own seam. `WorkingDirectoryRead`
(`VoccaContext/Accessibility/WorkingDirectoryRead.swift`, the `AgentCLIDetection` shape —
a pure resolver over an injected closure): `resolve(pid:libprocRead:)` +
`libprocCwd` (one `proc_pidinfo(PROC_PIDVNODEPATHINFO)` call, the path in
`pvi_cdir.vip_path` — never `vi_cwd` — every failure → `nil`); `ContextAXReading` gains
the `focusedProcessIdentifier` witness and `AccessibilityContext.workingDirectory()` the
additive defaulted read (Secure Input refused first). The metadata lane is **D1**: a
directory path, never content — no per-app consent, never persisted, **never joins
`ContextSnapshot`** and never rides the consent-gated resolve slot or the BYOK payload;
the arm-time consumption is C13's (see the C13 amendment below).)*

---

## C13. Actions and MCP · P4, weeks 19–22

**Why it matters.** The wedge, finally. This is what no OSS dictation tool has and what turns Vocca from a transcription front-end into something that *does things* — driving MCP tools, running commands, handing work to coding agents. It is also, by a wide margin, the capability with the largest blast radius, which is why it ships gated on safety rather than on capability.

**What we build:**
- Vocca as an **MCP client**: tools discovered, listed, and **individually enabled** — never enabled wholesale.
- An intent layer mapping utterances to tool calls with arguments, including a "not confident" path that asks rather than guesses.
- **Confirmation policy by blast radius:** read-only actions run directly; destructive or outward-facing actions require explicit confirmation that **states what will happen before it happens**, in concrete terms ("send this message to #general") rather than abstract ones ("execute slack_post").
- **Dry-run mode:** every action previewable as "here's what I would do" before it is armed.
- A local, append-only **audit log** with enough detail to reconstruct exactly what happened.
- Coding-agent handoff: voice → an agent session with the active project as context.

**Acceptance (test-first):** Against a stub MCP server, tests assert correct tool discovery, argument construction, and that a disabled tool is never callable. **The safety tests are the load-bearing ones:** a destructive action without confirmation must be *structurally impossible* — asserted by attempting it and requiring the call to be refused, not merely unprompted. Dry-run must produce zero side effects, asserted by a stub that fails the test if invoked. Every executed action must appear in the audit log, asserted by reconstruction.

**Pluggable seam:** `ActionProvider` — MCP is the first implementation; shell commands and coding-agent handoff are additional ones behind the same interface and the same confirmation policy. No provider gets to opt out of the confirmation gate.

**Dependencies:** C10, C11, C12.

*(Amended by the `action-safety-spine` unit, 2026-09-19: **slice 1 of C13 shipped — the safety
spine, machinery only.** This capability's own sequencing ("it ships gated on safety rather than
on capability") was taken literally: the gate exists before anything can execute. Shipped: the
`ActionProvider` seam in `VoccaCore/Actions/` with the **`describe`/`invoke` split** — a pure
`describe` renders the concrete sentence, only `invoke` acts, and without that split "dry-run
never touches the provider" and "the confirmation states concretely what will happen" are
contradictory requirements; the Foundation-free vocabulary (Core's import allow-list is empty);
`ActionGate` as a pure value, with the **structural refusal asserted by attempting the call**,
the read-only direct path, dry-run, per-tool enablement declining **before** any provider call,
and per-invocation-only confirmation; the append-only audit store in the new **`VoccaActions`**
module (one file per event, ordinal names, monotonic `Duration` instants — append-only by
directory, because nothing in this repository appends to a file); and the transport prohibition
lint.

**What is NOT built:** the MCP client, any transport, `ShellProvider`, the intent layer,
reply-text rendering, any user-visible surface, and any composition-root wiring. **Guardrail 7 is
unmet (D3)** — `NullActionProvider` is a shipped default, not a second implementation, so the
seam is still an assertion. **R8 is mitigated in structure, never measured**: nothing executes,
so no "zero unintended actions" number exists and none may be quoted. No gate passes.

Three findings the later slices inherit rather than rediscover. **The blast radius is the
provider's own claim** and nothing verifies it, so local policy may only *escalate* it, never
de-escalate — a lying provider can then only cause the user to be asked more often than
necessary. **An approval asserts a human said yes and cannot verify it** (N2); what is actually
guaranteed is narrower — there is exactly one path to `invoke` and it runs through the gate.
And **deviation D2**: the zero-network invariant counts loopback as NETWORK on purpose, so an MCP
server on `127.0.0.1` is a violation and stdio is the only permitted transport — but a restricted
child ignores `DYLD_INSERT_LIBRARIES` *and purges it from the environment it passes on*, so
`/usr/bin/env node server.js`, any shell wrapper and any Apple platform binary are **blind**. The
failure mode is a **green test while a child egresses**, which is why the prohibition lint ships
now rather than with the transport. Test floor: **2551**.)*

*(Amended by the `action-surface-wiring` unit, 2026-09-21: **slice 5 of C13 shipped — the
Actions surface** — and "nothing is wired" retires from the C13 record. The
human-in-the-loop surface is real and composed, driven by `PROBE-ACTION-SURFACE` inside the
zero-network interposer: the **sentence binding** (N2's tightening — a granted approval
binds to the exact sentence shown; a drift is refused by attempting the call), the
persisted config store (**`action-config.json`** — servers + enablement, byte-pinned,
tolerant, absent is off, no arguments ever), the **`ActionExecutor`** (the gate's one
caller in the shipped configuration; every decision recorded — confirmed, refused,
dry-run), the widget **confirmation card** (reducer row, generation-tokened, no "don't ask
again" state anywhere), the **Actions tab** (enablement rows default off; the D2 copy on
the surface), and the additive `AppBootstrap` composition (`ActionWiring.swift`) with the
policy floor **`.none`, recorded as a decision** (F1/F2 fail-safes already confirm absent
claims; a stricter floor breaks M3), the in-flight arm refusal, the re-render-after-record
card, the mismatch re-prompt, and discovery answered by a bounded `discovery.unwired`
refusal — no transport is wired, so the default configuration cannot create a child and no
surface action can either, and the copy says where the claim stops. G5 re-anchored once,
deliberately (`464b0d5a…` → `aa12c723…`; dictation digests unchanged).

**What is still NOT built — the remaining C13 machinery:** the **intent layer**
(utterance → tool call, including the "not confident" path that asks rather than guesses),
**`ShellProvider`** (the highest blast radius in the roadmap), **coding-agent handoff**, and
**reply rendering**. The "don't ask again" / time-boxed-trust question — the §8 escape-valve
shapes (`prd.md:338-344`) — is flagged as the *next* slice's conversation (M4a binds this
slice). No gate passes; SMOKE 144-147 written and runnable, recorded never gated. Test
floor: **2710**.)*

*(Amended by the `intent-layer` unit, 2026-09-22: **slice 6 of C13 shipped — the intent
layer**, the piece that joins the converse pipeline to the action machinery — the voice leg
of the surface, and the slice the §8 escape-valve conversation was reserved for. Shipped: the
**`IntentResolver`** seam in `VoccaCore/Intent/` (Foundation-free: `IntentResolution`
`.toolCall/.ask/.none`, `ToolReference`) with **`KeywordIntentResolver`** — token-scored over
a seeded synonym table with the not-confident threshold 0.75, the ask naming the resolver's
own top ≤3 candidates with nothing executed ("a guess never executes") — and
**`NullIntentResolver`**, the composed default (the unwired posture, `intentResolved=0` as an
effect of the composed root); the converse driver's intent step (two lazy closures on
`ConverseLoopDriver`, the frozen-signature compile pin widened deliberately, bounded re-ask =
2 then the echo fall-through, the reply seam untouched); the voice action leg over the
**shared** executor and the existing card (`IntentWiring` — the catalog is the enablement,
never-read; the card re-rendered after the record with a fresh generation token; the card-up
guard; every decision recorded; spoken acks derived from the decision, `auditRecorded ==
false` never a success ack — provisional copy pending the founder's real run); `PROBE-INTENT`
and `PROBE-INTENT-DEFAULT` inside the zero-network interposer with their guard-the-guard
pair; and the seed pin (the shipped synonym rows verbatim — a retune of a wrong seed is a
reviewed edit, code-level until S1). **The §8 decision is made, not deferred:**
the never-silenceable blast-radius floor ships as a pinned invariant (`EscapeValveTests`
names `BlastRadius.requiresConfirmation` — an outward-facing tool always confirms under every
approval/policy/mode shape, and the raising floor can only ever escalate); **time-boxed trust
and decaying per-tool trust are decided and deferred** with their blockers recorded
(persisted trust state, changed approval semantics, M4a). G5 re-anchored once, deliberately
(`aa12c723…` → `ecfcdb4b…`; dictation digests unchanged).

**What is still NOT built — the remaining C13 machinery:** **`ShellProvider`** (the highest
blast radius in the roadmap), **coding-agent handoff**, **reply-text rendering**, and the
**S1 `PhraseIntentResolver`** — the second *real* intent implementation that would retire the
D3-shaped guardrail-7 caveat (keyword + null default is one real classifier plus a shipped
default; the seam's record states the honest claim) and the user-editable tuning path for the
seeds (code-level this slice by decision). The BYOK/LLM intent implementation is a later
addition to the seam, never a replacement. No gate passes; SMOKE 148-150 written and
runnable, recorded never gated (the rows require the N1 flip — composing a resolver
deliberately — a reviewed edit, since the shipped default resolves nothing). Test
floor: **2761**.)*

*(Amended by the `shell-provider` unit, 2026-09-22: **slice 7 of C13 shipped — the shell
provider**, the roadmap's highest blast radius, composed onto the proven spine. Shipped:
**`ShellCommandRegistry`** (the persisted `shell-commands.json` — self-contained,
shape-only, tolerant decode, the caps refuse never clamp, **`readOnly` absent → destructive
by default**); **`ShellExecutor`** (the **fixed argv** via `Process`, never `/bin/sh -c`;
the 30 s ceiling over an injected clock with a counted wait; terminate→poll→SIGKILL→poll
reaping, never `waitUntilExit`; bounded capture; failures as returned values; the no-orphan
acceptance asserted `ESRCH` on a real child); **`ShellProvider`** (`dev.vocca.shell`) with
the **argv-derived sentence** (founder decision — a planted argv appears verbatim, a clause
cannot hide it; describe and invoke share one render, so sentence and argv cannot drift);
the C13 load-bearing acceptance asserted at the gate level (a destructive invocation
without approval is refused **by attempting the call**, the engine provably never reached);
the shell **arm leg** (the registry's commands rendered as the existing tool rows — the
step-1 finding: the arm surface is not generic, tool rows exist only from
`discoverySucceeded`, so the shell section builds its own — enablement folded from the
shared store, default off, the D2 copy on the surface); the **transport-permit widening**
(the prohibition lint's permitted set: exactly one file → exactly two), with **the D2
answer narrowed in writing — the default configuration cannot create a shell child**; and
`PROBE-SHELL` inside the zero-network interposer (`commands=0 spawnsSubprocess=false`,
guard-the-guard pair). **The intent seam is untouched by decision** — `intentShellRows=0`
asserted: shell is arm-surface-only this slice, the voice leg has no phrase that could
resolve to a shell command. G5 re-anchored once, deliberately (`ecfcdb4b…` → `e9aa45bb…`;
dictation digests unchanged).

**What is still NOT built — the remaining C13 machinery:** **`ShellProvider` is no longer
PENDING** — the roadmap's highest blast radius ships, mitigated by the proven spine and the
argv-derived sentence; what remains is **coding-agent handoff** and **reply-text
rendering**, plus the recorded deferrals: the **S1 `PhraseIntentResolver`** (the
guardrail-7 retirement path — still should-have — and the user-editable tuning path for the
seeds), **time-boxed trust and decaying per-tool trust** (§8 — decided and deferred with
their blockers: persisted trust state, changed approval semantics, M4a), and the
**intent-seam shell leg** (a voice path to shell commands; the arm-surface-only decision is
the record, and composing it is a reviewed edit, the N1 precedent). No gate passes; SMOKE
151-153 written and runnable, recorded never gated (the rows require configuring and
enabling a real command on the founder's machine — never CI). Test floor: **2825**.)*

*(Amended by the `phrase-intent-resolver` unit, 2026-09-25: **slice 8 of C13 shipped: the
intent layer's S1**, the second real intent classifier and the user's tuning path. Shipped:
- **`PhraseIntentResolver`** (`VoccaCore/Intent/`, Foundation-free): exact matching under one
  public normalization, first row in table order, catalog-gated, no arguments, **never asks**.
- **`IntentPhraseStore`** (`VoccaActions/Config/`): the user-editable `intent-phrases.json`.
  Shape-only, tolerant, caps that refuse rather than clamp, and **a shell-target row refused at
  load**.
- **The per-turn resolver provider** on `composeIntentWiring`: the file is read each turn,
  never at composition, and an edit takes effect without a relaunch.
- **The N1 flip.** The composed default is now a `PhraseIntentResolver` over the user's file,
  so the shipped configuration voice-acts [corrected 2026-10-04: the leg is not wired into the shipped converse path — see composite-intent-resolver] [resolved 2026-10-08 by converse-intent-wiring: the leg is wired; phrase rows over the audit tools act by voice, a phrase naming a coding agent does not yet] [resolved 2026-10-10 by intent-provider-routing: an agent phrase now reaches the agent's card] only after a two-step opt-in (a phrase **and** an
  enabled tool). With no file it resolves nothing, as the null default did.
- **PROBE-INTENT-PHRASE** inside the zero-network interposer.

The **D3-shaped guardrail-7 caveat is retired** with its limit stated: two real classifiers,
not composed together. G5 was re-anchored once, deliberately (`e9aa45bb…` → `eba72eaf…`); the
dictation digests are unchanged. Found at the review gate: **the audit tools have no
Actions-tab row** (enablement is a hand-edit of `action-config.json`), and SMOKE 148's gesture
was corrected for it.

**What is still NOT built — the remaining C13 machinery:**
- **coding-agent handoff**
- **reply-text rendering**
- a **phrase-then-keyword composite resolver**
- an **audit-tools arm section** in the Actions tab
- the **intent-seam shell leg** (a voice path to shell commands; refused at load by decision,
  and reversing it is a founder call)
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)

No gate passes. SMOKE 154-156 are written and runnable, recorded and never gated. Test floor:
**2859**.)*

*(Amended by the `coding-agent-handoff` unit, 2026-10-01: **slice 9 of C13 shipped — the
P4 table's last row**: voice → a one-shot coding-agent run [not in the shipped app — see converse-intent-wiring: an agent phrase fails closed, nothing spawns; needs the provider-routing follow-up] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it] with the active project as
context, composed onto the proven spine. Shipped:
- **`CodingAgentRegistry`** (`VoccaActions/Config/`): the user-editable `coding-agents.json`
  — definitions only, tolerant load / throwing save, caps refuse never clamp, absolute
  paths only, **no `readOnly`** (an agent is never read-only; `outwardFacing` for every row
  by construction), `timeoutSeconds` default 30 / cap 600, and the **`environment`** field
  (explicit key/value entries — key material lives in the file, what reaches the child is
  exactly what the file says).
- **`CodingAgentProvider`** (`dev.vocca.agent`, the fifth real `ActionProvider`): the
  **argv-derived sentence** (one render shared by describe and invoke — a planted argv
  appears verbatim), the **arguments-refusal pin** (an agent row declares no parameters —
  any supplied arguments are refused, `agent.unexpectedArguments`), refusal never a trap.
- **The agent child is the reviewed `ShellExecutor`** — no new engine ships, so the
  transport-permit lint **stays at exactly two files** (correcting the PRD's R8 phrasing,
  which had planned a third reviewed entry).
- **`CodingAgentWiring`** (the additive composition): the Actions-tab **Coding agents**
  section (own-built rows from the registry, enablement from the shared store, default
  off, the D2 copy on the surface), the policy floor `.none`, the sentence-bound card with
  the mismatch re-prompt, every decision recorded, `spawnsSubprocess=false` declared for
  the composed default (an absent registry is zero rows — **the default configuration
  cannot create an agent child**).
- **Voice-reachable** [not in the shipped app — see converse-intent-wiring: an agent phrase fails closed, nothing spawns; needs the provider-routing follow-up] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it]: a phrase row naming `dev.vocca.agent` resolves once the tool is
  enabled (the store refuses only `dev.vocca.shell`; phrases arm rows, they never carry
  task text).
- **PROBE-CODING-AGENT** inside the zero-network interposer.

**The "session" word is retired in the record:** this slice ships **one-shot runs**;
interactive sessions are deferred with the blocker named (persistent-child/PTY machinery is
unbuilt and does not fit the one-shot tool-call shape). G5 re-anchored once, deliberately
(`eba72eaf…` → `092d8ba6…`; dictation digests unchanged).

**What is still NOT built — the remaining C13 machinery:**
- **reply-text rendering** (the real spoken answer to an agent run — the reply seam's last
  piece)
- a **phrase-then-keyword composite resolver**
- an **audit-tools arm section** in the Actions tab
- the **intent-seam shell leg** (a voice path to shell commands; refused at load by
  decision, and reversing it is a founder call)
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)
- the deferred N1/N2: `{{utterance}}` task seeding and `$N` parameter slots (an agent row
  declares no parameters — the arguments-refusal pin is the shipped record)

No gate passes. SMOKE 157-159 are written and runnable, recorded and never gated; no
agent-success rate may be quoted until a real run exists. Test floor: **2916**.)*

*(Amended by the `agent-presets` unit, 2026-10-01: **slice 10 of C13 shipped — the
authoring surface**, the first slice that makes the agent arm reachable without touching
a file. Shipped:
- **`KnownAgentPresets`** (`VoccaActions/Config/`): the code-level catalog of **exactly
  eight** presets — claude/codex/gemini/opencode/aider/cursor/q/crush with their
  non-interactive argv templates and the **`taskPlaceholder`** constant — pinned verbatim
  by tests (a retune is a reviewed edit); the eighth, crush, reviewed in during planning
  (Q1). The placeholder is a string the editor pre-fills and the user may edit —
  **never substituted** (N1 stays deferred), so a template can never be executed as a
  substitution.
- **`AgentCLIDetection`**: pure detection over the injected `ActionConfigFileSystem`
  seam (no new FileManager-naming file, no lint-table edit) — the **MVP candidate
  paths** (`/opt/homebrew/bin`, `/usr/local/bin`, `/usr/local/sbin`; the `~` directories
  are kept out: the seam has no home accessor, recorded) **plus the app's own PATH**
  (absolute components only; the PATH leg shipped). The honest fact: **"detected" = the
  binary exists at that path**, never that it runs. Runs on section open (Q3).
- **The row editor** (Q2): "Add coding agent" — a preset pick **pre-fills every field**,
  blank option included; validation before save with the **duplicate-id refusal** and
  the **`<task>`-placeholder Save refusal** (loud, at Save, never at confirm);
  **edit/remove shipped** (S1) with the enablement cascade; the in-memory remembered
  project directory (S2; persistence deferred); `saveSucceeded`/`saveFailed` (failure
  loud, draft kept).
- **The save path**: `SettingsBindings.saveAgents` → `CodingAgentRegistry.save` through
  **`AppBootstrap.agentFile(from:)`** — the recorded module-boundary deviation
  (`VoccaUI` cannot name `VoccaActions` types; the `ActionsConfigDraft` precedent).
- **The invariants held**: PROBE-CODING-AGENT post-condition unchanged (`agents=0
  spawnsSubprocess=false`), the transport lint still exactly two files, the FileManager
  seam table still exactly eight seams, Family A/B unchanged; the catalog and detection
  do nothing by themselves (exactly the 24 existence checks over a recording seam).

G5 re-anchored once, deliberately (`092d8ba6…` → `c7d6767c…`; dictation digests
unchanged). No gate passes.

**What is still NOT built — the remaining C13 machinery:**
- **reply-text rendering** (the real spoken answer to an agent run — the reply seam's last
  piece)
- a **phrase-then-keyword composite resolver**
- an **audit-tools arm section** in the Actions tab
- the **intent-seam shell leg** (a voice path to shell commands; refused at load by
  decision, and reversing it is a founder call)
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)
- the deferred N1/N2: `{{utterance}}` task seeding and `$N` parameter slots (an agent row
  declares no parameters — the arguments-refusal pin is the shipped record)
- the follow-ons this unit recorded: `{{task}}` substitution (N1 — the placeholder is a
  string the editor pre-fills), **persisted last-project** (the in-memory remember
  ships), a **re-detect affordance** (N2 — detection runs on section open), and **tilde
  paths** in detection (pending a home accessor on the file-system seam)

SMOKE 160 is written and runnable, recorded and never gated; no agent-success rate may
be quoted until a real run exists. Test floor: **2956**.)*

*(Amended by the `active-project-detection` unit, 2026-10-01: **slice 11 of C13 shipped —
the arm-time detection**, the C12 metadata lane's consumption: the focused app's working
directory becomes the empty row's project at arm time. Shipped:
- **The carrier**: `ActionInvocation.resolvedDirectory` (additive, default nil) +
  `WidgetConfirmationSignal.resolvedDirectory`; the **nil-tolerant sentence** (no
  directory → no `in` clause); the provider's
  `invocation.resolvedDirectory ?? agent.projectDirectory` rule in both halves —
  describe's clause and invoke's `currentDirectoryURL` (the child starts where the
  sentence says); the gap-1 pin holds (the directory is a separate field, never
  `arguments`).
- **The arm-time closure**: `composeCodingAgentWiring`/`composeIntentWiring` gained
  `activeProjectDirectory` (nil-shaped default) — an empty row resolves **exactly
  once** at arm and the value rides the invocation → card → post-record re-render →
  confirm/decline rebuild: one resolution, four identical renders (a focus change
  mid-card can never mismatch or mis-run); **D2 explicit-wins** (a configured row is
  never re-resolved — the zero-calls proof); the **voice leg ships (S2)** [not in the shipped app — an agent phrase is not voice-reachable until the intent executor routes by provider id; see converse-intent-wiring] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it] (phrase →
  intent-leg enrichment → the card carries the resolution → the confirm runs in it);
  the R4 editor caption.
- **The seam fact**: the cwd read is `WorkingDirectoryRead` (C12's amendment above),
  `proc_pidinfo(PROC_PIDVNODEPATHINFO)` — unmeasured in this repo until **SMOKE 161**
  (D3): the real read on the founder's real apps, recorded never gated, no rate quoted.
- **The invariants held**: composed default still `agents=0 spawnsSubprocess=false`
  (PROBE-CODING-AGENT verbatim), the transport permitted set still exactly two files,
  the FileManager seam table still eight seams, the AX family still the two one-file
  seams, the module-coverage cross-check unchanged (twelve modules), the dictation
  digests untouched.

G5 re-anchored once, deliberately (`c7d6767c…` → `641b6445…`; dictation digests
unchanged). No gate passes.

**What is still NOT built — the remaining C13 machinery:**
- **reply-text rendering** (the real spoken answer to an agent run — the reply seam's last
  piece)
- a **phrase-then-keyword composite resolver**
- an **audit-tools arm section** in the Actions tab
- the **intent-seam shell leg** (a voice path to shell commands; refused at load by
  decision, and reversing it is a founder call)
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)
- the deferred N1/N2: `{{utterance}}` task seeding and `$N` parameter slots (an agent row
  declares no parameters — the arguments-refusal pin is the shipped record)
- the follow-ons this unit recorded: **tab-aware detection** (this slice resolves the
  frontmost app only — the AX focused-process fact, never the active tab of a
  multi-window app; the critique's hard question recorded), **tilde paths** (pending a
  home accessor on the file-system seam), and the **N1 live "detected" hint** in the row
  editor (the caption is the shipped copy)

SMOKE 161 is written and runnable, recorded and never gated; no resolution rate may be
quoted. Test floor: **2991**.)*

*(Amended by the `spoken-task-seeding` unit, 2026-10-01: **slice 12 of C13 shipped — the
N1 retirement**, the spoken task fills the argv: one row, any task, per conversation [not in the shipped app — see converse-intent-wiring: an agent phrase fails closed, nothing spawns; needs the provider-routing follow-up] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it].
Shipped:
- **The carrier**: `ActionInvocation.taskText` (additive, default nil, Foundation-free,
  **never `arguments`** — the gap-1 pin intact) + `WidgetConfirmationSignal.taskText`.
- **The one-render substitution**: `CodingAgentSentences.substitutedArguments` — **every**
  literal `taskPlaceholder` occurrence replaced (the adjacent-pair pin:
  `omittingEmptySubsequences: false` is the load-bearing half), describe and invoke
  sharing the one render; `argumentsContainPlaceholder` public (one rule judged in one
  place); the three loud refusals `agent.taskHasNowhereToGo` / `agent.taskTextMissing` /
  `agent.taskTextTooLarge` (described at `outwardFacing`, invoked `.failed`, engine count
  0); the bound = `ActionInvocation.maximumArgumentsUTF8Bytes` (4096, the `arguments`
  precedent) — refused, never truncated.
- **The threading**: the driver's `intentActionHandler` widened to
  `(ActionInvocation, String) async -> String?` (the labeled spelling is not expressible
  in Swift function types — recorded deviation; the default `{ _, _ in nil }`; the call
  site passes the cleaned utterance); the intent-leg enrichment — **the full utterance**
  fills the placeholder when the row carries it (the audit records exactly what was
  said); the **pre-card refusal** (a placeholder row without an utterance → declined,
  recorded, never a card); the **surface-arm refusal** (the loud copy at arm, before any
  submission — nothing recorded as a run, never a card; the editor's `<task>`-Save
  refusal unchanged).
- **The invariants held**: PROBE-CODING-AGENT verbatim (`agents=0 spawnsSubprocess=false`),
  the transport permitted set still exactly two files, the FileManager seam table still
  eight seams, Family A/B unchanged, the `policy:` no-default call sites unchanged, the
  zero-network drive green (the substitution happens only in the provider over an
  invocation field — no new call), the module-coverage cross-check unchanged (twelve
  modules — a field and a signature, no module files).

G5 **not** re-anchored: `AppBootstrap` never shifted — the digest is recomputed and
asserted at the prior unit's literal (`641b6445…`), dictation digests unchanged. No gate
passes.

**What is still NOT built — the remaining C13 machinery:**
- **reply-text rendering** (the real spoken answer to an agent run — the reply seam's last
  piece)
- a **phrase-then-keyword composite resolver**
- an **audit-tools arm section** in the Actions tab
- the **intent-seam shell leg** (a voice path to shell commands; refused at load by
  decision, and reversing it is a founder call)
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)
- **`$N` parameter slots** (an agent row declares no parameters — the arguments-refusal
  pin is the shipped record; the spoken task rides the additive `taskText` field, never
  `arguments`)
- the follow-ons this unit recorded: the **editor checkbox** (a surface affordance to
  create placeholder rows knowingly — N1 of this unit, caption "filled by your spoken
  task"; the file may carry them hand-edited meanwhile)

SMOKE 162 is written and runnable, recorded and never gated; no task-seeding rate may be
quoted. Test floor: **3023**.)*

*(Amended by the `agent-auth-baseline` unit, 2026-10-03: **C13 follow-on — the N2 scrub
refined deliberately**: both agent auth modes work — the key row AND the CLI's own
subscription login. Shipped:
- **The executor baseline**: `ShellExecutor.Configuration.baselineEnvironment` (default
  `[:]` — byte-identical when not wired), the merge rule `baseline ∪ configured`,
  **configured wins even when explicitly empty** (the `"HOME": ""` intent edge,
  pinned); the **N2 rewrite** — the old "never the caller's environment" wording
  retired for "never beyond the declared baseline and the row's own entries".
- **The providers pass it through**: both providers' additive `baselineEnvironment`
  init parameters (default `[:]`); the **shell consequence** named — shell rows
  declare no environment of their own, so a wired baseline is the whole of what a
  shell child receives (the shell rows' children receive HOME once the composition
  wires it).
- **The composition wires HOME**: `AppBootstrap` passes `["HOME": NSHomeDirectory()]`
  at exactly two sites (the shell and agent provider constructions); the probe keeps
  the default `[:]` — recorded posture, a temp HOME wired explicitly the day a seeded
  child reads HOME.
- **The auth hints (D3)**: `KnownAgentPreset.authHint` — eight pinned hints
  (claude/codex/gemini/opencode/aider/cursor/q/crush), rendered under the editor's
  Environment field; the D2 line on the surface — "the baseline hands the agent your
  home directory; configure only agents you trust".
- **The invariants held**: PROBE-CODING-AGENT verbatim (`agents=0
  spawnsSubprocess=false`), the transport permitted set still exactly two files, the
  FileManager seam table still eight seams, Family A/B and the `policy:` no-default
  call sites unchanged, the module-coverage cross-check unchanged (twelve modules — a
  field, init parameters and catalog copy, no module files), the zero-network drive
  green.

G5 re-anchored once, deliberately (`641b6445…` → `4e50ab8dde…`, computed with
`shasum -a 256` on 2026-10-03, never edited-to-match; dictation digests unchanged). No
gate passes.

**What is still NOT built — the remaining C13 machinery:**
- **reply-text rendering** (the real spoken answer to an agent run — the reply seam's last
  piece)
- a **phrase-then-keyword composite resolver**
- an **audit-tools arm section** in the Actions tab
- the **intent-seam shell leg** (a voice path to shell commands; refused at load by
  decision, and reversing it is a founder call)
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)
- **`$N` parameter slots** (an agent row declares no parameters — the arguments-refusal
  pin is the shipped record; the spoken task rides the additive `taskText` field, never
  `arguments`)
- the follow-ons this unit recorded: the **credential-store probe** (N1 — the editor
  showing which auth the CLI detected, e.g. "subscription login found in `~/.claude`";
  the honest surface is the pinned `authHint`, and "detected" means the binary exists
  at a path, never signed in), and the **LANG/TMPDIR widening** (R-A — HOME only is
  the honest baseline; a widening is a reviewed edit with the same merge rule)

SMOKE 163 is written and runnable, recorded and never gated; no agent-success rate may
be quoted. Test floor: **3052**.)*

*(Amended by the `reply-text-rendering` unit, 2026-10-03: **C13 slice — the reply seam's
last piece ships: the spoken reply renders.** The CONVERSING surface stops being audio-only:
the reply text reaches the widget and renders verbatim in a bubble beneath the pill. Shipped:
- **The carrier**: `ConverseLoopDriver.converseReplySink` (additive, default no-op —
  byte-identical when unwired): the text at `.speakReply` before the render starts (the
  loop's own accepted-schedule event; the ask path's question and the action handler's
  reply through the same one point), `nil` on listening/idle and on barge-in, and **no
  clear on a render failure** (the text stays — the `ReplyClearSuppressionBox` withholds
  exactly that transition).
- **The state**: `WidgetReducerState.replyText` (converse-only; every dictation and IDLE
  adoption clears it) and the **eighth** `WidgetAction` case `.replyPresented(String?)` —
  the closed-set amendment deliberate; the cap `WidgetTiming.maxReplyCharacters = 2000`
  (truncation in the reducer's one place; the view scrolls beyond it, never a silent
  clamp); the invariant amended to **"the phase plus the bounded reply text"**.
- **The view**: `WidgetCopy.shouldShowReplyBubble`/`replyBubbleLabel`; the pill plus the
  conditional bubble beneath it (the card's chrome, the failsafe's 48-160 pt scroll,
  selectable, the measured 420 pt maximum); the five cues and the never-a-target render
  untouched.
- **The wiring**: `AppBootstrap` folds the sink into `presentReply(_:)` through the weak
  rootBox on the main actor; the carrier's RED/GREEN landed with `AppBootstrap` untouched
  (the ordering recorded — the fold needed the store method), the wiring and the G5
  re-anchor closing together.
- **The invariants held**: PROBE-CODING-AGENT verbatim (`agents=0
  spawnsSubprocess=false`), the transport permitted set still exactly two files, the
  FileManager seam table still eight seams, Family A/B and the `policy:` no-default call
  sites unchanged, the `ConversePhase` family still confined to `WidgetProjection.swift`,
  the M4a no-remember scans green over the unit's own reply rows, the module-coverage
  cross-check unchanged (twelve modules — fields, a case and copy, no module files), the
  zero-network drive green.

**`reply-text rendering` retires from the remaining-machinery list below** — the real
spoken answer to an agent run ships, and the reply seam's last piece is closed. G5
re-anchored once, deliberately (`4e50ab8dde…` → `bc2ce1fdf2…`, computed with
`shasum -a 256` on 2026-10-03, never edited-to-match; all six pin sites plus the new
`ReplyRenderingInvariantTests` suite and the floor script's comment; dictation digests
unchanged). No gate passes.

**What is still NOT built — the remaining C13 machinery:**
- a **phrase-then-keyword composite resolver**
- an **audit-tools arm section** in the Actions tab
- the **intent-seam shell leg** (a voice path to shell commands; refused at load by
  decision, and reversing it is a founder call)
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)
- **`$N` parameter slots** (an agent row declares no parameters — the arguments-refusal
  pin is the shipped record; the spoken task rides the additive `taskText` field, never
  `arguments`)
- the follow-ons this unit recorded: the **copy affordance (N1)** — the widget panel is
  non-key (`WidgetPanel.canBecomeKey == false`), so a ⌘C handler cannot fire on it; a
  copy affordance needs a mechanism the panel does not have (a button, or an owned key
  path)
- **not machinery, named so it is not lost:** the **turn-history deliverable**
  (`ROADMAP.md:205` — "bounded, inspectable, local turn history — with a visible 'forget'
  control") stays a **separate, unclaimed P3 item** — this unit renders the current reply,
  not history; the bubble is single-turn by construction, and the item was never part of
  this list. [resolved 2026-10-11 by `turn-history`: shipped — the bounded, forgettable
  recent-turns window with the visible Forget; see `docs/STATUS.md`.]

SMOKE 164 is written and runnable, recorded and never gated; no reply rate may be quoted.
Test floor: **3083**.)*

*(Amended by the `composite-intent-resolver` unit, 2026-10-04: **C13 slice 13 — the
phrase-then-keyword composite resolver ships, opt-in.** The keyword resolver becomes
reachable behind the phrase resolver, behind its own switch, default off — the shipped
default is unchanged. **The leg is not reachable by voice in the shipped app:**
`AppBootstrap.configure` calls `composeConverseWiring` without
`intentProvider`/`intentActionHandler` (nil defaults, `ConverseWiring.swift:89-91`), so every
utterance gets the echo reply and neither the phrase resolver nor the composite runs outside
tests and probes — pre-existing since `phrase-intent-resolver`, not wired here (a founder
call; the recommended next unit) [resolved 2026-10-08 by `converse-intent-wiring` — the
amendment below]. Shipped:
- **The chain**: `CompositeIntentResolver` (`VoccaCore/Intent/`, Foundation-free) — the
  primary first; any non-`.none` answer returned as-is and the fallback never consulted; on
  `.none` the fallback resolves against the catalog with every excluded provider's rows
  removed, and a fallback `.toolCall` naming an excluded provider is discarded (the shell
  leg closed twice, belt and braces).
- **The exclusion — shell and coding agents**, deliberately: the keyword leg never selects a
  `dev.vocca.shell` or `vocca.agent` row; a phrase row may still name an agent (explicit user
  authoring, pinned). Provider-ID matching is case-sensitive — a hand-edited
  `DEV.VOCCA.SHELL` row fails as an unknown tool at the audit executor; no child can result.
- **The switch**: `keywordFallback`, an additive top-level field of `intent-phrases.json`
  (`IntentPhraseFile.keywordFallback`; absent → off; the F1 no-coercion rule — `1`/`"true"`
  are off with one log; an off file encodes byte-identically to the shape before the
  switch; `version` stays 1). Read per turn — an edit needs no relaunch. **Hand-edited
  JSON; no settings UI** (the named deferral).
- **The composition**: `AppBootstrap.composeIntentResolver(file:)` — switch off, a bare
  `PhraseIntentResolver` (the composite not on the path); switch on, phrase first,
  `KeywordIntentResolver` second, `ShellProvider.providerID` and
  `CodingAgentProvider.providerID` excluded — and
  `composeIntentResolverProvider(store:)`, the per-turn provider `configure` wires.
- **F-C fixed**: `KeywordIntentResolver.jsonEscaped` emits `\u00XX` for every control
  character (U+0000-U+001F round-trip through `JSONSerialization`).
- **The probe**: PROBE-INTENT-DEFAULT unchanged (`resolver=PhraseIntentResolver …
  intentShellRows=0`); the new PROBE-INTENT-COMPOSITE (`resolver=CompositeIntentResolver
  phraseResolved=1 resolved=1 card=yes invoked=1 shellResolved=0 intentShellRows=0
  spawnsSubprocess=false`) inside the zero-network interposer, with the `-UNFILTERED`
  counterfactual that fails when the shell filter is removed.
- **Known limitations, recorded**: a read-only keyword hit auto-runs audited with no
  distinct audit marker (D1); the spoken ask names raw `provider/tool` identifiers (the
  catalog carries empty display names); the fallback's `.ask` is guarded by the catalog
  filter alone; and PROBE-INTENT-DEFAULT reads the real phrase file, so turning the switch
  on on a dev machine turns that line red — the fix is a directory seam in
  `AppBootstrap.configure`, a follow-up that re-anchors G5 again.

**The `phrase-then-keyword composite resolver` retires from the remaining-machinery list
below.** G5 re-anchored twice, deliberately (`bc2ce1fd…` → `d46fd928…` → `a0dae00b…`, the
second for the coding-agent exclusion; each computed with
`shasum -a 256` on 2026-10-04 after the unit's last composition-root edit, never
edited-to-match; all seven pin sites; dictation digests unchanged). No gate passes; no
resolution rate exists.

**What is still NOT built — the remaining C13 machinery:**
- ~~**the intent leg wired into the shipped converse path**~~ [built 2026-10-08 by
  `converse-intent-wiring` — the amendment below carries the current list]
- an **audit-tools arm section** in the Actions tab
- the **intent-seam shell leg** (a voice path to shell commands; refused at load and closed
  in both halves of the composite by decision, and reversing it is a founder call)
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)
- **`$N` parameter slots** (an agent row declares no parameters — the arguments-refusal
  pin is the shipped record; the spoken task rides the additive `taskText` field, never
  `arguments`)
- the follow-ons this unit recorded: a **settings-UI row for `keywordFallback`**, spoken
  **display names** for the ask, and the **directory seam** that isolates
  PROBE-INTENT-DEFAULT from the real phrase file
- the **copy affordance (N1)** from `reply-text-rendering` (the widget panel is non-key)
- **not machinery, named so it is not lost:** the **turn-history deliverable**
  (`ROADMAP.md:205`) stays a **separate, unclaimed P3 item**. [resolved 2026-10-11 by
  `turn-history`: shipped — the bounded, forgettable recent-turns window; see
  `docs/STATUS.md`.]

SMOKE 165 is written and runnable, recorded and never gated; no resolution rate may be
quoted. Test floor: **3117**.)*

*(Amended by the `converse-intent-wiring` unit, 2026-10-08: **the shipped voice leg is
wired.** `AppBootstrap.configure` passes `intentProvider`/`intentActionHandler` to
`composeConverseWiring` — built by `AppBootstrap.composeConverseIntentClosures(root:)`
(`ConverseWiring.swift`), lazy closures reading `root.intentWiring` per turn through the weak
root box. In the real app a phrase on an enabled tool reaches the shared executor. Shipped:
- **The closures**: a released root or an empty slot answers `nil` (the echo); a closure built
  before the wiring is assigned resolves through it after; the resolution passes through
  as-is.
- **The confirm line** (Q1): the handler returns `performAction`'s non-nil answer verbatim (the
  ack, the failure copy) and turns a `nil` into **"Confirm on screen."**
  (`AppBootstrap.confirmOnScreenReply`) only while a confirmation card is showing; with no
  card the driver echoes. `IntentWiring` untouched.
- **Default unchanged, asserted through the real driver**: no phrase file, an empty table, no
  enabled tool, a miss → the echo, byte-identical to `EchoReplyGenerator`.
- **The call-site pin** (`AppBootstrapWiringTests`, the `converseReplySink:` precedent) and
  PROBE-CONVERSE unchanged (the probe wires nil closures on purpose).
- **Known limitations, recorded**: a phrase naming a coding agent is **not voice-reachable in
  the shipped app** — the intent wiring is composed over `AuditActionProvider`, so the phrase
  auto-runs as "read-only" and fails ("Something went wrong.", an audited failed entry, no
  card, nothing spawns), and the slice-11 agent voice claim stays untrue until the routing
  follow-up [resolved 2026-10-10 by intent-provider-routing: an agent phrase reaches the agent's card; dated history]; the audit provider claims read-only for tools it does not serve; `AuditActionProvider` selects its tool by `toolID` alone and ignores `providerID` (`AuditActionProvider.swift:121-139`, `:165-179`): an enabled agent or MCP row whose tool id is `audit.clear`/`audit.count` gets the audit tool's behavior — a foreign `audit.count` row can speak "Done."; every step still needs a click and the card shows the true sentence, so it is not a bypass. Named acceptance test of the provider-routing follow-up unit: every intent dispatch checks `providerID` against the provider that serves it. [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — an agent phrase reaches the agent's card; the audit provider serves a tool only under its own providerID]; the confirm line
  can name a card that belongs to another action (click-only; the card's sentence is honest);
  no spoken confirm (N2), no session guard — a card can appear mid-conversation and outlives
  the session; the card + reply-bubble layout is unverified (SMOKE 166 only); phrases and
  audit enablement are hand-edits, so the capability is reachable by the founder only; the
  zero-network dev-machine caveat (PROBE-INTENT-DEFAULT reads the real phrase file) stands.

G5 re-anchored once, deliberately (`a0dae00b…` → `bfeed81f…`, computed with `shasum -a 256`
on 2026-10-08 after the unit's only composition-root edit, never edited-to-match; all seven
pin sites; dictation digests unchanged). No gate passes (twentieth unit ahead of the uncleared
gates); R8 is in a real voice path for the first time — mitigated in structure, not retired;
no success rate exists.

**What is still NOT built — the remaining C13 machinery:**
- ~~**intent-executor routing by provider id**~~ [resolved 2026-10-10 by intent-provider-routing
  — see the amendment below; the remaining list is carried there]
- an **audit-tools arm section** in the Actions tab
- the **intent-seam shell leg** (a voice path to shell commands; refused at load and closed
  in both halves of the composite by decision, and reversing it is a founder call)
- **spoken confirm/decline** (N2 — a new trust surface) and a **session guard** (refuse or
  queue a card during a session; clear an armed card on session end)
- a **phrase-authoring UI** (phrases are hand-edited JSON today)
- a **PROBE drive of the real converse + intent composition** over temp stores
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)
- **`$N` parameter slots** (an agent row declares no parameters — the arguments-refusal
  pin is the shipped record; the spoken task rides the additive `taskText` field, never
  `arguments`)
- the `composite-intent-resolver` follow-ons: a **settings-UI row for `keywordFallback`**,
  spoken **display names** for the ask, and the **directory seam** that isolates
  PROBE-INTENT-DEFAULT from the real phrase file
- the **copy affordance (N1)** from `reply-text-rendering` (the widget panel is non-key)
- **not machinery, named so it is not lost:** the **turn-history deliverable**
  (`ROADMAP.md:205`) stays a **separate, unclaimed P3 item**. [resolved 2026-10-11 by
  `turn-history`: shipped — the bounded, forgettable recent-turns window; see
  `docs/STATUS.md`.]

SMOKE 166 is written and runnable, recorded and never gated; no success rate may be quoted.
Test floor: **3137**.)*

*(Amended by the `intent-provider-routing` unit, 2026-10-10: **the intent leg routes by
providerID.** `root.intentWiring` is `AppBootstrap.routeIntentWiring(audit:agent:)`
(`IntentWiring.swift`) — a function returning an `IntentWiring<AuditActionProvider>` (a recorded
planning deviation: no new type, so the root slot, the converse closures and the probes are
untouched) whose `performAction` sends a `vocca.agent` call to the agent intent wiring and every
other call to the audit wiring. Shipped:
- **The provider guards**: `AuditActionProvider` serves a tool only under its own providerID — a
  foreign `audit.count`/`audit.clear` is the "does not serve … Nothing will happen." sentence and
  fails closed (a foreign `audit.clear` deletes nothing); the intent leg's agent lookup needs
  `providerID == CodingAgentProvider.providerID` **and** the agent id. A unit result: non-agent
  voice actions no longer trigger an Accessibility working-directory read.
- **The router**: exact `String ==` dispatch; `vocca.agent` with the agent side absent (the
  startup window), `dev.vocca.shell` and every other providerID → the audit wiring; the agent
  side read lazily from `root.agentIntentWiring` on every call; `spawnsSubprocess = false`.
- **The composition**: `configure` stores the router with a weak, call-time agent lookup; the
  agent launch task stores the agent intent wiring over **`agentWiring.executor`**, so the card,
  the agent wiring's Confirm and the audit trail are one chain. The card's Confirm/Decline route
  by `card.providerID` (pre-existing) — now pinned by a source scan with a recorded mutation.
- **End to end over the real wirings**: phrase → the outward-facing card (the argv-derived
  sentence, the full utterance as `<task>`, the resolved directory), nothing runs before the
  click; Confirm → one run, `[.refused, .confirmed]`; Decline → no run; no click across many voice
  turns never runs; the default unchanged (`agents=0 spawnsSubprocess=false`, the echo).
- **Limits, recorded**: shell and MCP are **not** voice-routed; the startup window speaks the
  audited "Something went wrong." for a valid agent phrase; the agent card's generation token can
  come from three independent counters (harmless — confirm reads the signal off the store); the
  full utterance is the child's `<task>` argv (≤4096 bytes, refused never truncated, visible on
  the card before the click); N2 unchanged (click-only, no spoken confirm, no session guard); an
  enabled agent's egress is never provable (D2); the real agent run and the card layout are
  unverified; `CodingAgentProvider.describe/invoke` do not check the invocation's providerID (unlike the audit provider's new guard); this is safe today because only `vocca.agent` calls reach the agent executor (the router and the card routing) — recorded as defence in depth for the follow-up.

G5 re-anchored once, deliberately (`bfeed81f…` → `8110b86e…`, computed with `shasum -a 256` on
2026-10-10 after the unit's last composition-root edit, never edited-to-match; all seven pin
sites; dictation digests unchanged). No gate passes (twenty-first unit ahead of the uncleared
gates); **the first shipped path from speech to a child process** — R8 mitigated in structure
(the click is the gate), not retired; no success or agent-success rate exists.

**What is still NOT built — the remaining C13 machinery:**
- the **intent-seam shell leg** (a voice path to shell commands; refused at load and closed
  in both halves of the composite by decision, and reversing it is a founder call)
- **MCP provider routing** in the intent leg (`MCPProvider` is not composed there)
- an **audit-tools arm section** in the Actions tab
- **spoken confirm/decline** (N2 — a new trust surface) and a **session guard** (refuse or
  queue a card during a session; clear an armed card on session end)
- **startup-window copy** for an agent phrase spoken before the agent side lands
- a **phrase-authoring UI** (phrases are hand-edited JSON today)
- a **PROBE drive of the real converse + intent composition** over temp stores
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)
- **`$N` parameter slots** (an agent row declares no parameters — the arguments-refusal
  pin is the shipped record; the spoken task rides the additive `taskText` field, never
  `arguments`)
- the `composite-intent-resolver` follow-ons: a **settings-UI row for `keywordFallback`**,
  spoken **display names** for the ask, and the **directory seam** that isolates
  PROBE-INTENT-DEFAULT from the real phrase file
- the **copy affordance (N1)** from `reply-text-rendering` (the widget panel is non-key)
- **not machinery, named so it is not lost:** the **turn-history deliverable**
  (`ROADMAP.md:205`) stays a **separate, unclaimed P3 item**. [resolved 2026-10-11 by
  `turn-history`: shipped — the bounded, forgettable recent-turns window, the P3
  deliverable's own unit; see `docs/STATUS.md`.]

SMOKE 158/162/166 are written and runnable, recorded and never gated; no success rate may be
quoted. Test floor: **3161**.)*

*(Amended by the `mcp-intent-routing` unit, 2026-10-12: **the MCP action arm is real and
voice-reachable** — the router's third arm, the per-server wiring, the stdio factory, the
providerID guard, the surface discovery and the composite prefix exclusion. This closes the P4
objective's MCP half ("Vocca … can drive MCP tools … using active-app context", `ROADMAP.md:225`)
and makes the P4→P5 gate's "≥3 distinct MCP tool integrations working end-to-end from voice"
(`ROADMAP.md:250`) reachable. Shipped:
- **The provider guard**: `MCPProvider.servedToolID` — `describe`/`invoke` serve a tool **only
  under the provider's own providerID** (the `AuditActionProvider.servedToolID` precedent); a
  foreign providerID is the "does not serve the tool '…'. Nothing will happen." sentence and
  `provider.unknownTool`, with **zero `tools/call` frames**. The recorded defence-in-depth gap
  for MCP retires (`CodingAgentProvider`'s twin stays a named follow-up).
- **The composition**: `MCPStdioTransportFactory` + `MCPTransportLaunch` defined **inside**
  `StdioMCPTransport.swift` — the composition root names a factory, never `StdioMCPTransport`, so
  the `StdioMCPTransportTests` D2 pin stays green and the transport-permit lint stays exactly two
  files; `MCPProvider.providerIDPrefix = "dev.vocca.mcp."` and `providerID(forServer:)` (the
  suffix is `MCPServerConfiguration.id`); and `composeMCPWiring`/`MCPWiring`/`MCPServerWiring` —
  a **per-server lookup** (one `ActionExecutor` per server; lazily launched, discovered **once per
  server per process**, cached; Confirm reuses the cache, never a second spawn), policy floor
  `.none`, the in-flight refusal at arm, the sentence-bound card with the mismatch re-prompt, and
  a truthful `spawnsSubprocess` (false with zero servers).
- **The router and the surface**: `routeIntentWiring` gains a **third arm** — a `dev.vocca.mcp.*`
  invocation reaches the matching server's wiring, read lazily from the new `root.mcpWiring` slot;
  absent or failed MCP falls through to the audit side's audited fail-closed. The card
  Confirm/Decline and the tab arm/preview bindings route the same prefix.
  `CompositeIntentResolver` gains `excludedProviderIDPrefixes` (additive, default empty); the
  composed default passes `MCPProvider.providerIDPrefix`, so the keyword fallback never selects an
  MCP row (a phrase row may still name MCP explicitly). The Actions-tab `discoverTools` is wired to
  the MCP factory (opt-in per configured server, replacing the `.unwired` refusal), its rows
  carrying the **per-server** providerID so enablement is keyed by the identical value the router
  matches; default off, the D2 copy on the section.
- **The probe**: `PROBE-MCP-VOICE` (the composed MCP arm driven over an **in-memory** factory,
  starting no child) inside the zero-network interposer — the default's facts (`servers=0
  spawnsSubprocess=false launched=0 providers=0`) and the seeded round trip (phrase → card →
  Confirm → one recorded `tools/call`), the disabled-tool refusal and the foreign-provider
  refusal. `ZeroNetworkTests` +1 and five invariant mirrors +1 each.

G5 re-anchored once, deliberately (`820ffdb2…` → `d2b8452e…`, computed with `shasum -a 256` on
2026-10-12 after the unit's only composition-root edit, never edited-to-match; all seven pin
sites; dictation digests unchanged). No gate passes (twenty-third unit ahead of the uncleared
gates); an enabled MCP child's egress is never provable (D2 — the default cannot spawn); R8
mitigated in structure (card + click + audit), not retired; N2 stands; no success or resolution
rate exists.

**What is still NOT built — the remaining C13 machinery:**
- the **intent-seam shell leg** (a voice path to shell commands; refused at load and closed in
  both halves of the composite by decision, and reversing it is a founder call)
- an **audit-tools arm section** in the Actions tab
- **spoken confirm/decline** (N2 — a new trust surface) and a **session guard** (refuse or queue a
  card during a session; clear an armed card on session end)
- a **phrase-authoring UI** (phrases are hand-edited JSON today)
- **`$N` parameter slots** and argument construction from voice (a voice MCP call carries no
  arguments this slice; `ActionInvocation.arguments` stays nil)
- **time-boxed and decaying per-tool trust** (§8, decided and deferred)
- the `composite-intent-resolver` follow-ons: a **settings-UI row for `keywordFallback`**, spoken
  **display names** for the ask, and the **directory seam** that isolates PROBE-INTENT-DEFAULT
  from the real phrase file
- the **copy affordance (N1)** from `reply-text-rendering` (the widget panel is non-key)
- **C14** (model registry + out-of-tree provider proof)
- **not machinery, named so it is not lost:** the **turn-history deliverable** (`ROADMAP.md:205`)
  shipped 2026-10-11 by `turn-history`; see `docs/STATUS.md`.

SMOKE 168 is written and runnable, recorded and never gated; no success or resolution rate may be
quoted. Test floor: **3259**.)*

*(Amended by the `agent-home-detection` unit, 2026-10-12: **the detection widening — home-installed
CLIs are detected**, a demand-pulled follow-on to `agent-presets`. The founder's `opencode` lives
at `~/.opencode/bin/opencode` and read **not detected**, because home-relative dirs had been kept
out — the recorded deferral this unit lifts (*"a home-injecting widening is a reviewed edit to
`candidatePaths` when the seam grows one"*). Shipped:
- **The parameter**: `AgentCLIDetection.detect` gains an additive `homeDirectory: String? = nil`;
  `nil` (or empty) widens nothing, so the check set is byte-identical to the absolute-trio-only
  resolver; one trailing `/` is stripped before the join (one rule, tested).
- **The pinned constant**: `homeRelativeCandidatePaths = [".local/bin", ".opencode/bin",
  ".bun/bin", ".cargo/bin", ".nix-profile/bin", ".volta/bin", "bin"]` — the demand-pull dir and the
  common installers; every entry **relative** (no leading `/`, no `~`), pinned verbatim by
  `AgentCLIDetectionTests` (a retune is a reviewed edit).
- **The order**: per candidate name, name-major, first existence wins — the absolute
  `candidatePaths` trio → the home-expanded dirs (only when a home is present) → the injected
  PATH's absolute components. A `REFACTOR` folded the resolution onto one ordered directory list
  (no behaviour change).
- **The root**: `AppBootstrap.swift`'s `detectAgents` closure passes
  `homeDirectory: NSHomeDirectory()`; the resolver stays **Foundation-free** and names no
  `FileManager` — the file's own lint test re-asserts it, and no lint row was needed.

**The "tilde paths pending a home accessor" deferral is retired** from the `agent-presets`
(:665-666) and `active-project-detection` (:713-714) remaining-machinery lists by this unit.

G5 re-anchored once, deliberately (`d2b8452e…` → `88172139…`, computed with `shasum -a 256` on
2026-10-12 after the unit's only composition-root edit, never edited-to-match; all seven pin sites;
the dictation pair `1baeb2de…`/`ce70ca10…` unchanged). No gate passes (twenty-fourth unit ahead of
the uncleared gates); no rate exists; the home-relative list is a pinned, reviewed-edit guess, the
login-shell PATH is deliberately not read (a spawn is forbidden by the transport lint), and
"detected" still means only "the binary exists at that path", never that it runs. SMOKE 169 is
written and runnable, recorded and never gated; no accuracy rate may be quoted. Test floor:
**3266**.)*

---

*(Amended by the `phrase-authoring-ui` unit, 2026-10-17: **the action wedge becomes authorable** —
a reachability slice, not a capability slice. Shipped:
- **The store hardening** (`phrase-store-validation`): `IntentPhraseStore.save` refuses (throws
  `IntentPhraseStoreError.invalidRow(reason:)`, writes nothing) the `dev.vocca.shell` row and the
  duplicate/empty/over-length rows that `load` had filtered only on the next read — the write now
  enforces the invariants, deterministically (shell → duplicate → empty → length); a
  `public var fileURL` accessor; and `save(_:ifUnchangedFrom:)` — a read-before-write guard that
  throws `.fileChangedOnDisk` (writes nothing) when the committed file differs from the snapshot.
  `load` untouched.
- **The audit rows** (`audit-enablement`): the **F-A** fix — `ActionWiring.listAuditTools`
  (the `ShellWiring.listCommands` precedent) returns `audit.count`/`audit.clear` with radii from
  `describe`; an Actions-tab **Audit tools** section, default off, enablement reapplied from the
  shared store, **toggle-only** (no arm/preview — `audit.clear` is destructive), the D2 copy and
  an explicit `audit.clear` warning.
- **The authoring surface** (`phrase-authoring`): the Actions-tab **Phrases** section — add/edit/
  remove/validate an `intent-phrases.json` row (a phrase + a validated free-text `providerID`/
  `toolID` target, shell refused in editor and store), a `keywordFallback` toggle, UI-local
  `ActionsPhraseRow`/`ActionsPhraseFile` + the root-side `AppBootstrap.phraseFile(from:)` mapping
  (the `agentFile(from:)` precedent; **the intent seam lint is unmodified**), and
  `SettingsBindings.loadPhrases`/`savePhrases` — **the first production `save` caller**. Load on
  open, write only on an explicit changed save (byte preservation); save carries the open-time
  snapshot, so a hand-edit landed mid-edit is refused, never clobbered.

**The `audit-tools arm section` and the `phrase-authoring UI` retire from the remaining-machinery
lists below; the `composite-intent-resolver` follow-on `a settings-UI row for keywordFallback`
retires with the toggle.** G5 re-anchored once, deliberately (`88172139…` → `7cfdd821…`, computed
with `shasum -a 256` on 2026-10-17 after the unit's composition-root edits, never edited-to-match;
all seven pin sites; dictation digests unchanged). No gate passes (twenty-fifth unit ahead of the
uncleared gates); the surface adds no run affordance; the composed default still reads `agents=0
spawnsSubprocess=false`; the real surface is unverified (SMOKE 170 written, recorded, never
gated). Test floor: **3306**.)*

---

*(Amended by the `reply-copy-affordance` unit, 2026-10-21: **the N1 copy affordance shipped** —
the reply bubble gains a one-click copy that writes the full reply through
`ShippingPasteboard.write`, without the never-key panel taking focus. `WidgetCopy` pins the
affordance and its label; `WidgetView` renders it; `WidgetPanel` accepts the first mouse so the
click lands while Vocca is inactive and `canBecomeKey` stays `false`; the root wires the
closure. **The `copy affordance (N1)` item retires from the remaining-machinery list below.**
The live click is SMOKE 171, recorded and never gated. Test floor: **3310**.)*

*(Amended by the `intent-probe-isolation` unit, 2026-10-21: **the probe's phrase directory is
probe-owned** — `AppBootstrap.configure` gains a defaulted `intentPhraseDirectory`, the probe
passes an empty temp directory, and `PROBE-INTENT-DEFAULT` reports `store.location=temporary`.
`resolver=` no longer depends on whose machine ran the probe. **The `directory seam that isolates
PROBE-INTENT-DEFAULT from the real phrase file` follow-on retires from the remaining-machinery
list.** Test floor: **3311**.)*

*(Amended by the `intent-ask-display-names` unit, 2026-10-21: **the ask speaks names** — the
enablement catalog's `ToolReference` carries a display name supplied by the composition root
(known agent presets keep their name; every other id is spoken as words, with the resolver's
`providerID/toolID` fallback when an id has no word characters). The rescue seam is a defaulted
`displayName` closure on `composeIntentWiring`; both intent compositions pass it. **The `spoken
display names for the ask` follow-on retires from the remaining-machinery list.** Test floor:
**3313**.)*

*(Amended by the `action-card-session-guard` unit, 2026-10-21: **the guard's clear half ships** —
every `.stopped` session effect dismisses any armed confirmation card, so a card armed just
before the hotkey does not wait for a yes after the user has moved on. The arm-time refusal
(`sessionInFlight`) already shipped; this closes the pair. **The `session guard` item retires
from the remaining-machinery list; `spoken confirm/decline (N2)` remains.** Test floor:
**3314**.)*

---

## C14. Model registry + out-of-tree provider proof · P5, week 23+

**Why it matters.** Two things at once. For users: managing models in-app instead of by hand. For the project: **the only honest test that any of our seams are real.** If someone outside the repository can add an ASR engine that the core has never heard of and it just works, the pluggable claim is true — and by direct implication, the hosted tier slots in without a rewrite. If they can't, every seam above is decoration and we should find that out now rather than at the moment we need it.

**What we build:**
- In-app model management for ASR and TTS: browse, download with progress, switch, remove, see disk usage.
- A documented **provider registration API** so an engine can be contributed without forking.
- **A reference out-of-tree provider**, built in a separate repository, that the core has zero knowledge of.
- An "add your own engine" contributor guide written *from* that reference implementation, so it can't drift from reality.

**Acceptance (test-first):** An integration test loads the out-of-tree provider and runs the **full C2/C3 fixture suite** through it, asserting **zero changes to core source** were required. A registry test asserts download-verify-switch-remove round-trips cleanly and that removing the active model degrades to a fallback rather than breaking dictation.

**Pluggable seam:** all of them, finally proven rather than asserted.

**Dependencies:** C2, C3, C5, C9.

---

## C15. Dictation benchmark · P6, M0

**Why it matters.** Wispr's advantage starts with evaluation on real dictations, not read-speech
leaderboards. Before a model changes, Vocca needs a private, reproducible yardstick that measures
the words users care about — names, project/file terms, coding jargon, harness skill mentions —
and the failure modes context biasing creates (false flips, context hallucinations/dumps).
Without it, "more accurate" is an opinion and every training change is unfalsifiable.

**What we build.**
- A checked-in **corpus schema + manifest validator** and a **private corpus** (outside git) from
  the founder and consenting testers: starts at 2–5 hours, grows toward 10+ hours; speaker-disjoint
  train/eval splits; everyday, coding/Claude Code/Codex/OpenCode, harness-skill, short 1–2-word,
  noisy/quiet/whisper/far-field and dictionary-entity categories.
- A **CLI benchmark runner** producing Markdown + JSON reports, reusing existing WER
  normalization (`Tests/HarnessTests/WER.swift`), latency fixtures, and cleanup scoring patterns.
- Metrics: WER; **B-WER** (oracle/context terms) and **U-WER** (other words); entity recall;
  false-flip rate; context-hallucination rate; context dumps; ready-to-send zero-edit rate;
  streaming first-partial latency/revision rate/finalization; peak memory/disk/load time.
- Recorded baselines for shipped engines (Parakeet, whisper.cpp, optional Nemotron preview) plus
  rules cleanup + dictionary; optional founder-run BYOK cloud references (never in CI, labelled).

**Acceptance (test-first).** Schema tests reject malformed manifests, invalid splits, speaker
leakage, missing consent for non-public clips, bad tags. Metric tests pin WER, B-WER/U-WER,
entity recall, false-flip, hallucination/dump counting and scorer determinism. A real baseline
run writes an aggregate report with command, date, environment, model versions and counts. No
raw personal audio/transcripts in git; no app runtime change; zero-network probes stay green.

**Pluggable seam:** evaluation harness (no app seam); its manifest/report format is the contract
every later candidate and training tool consumes.

**Dependencies:** none.

*(Shipped 2026-12-29: `Tools/DictationBench` Python stdlib harness + 18 tests, `EngineRunner`
standalone Swift tool driving shipped Parakeet/Whisper engines, synthetic checkout-safe seed corpus
(13 clips/42.5 s), and baseline report `docs/planning/own-speech-model/baselines/2026-12-29-seed-baseline.md`
(+ `.json`). Real private dictation corpus still pending founder recordings; the synthetic baseline
is machinery only and not an accuracy claim. No app target/test-floor change.)*

---

## C16. Contextual engine spike · P6, M1

**Why it matters.** Picking a base model and runtime from model cards is how months disappear.
Vocca needs same-corpus numbers on its own dictation and a measured answer to "does
inference-time context help or hallucinate?" before committing to training — and it needs to know
whether a candidate can actually run on Apple Silicon within the local latency/memory budget.

**What we build.**
- Candidate adapters in the M0 evaluation tooling: **Qwen3-ASR 0.6B / 1.7B** (Apache-2.0,
  context biasing) and **Nemotron 3.5 ASR Streaming 0.6B** (OpenMDW-1.1, NeMo), plus Parakeet/
  Nemotron word boosting via NeMo where practical.
- Context-condition matrix: no context; distractors only; oracle + distractors; hard phonetic
  distractors; dictionary sizes 100/500/1000/2000; partial oracles. Metrics per C15.
- **Apple Silicon runtime spike:** load time, peak memory, disk, final latency, streaming
  first-partial latency/revision rate for quantized variants; explicitly verify whether Qwen3's
  streaming path is a re-decode / batch-only on local runtime.
- A verdict report naming the M3 base model, runtime, quantisation and licence notes.

**Acceptance (test-first).** Same-corpus candidate comparison with recorded metrics, environment
and latency/memory; a founder-accepted verdict naming base + runtime; scripts/configs checked in,
weights not; no app default/behavior change; zero-network green.

**Pluggable seam:** evaluation adapters + verdict; feeds C17 context format and C18 training base.

**Dependencies:** C15.

*(Shipped 2026-12-29: `Tools/ModelEval` MLX spike + streaming probe; 0.6B-8bit and 1.7B-4bit
evaluated across 9 context conditions on the synthetic seed corpus; report
`docs/planning/own-speech-model/spikes/2026-12-29-m1-contextual-engine-spike.md` (+ summary JSON).
Verdict: Qwen3-ASR-0.6B primary M3 base, 1.7B-4bit accuracy upgrade; contextual SFT required;
Nemotron/NeMo word boosting not evaluated (runtime absent). No app/default change.)*

---

## C17. Context vocabulary · P6, M2

**Why it matters.** Training contexts must match inference contexts, and Vocca's private context
— dictionary, active project, local harness skills — is the advantage a cloud dictation product
does not have. A canonical local context builder is both the inference input and the training
data contract.

**What we build.**
- A Foundation-free deterministic **`DictationContext`** (ordered bounded entries with phrase,
  provenance, optional weight; ranking; caps refuse never clamp; canonical serialisation).
- Sources: user dictionary; active project name/file-directory identifiers via existing
  active-project/context-consent seams (names/metadata only, never file contents); harness skill
  names/aliases from the existing frontmatter-only local skill catalog; optional captured
  corrections only when M5 opt-in is on.
- Safety: existing per-app context consent; no consent → no context; exclude dotfiles, `.env*`,
  key/cert-like names and secret-looking tokens; cap entry count/length; session-only, never
  logged, zero network.
- Additive context channel on the ASR/candidate path (default empty; current engines ignore it);
  fixture snapshots; `ARCHITECTURE.md` update if a public type/API lands.

**Acceptance (test-first).** Tests prove deterministic order, caps, consent denial → empty,
secret/dotfile exclusion, no file-content read, no entry logging, no network; canonical fixture
snapshots; default path byte-identical with no context; zero-network and transcript-loss tests
green.

**Pluggable seam:** `DictationContext` + additive optional engine context channel (current
`ASREngine` implementations may ignore it until an experimental model consumes it).

**Dependencies:** C15 (benchmark fixtures); can run parallel to C16.

*(Shipped 2026-12-29: `DictationContext`/`DictationContextBuilder` + additive `ASREngine`
context-aware `transcribe(_:context:)` default in `VoccaCore`; `ProjectVocabularyReader` in
`VoccaContext/Skills/` (metadata-only via `HarnessSkillFileSystem`, secret/hidden exclusions);
`DictationContextTests` +7; test floor 3427; `ARCHITECTURE.md` amended. No engine consumes context
yet; no composition-root change.)*

---

## C18. Contextual SFT · P6, M3

**Why it matters.** Vanilla context prompting on real short/noisy audio hallucinates dictionary
terms and can make WER worse; contextual SFT with realistic mixtures is the highest-leverage
post-training step and transfers across domains. This is the first model that can plausibly beat
the shipped default on Vocca's own terms.

**What we build.**
- Python/ML training tooling under `Tools/ModelTraining/` (not shipped app targets): data prep,
  context-mixture builder, SFT configs, reproducibility manifest, licence ledger.
- Data mix: licence-audited open speech corpora, synthetic/augmented data (TTS + noise/volume/
  SpecAugment), and consented founder/tester dictations; speaker-disjoint untouched test split.
- Context mixtures from C17's canonical format: no context, distractors-only, oracle+distractors,
  partial oracle, phonetically similar distractors, varying list sizes.
- SFT checkpoint (LoRA/full per C16 verdict) stored outside git; model card started; bench report
  comparing base vs SFT on C15 metrics, including streaming; go/no-go recommendation for C19 and
  any default-swap gate.

**Acceptance (test-first).** Reproducible run/configs; dataset/licence manifest; bench report
with deltas and environment; **no-context WER not regressed** versus candidate base within the
agreed tolerance, and with-context entity recall/WER improved without exceeding the agreed
false-flip/hallucination bar. A negative result is recorded, not hidden.

**Pluggable seam:** model artifact (weights + manifest) consumed by C19; no new app seam.

**Dependencies:** C16 (base/runtime verdict), C17 (context format).

*(Shipped 2026-12-29 as synthetic smoke; production gate open: `Tools/ModelTraining`
generator/trainer; 44-clip/220-row mixture corpus (training voices disjoint from seed);
decoder-only LoRA r=8 1ep lr 5e-5 checkpoint; report `docs/planning/own-speech-model/sft/2026-12-29-m3-contextual-sft.md`.
M0 seed drift: no-context WER 0.0635→0.0556; full-context WER 0.0238→0.0079, recall
0.9394→0.9697; distractor-only false-flip/halluc 0.087/0.154→0. Weights at
`.build/m3-output/lora-clean-decoder-1ep/merged` (sha256 fba93b67…, dev-only TTS provenance — not
publishable; no real/consented/open corpus data yet). 2026-12-30 clean follow-up: LibriSpeech
2-condition + 2× no-context (20,940 rows, 5,235 steps) selected; held-out 300-clip WER
0.0208→0.0192 / contextual 0.0206→0.0190, seed 0.0635→0.0794 / 0.0238→0.0397; hosted at
`haqaliz/vocca-qwen3-asr-contextual-0.6b`; report
`sft/2026-12-30-clean-open-data-sft.md`.)*

---

## C19. Experimental model engine · P6, M4

**Why it matters.** A checkpoint in a bucket helps nobody. This turns the trained model into a
real local engine behind the existing `ASREngine` seam, proves Apple Silicon runtime/fallback, and
ships it without endangering the default path or the local-first promise.

**What we build.**
- Packaged runtime for the selected model (CoreML/MLX/quantized per C16 verdict); if final-only,
  pair with the existing fast streaming preview engine and reconcile final text through the
  existing live-edit path.
- Model manifest (identity/version/size/checksum/licence/attribution) reusing existing model
  download/verify/store machinery; explicit user-initiated download only (no launch/idle network).
- Settings → Speech **Experimental** engine row, off/unselected by default; switch/remove model;
  download progress; attribution/limitations copy; fallback on missing/failed model.
- Real-runtime bench report (p50/p95, first partial, revision rate, memory, disk) + SMOKE step;
  docs updates; `THIRD_PARTY_NOTICES.md`/README/Product Spec copy. C14's broader provider/registry
  proof remains separate.

**Acceptance (test-first).** Stubbed tests: absent/load-failure model degrades to default with
transcript delivered; download/verify/switch/remove round-trip; mid-session switch refused;
experimental engine uses normal final/cleanup/injection/failsafe path; zero-network probes green
default and uninstalled; full suite/test floor updated deliberately; real-machine SMOKE recorded.
Parakeet remains default in this milestone.

**Pluggable seam:** existing `ASREngine` + model store (additive tier).

**Dependencies:** C17, C18.

*(Shipped 2026-12-29 as dev-preview: `EngineCandidate/EngineTier.experimentalQwen*`, pinned
manifest `qwen3-asr-contextual-0.6b-lora.json`, `ExperimentalModelEngine` + Python/MLX bridge
with Parakeet fallback and context-aware transcribe, Settings row copy, provisioning script,
`THIRD_PARTY_NOTICES`/SMOKE 175, report `docs/planning/own-speech-model/m4/2026-12-29-m4-experimental-model-engine.md`.
G5 deliberately re-anchored `717ca0bb…`→`b4f699ed…`; tests +6; floor 3433. 2026-12-30: clean
LibriSpeech checkpoint hosted at `haqaliz/vocca-qwen3-asr-contextual-0.6b`, manifest/G5
re-anchored (`1f1ba908…`→`cbb1e383…`), frozen PyInstaller MLX bridge runtime added
(`Scripts/build-experimental-bridge.sh`); report
`docs/planning/own-speech-model/sft/2026-12-30-clean-open-data-sft.md`. Limits: runtime not
bundled in public app, batch-only, no UI click-through; Parakeet default unchanged.)*

---

## C20. Correction capture · P6, M5

**Why it matters.** Wispr's strongest data signal is opt-in corrections from real dictations —
the actual words and acoustic conditions users hit. For a local-first product this must be
built privacy-first or not at all.

**What we build.**
- Default-**off** opt-in capture setting with plain copy naming what is stored locally (audio
  clip, engine hypothesis, final/corrected text, timestamp, optional context metadata), size cap,
  per-record preview/delete. No background recording; no automatic upload; zero new network paths.
- Correction link: capture final text; detect edits via read-back where available and/or local
  review-sheet correction of the last dictation (tech plan decides the reliable minimal surface).
- Versioned local dataset store + explicit export bundle via file picker; redaction/review;
  consent metadata. No uploader in this milestone; C21 consumes exports/consented data offline.

**Acceptance (test-first).** Default-off tests prove no capture files/dirs and zero network;
opt-in write/read/delete/export round-trip; schema rejects missing consent; logs carry no content;
UI copy pins + SMOKE flow; docs updated.

**Pluggable seam:** local correction store + export bundle format (separate from training tools).

**Dependencies:** C15 (corpus conventions); can start after C15; recommended after C19.

*(Shipped 2026-12-29: default-off `CorrectionCaptureStore` (local `consent.json`/`records.json`/
`recordings/*.wav`, edit/delete/clear/export JSONL, 200-record cap) + `CorrectionCaptureEngine`
wrapper wired through `AppBootstrap.makeResolver`; General-tab section in
`CorrectionCaptureSettings.swift`; `SettingsBindings` closures; tests +5; floor 3438; G5
re-anchored `b4f699ed…`→`5f77ca4b…`. Limits: captures raw ASR + audio, cleaned-final/AX edit
detection deferred; no playback; export writes JSONL to Downloads; SMOKE 176. Follow-on
2026-12-29: cleaned final text now captured (`cleaned_transcript`), `CorrectionCaptureInjector`
decorates the dictation injector, G5 `AppBootstrap.swift` re-anchored `5f77ca4b…`→`1f1ba908…`;
`Tools/ModelTraining/import_correction_corpus.py` imports exports into consent-gated private
bench/SFT corpora; floor 3442.)*

---

## C21. GRPO post-training · P6, M6

**Why it matters.** RL closes the teacher-forced/autoregressive gap and can optimise exactly what
dictation cares about: entity recall without false flips, noisy/short audio, and real corrections.
Wispr's Canto post and Apple's frontier ASR paper both show GRPO adds real but bounded gains over
SFT — so it runs only after C18's checkpoint and C20's data pipeline exist.

**What we build.**
- Forced-alignment + **edit-grafting** pipeline (likely Qwen3-ForcedAligner-0.6B or the chosen
  model's aligner) separating likely ASR errors from user rewrites/mind-changes; unit tests for
  both; speaker-disjoint splits; provenance ledger.
- GRPO pipeline with `1 − WER` reward + Entity-GRPO-style entity-recall bonus and false-flip
  penalty, trained over no-context/distractor/oracle-plus-distractor mixtures; record sampling
  temperature/KL/SpecAugment/rollout settings; checkpoint selection on held-out bench.
- Streaming evaluation; report with SFT-vs-RL deltas, confidence/paired bootstrap where feasible,
  hallucination/false-flip/latency checks; model card/provenance update; artifact plugs into C19.

**Acceptance (test-first).** Edit-grafting unit tests (ASR error vs rewrite); reproducible RL
run/config; bench report showing incremental gain or honestly reporting a negative; data/licence
ledger complete; no app code changes beyond model artifact compatibility; no hallucination/
false-flip/latency regression.

**Pluggable seam:** model artifact (drop-in update through C19); no new app seam.

**Dependencies:** C18, C20.

*(Shipped 2026-12-29 as smoke/negative: `Tools/ModelTraining/edit_grafting.py` + 6 Python tests;
`grpo_post_training.py` proto-GRPO decoder LoRA with `1−WER` + entity reward and group-relative
advantage-weighted NLL; 8-step smoke checkpoint outside git; report
`docs/planning/own-speech-model/m6/2026-12-29-m6-grpo-post-training.md` + metadata/summary.
Headline seed conditions unchanged vs M3 SFT; slight regressions on distractors-only/context_100;
false-flip/hallucination 0; context_2000 stress improved; **not promoted** — M3 SFT remains M4
model. Limits: synthetic target/confused candidates not policy rollouts; forced-aligner model not
run; TTS-only data.)*

---

## Capability → phase map

| ID | Capability | Phase | Seam established or proven |
|----|-----------|-------|----------------------------|
| C1 | Audio capture + global hotkey | P0 | `AudioCapture` |
| C2 | Local ASR (Parakeet/FluidAudio) | P0 | `ASREngine` ← **hosted slots in here** |
| C3 | Second ASR engine (whisper.cpp) | P0 | `ASREngine` *proven* |
| C4 | System-wide injection ladder | P0 | `TextInjector` |
| C5 | Deterministic cleanup + dictionary | P1 | `CleanupProvider` ← **hosted slots in here** |
| C6 | LLM cleanup (Ollama + BYOK) | P1 | `CleanupProvider` *proven* |
| C7 | Latency, warm start, widget streaming | P2 | `ASREngine` streaming capability |
| C8 | Injection matrix + strategy memory | P2 | `InjectionStrategyStore` |
| C9 | Kokoro voice output | P3 | `SpeechSynthesizer` ← **hosted slots in here** |
| C10 | Streaming turn-taking + barge-in | P3 | `VoiceActivityDetector`, `TurnDetector` |
| C11 | Dual mode | P3 | `SessionMode` |
| C12 | Context provider | P4 | `ContextProvider` — *local only, by design* |
| C13 | Actions and MCP | P4 | `ActionProvider` |
| C14 | Model registry + out-of-tree proof | P5 | all, proven |
| C15 | Dictation benchmark | P6 (M0) | evaluation harness (no app seam) |
| C16 | Contextual engine spike | P6 (M1) | eval adapters + verdict |
| C17 | Context vocabulary | P6 (M2) | `DictationContext` + optional ASR context channel |
| C18 | Contextual SFT | P6 (M3) | model artifact |
| C19 | Experimental model engine | P6 (M4) | `ASREngine` + model store (additive tier) |
| C20 | Correction capture | P6 (M5) | local correction store + export bundle |
| C21 | GRPO post-training | P6 (M6) | model artifact |

---

## Guardrails

Every capability above is checked against these before it ships. A capability that fails one is wrong, however useful it looks.

1. **No transcript is ever lost.** Every path terminates in recoverable text. This has no acceptable non-zero failure rate.
2. **Zero network calls in the default configuration.** Asserted by a CI test (C6) that is a permanent release blocker. Egress is opt-in and badged at the point of use.
3. **macOS only.** No cross-platform abstraction is built speculatively. Cross-platform is a decision for after the macOS experience is genuinely good, and premature abstraction for it would cost us the ANE path.
4. **No cloud in the OSS core.** BYOK is the user bringing *their* endpoint, not us shipping ours. The hosted tier is a later, separate, opt-in layer.
5. **The local core is never crippled.** A hosted provider may only ever be *added* to a seam. No local implementation is removed, degraded, or feature-gated to create upsell pressure. If this rule is ever violated, the open-core promise is broken and the project has lost the thing that made it worth building.
6. **Dictation before assistant.** No capability from C9 onward begins before the P2 gate passes — and that gate requires **external** confirmation of dictation parity, not the founder's own satisfaction. This is the guardrail against the most likely failure mode: polishing dictation forever and never shipping the wedge.
7. **Every seam ships with two implementations.** One implementation and a promise is not a seam.
