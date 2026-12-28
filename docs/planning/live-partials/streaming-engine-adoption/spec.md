# Aspect spec — `streaming-engine-adoption`

**Parent PRD:** `docs/planning/live-partials/prd.md` · **Modules:** `VoccaCore`, `VoccaASR`,
`VoccaBootstrap`, `VoccaUI`, model resources/docs · **Depends on:**
`streaming-engine-evaluation` (gate verdict) and `live-stream-pipeline` ·
**Milestone:** M4.

## Problem slice

M1 evaluates Nemotron Speech Streaming EN 0.6B and Parakeet Unified EN 0.6B on our fixtures
against the D8 gate (WER parity-or-better with Parakeet v3 on our fixtures + first partial
within ~500 ms). This aspect turns that verdict into a shipped engine decision: on pass the
chosen streaming-capable model becomes the English default; on fail it ships as an opt-in
tier and the current Parakeet sliding-window adapter is tuned so default users still see
useful live partials. The default engine is wired through the existing picker, manifest
store, download UI, resolver and attribution — no parallel engine path.

## In-scope requirements

1. **Verdict-driven decision (D8).**
   - **Pass:** add the chosen model as an `EngineTier`/`EngineCandidate` and make it the
     fresh-install default English engine (`EngineSelection.defaultSelection`), with the
     existing Parakeet v3 and Whisper tiers still selectable as fallback.
   - **Fail:** ship the best candidate as an opt-in selectable tier (default stays Parakeet
     v3), and tune the current Parakeet TDT v3 sliding-window path (e.g. shorter
     `SlidingWindowAsrManager` chunk/context defaults) with measured WER and first-partial
     numbers recorded against the baseline. Never swap the default without the M1 gate.
2. **Model artifact & provisioning.** Add the shipped manifest (bundle resource, digest/
   checksum verification, `storageID`, download sizes) for the new tier through the existing
   C2 `ModelStore`/`ModelDownloader`/manifest pipeline; verify download/extract/verification
   tests; model licence/attribution recorded honestly (NVIDIA Open Model License / OpenMDW —
   verify per checkpoint). Bundle size shown in the picker row.
3. **Adapter & seam.** The new engine implements `ASREngine` (stream partials → exactly one
   final; batch `transcribe`); FluidAudio stays confined to its permitted file set (amend list
   deliberately if needed); `supportsStreaming` true; engine identity/display name(s)
   (`EngineIdentity`) drive transcript attribution and picker copy; no caller branches on
   engine identity.
4. **Resolution, persistence & upgrade path.** `DictationEngineResolver` constructs/prepares
   the new tier (prewarm, download-ready gating, model-not-ready refusals as today); persisted
   settings from earlier versions decode unchanged (existing selection remains valid);
   changing default never auto-switches a user who already selected another tier (the
   never-auto-switch rule); model store tier-keying tests cover the new tier.
5. **Picker UI.** Engine picker row(s) for the new engine/tier with display name, download
   state, installed/selected states and copy; engine-selection consumption tests updated;
   egress remains none (local-only). Row ordering keeps the default first if the default
   changed.
6. **Defaults, probes & docs.** Update composed-default probes/facts (G5 re-anchor where
   `AppBootstrap`/default selection changes is deliberate and recorded); zero-network probe
   green; `ARCHITECTURE.md`/`CAPABILITY_ROADMAP.md` engine tables updated; `SMOKE_CHECKLIST.md`
   steps for downloading/preparing the new engine and observing live partials with a real
   model (plus real microphone run, recorded never gated); STATUS/CLAUDE.md updated at ship.
7. **Test floor and lints.** New manifest/adapter/picker/resolver tests; no new network
   symbols; module boundaries and all seam lints green; floor raised.

## Out of scope

- Replacing Whisper (a separate candidate study; Whisper remains selectable).
- Multilingual streaming (deferred; candidate Nemotron 3.5 ASR Streaming 0.6B).
- Voxtral Realtime / Moonshine / other models as defaults.
- Cloud/BYOK (separate unit).

## Acceptance criteria (written first — RED)

- `A1` — The M1 verdict is recorded and the selection/default matches it deterministically:
  pass → new streaming engine is `defaultSelection`; fail → new tier is opt-in and default
  remains `parakeetV3`.
- `A2` — New manifest/tier storage: `ModelStoreTierKeyingTests` and manifest digest/
  verification tests pass; download/extract/verify flows covered; tier's `storageID` unique.
- `A3` — Seam-contract tests for the new adapter: partials then exactly one final; batch
  `transcribe` present; below-minimum empty final; cancellation; attribution uses the new
  `EngineIdentity`.
- `A4` — Persisted settings from prior releases decode to their previous valid selection; a
  fresh install gets the new default when the gate passed; user-chosen tier never auto-switches.
- `A5` — Picker renders/downloads/selects the new engine/tier and existing engines remain
  selectable; engine-selection consumption tests updated; copy pinned.
- `A6` — Zero-network probe green; composed default/probe facts updated deliberately with
  the G5 re-anchor recorded; no new `URLSession`/network symbols; FluidAudio seam lint green.
- `A7` — Real-engine streaming acceptance (env-gated, stub in CI) proves the live path over
  the new engine; SMOKE steps written; test floor raised.

## Dependencies / sequencing

- Starts only after M1's verdict; M2 must be in place for live partials over the new engine.
- M3's bubble is engine-agnostic; coordinate any `AppBootstrap`/G5 edits with M2/M3.
- A FluidAudio dependency bump (if needed) must be green before the adapter/manifests land.

## Open questions (decide in tech plan)

- Does the new streaming engine have a separate batch mode (`transcribe`) with batch-equivalent
  output for below-minimum/final parity, or does the adapter fall back to the streaming model's
  own offline/batch mode? Verify from FluidAudio APIs in the M1 spike.
- If the default changes, how are users who never touched the picker migrated — keep stored
  default sentinel (fresh default applies) vs persisted explicit selection? Follow the
  existing persisted-settings sentinel design; decide and test.
- Which exact NVIDIA checkpoint/licence ships (Nemotron Speech Streaming EN 0.6B vs Parakeet
  Unified EN 0.6B) is the M1 verdict; do not pre-decide here.
- Model download size (~0.5–1.7 GB) impact on first-run/onboarding copy and download UX —
  reuse existing download window flow; check whether onboarding needs a sentence.
