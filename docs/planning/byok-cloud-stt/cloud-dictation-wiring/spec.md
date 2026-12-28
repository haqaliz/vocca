# Aspect spec — `cloud-dictation-wiring`

**Parent PRD:** `docs/planning/byok-cloud-stt/prd.md` · **Modules:** `VoccaBootstrap`,
`VoccaCore`, `VoccaASR` (cloud adapters), `VoccaUI` (egress/badge wiring as needed) ·
**Depends on:** `cloud-stt-seam`, `cloud-providers-deepgram-assemblyai`,
`cloud-settings-keychain`, and shipped `live-partials` M2/M3 · **Milestone:** M4.

## Problem slice

Once the seam, adapters and settings exist, nothing uses them during a dictation. The
dictation loop currently resolves one local `ASREngine`, feeds `SpeculativeFeed` chunks to it
through the live pipeline (`live-partials`), and routes the final through cleanup → injection
→ failsafe → audit → record. Cloud mode must reuse that loop and bubble without becoming a
second path with diverging failure semantics.

## In-scope requirements

1. **Session route.** When cloud transcription is enabled + configured (key present), a
   dictation session streams audio to the selected provider instead of the local streaming
   engine:
   - connect/session start at dictation start (never at app launch or while idle);
   - send 80–100 ms PCM16 chunks as audio arrives during RECORDING (from the live feed path
     established by `live-partials`, honoring the existing session ceiling/capture path);
   - provider partial snapshots flow into the same `PartialTranscriptSink` / live bubble
     (muted provisional, hidden until first partial, kept through final, collapse on cancel —
     D11);
   - on key-up: `finish()` flushes the provider final; map to a `Transcript` with a non-local
     `EngineIdentity` (e.g. `cloud.deepgram.nova-3` / `cloud.assemblyai.stt-3.7-realtime`,
     `isLocal: false`, honest provider/model display names) and route through the existing
     `routeFinal` (cleanup, ladder, failsafe, audit, record finalization) exactly once;
   - partials never reach the injector; zero-injection-before-final guard applies to cloud
     sessions too.
2. **Every terminal closes the socket.** Key-up (after final or bounded timeout), Escape/
   cancel (immediate close, `.aborted`, no injection), session ceiling, `captureUnavailable`,
   app quit and mic/audio errors all close the cloud session (and do not start one if the
   session never began). AssemblyAI session-time billing makes this mandatory. No socket
   survives a session; a second session opens a fresh one.
3. **Failure semantics (D7).**
   - **Before any audio frame is sent** (missing key unexpectedly, connect/DNS fail, handshake
     auth failure, timeout before first send): run the **same session locally** via the stored
     local engine and surface a visible notice that cloud could not start and local was used;
     no double charge since no audio reached the provider (connection/auth failures only).
   - **After at least one audio frame is sent**: end with a clear reason-only failure notice;
     no local retry, no silent second engine. 401/403 maps to a "check your API key in
     Settings → Speech" message; network/timeout/provider errors map to honest failure copy.
     Partial text on screen must not look delivered.
   - Cancel (Escape) is never an error notice: `.aborted`, close immediately, collapse bubble.
4. **Egress badge / privacy.** While cloud transcription is enabled+configured, the persistent
   egress badge is active with endpoint/provider hover copy (from M3); during a cloud session
   the badge truthfully reflects that audio is leaving the machine. Default config (off)
   remains zero-network; a probe with a scripted cloud transport drives the wired fake path
   under the zero-network interposer and asserts partials/final/zero-injection-before-final
   without any network dial.
5. **Provider-local fallback dependency.** The fallback path needs a prepared local engine;
   if cloud is enabled but the local engine/model is not ready, fallback honors the existing
   readiness/refusal surface (never a silent second error). Decide exact order in tech plan.
6. **Record & ledger honesty.** Session records attribute the cloud engine identity; latency/
   timing spans stay within the closed-span contract (same rule as `live-partials`: no
   pre-key-up budget claim; cloud provider time recorded honestly if a span exists); usage
   ledger/session kind unchanged except identity attribution; no cloud minutes/spend tracking
   (D8).
7. **Probe, tests & SMOKE.** Scripted-provider integration tests cover: live partials during
   recording, final route, cancel close, all terminals, fallback-before-audio, failure-after-
   audio, 401/403 copy, provider switch; a probe drives the composed fake cloud path inside
   the interposer; `SMOKE_CHECKLIST.md` steps written for real Deepgram and AssemblyAI
   dictations with real keys (founder-run, recorded, never gated) including the "turn off cloud
   → local works" and badge checks; test floor raised; G5 deliberate re-anchors.
8. **Docs.** `ARCHITECTURE.md` (cloud STT seam, transport permit, session lifecycle),
   `PRODUCT_SPEC.md` (cloud transcription settings/live/badge/failure copy), `STATUS.md`
   honesty block (no real provider run in CI; vendor latency/accuracy not claimed) updated.

## Out of scope

- Provider wire protocols (M2), settings/Keychain (M3), seam/transport (M1).
- Cloud cleanup/TTS/converse; other providers; retry/backoff across sessions; idle sockets.

## Acceptance criteria (written first — RED)

- `A1` — With cloud enabled+configured and a scripted provider transport: partials reach the
  bubble/sink during RECORDING (before key-up), the injector ledger stays empty, one final
  routes through cleanup/injection, and the session record carries the non-local
  `EngineIdentity`.
- `A2` — Every terminal closes the cloud session: key-up-close, Escape immediate close with
  `.aborted` and no injection, ceiling, captureUnavailable, quit; no socket exists after the
  session; second session gets a fresh one.
- `A3` — Failure before first audio frame → same session completes locally with visible
  fallback notice and local record attribution; no partials/final lost.
- `A4` — Failure after audio sent → reason-only failure notice with auth hint on 401/403;
  no local retry; no partial mistaken for delivered; record finalized `.failed` per existing
  failed-transcription rules.
- `A5` — Cancel path closes transport immediately and produces no error notice; partials
  collapse (with M3 bubble rules).
- `A6` — Egress badge states: off → none; enabled+configured → active with provider endpoint
  copy; combined with cleanup egress truthful; scripted cloud probe green under zero-network
  interposer; default zero-network probe unchanged.
- `A7` — Session attribution/ledger tests; closed-span contract green; no key/transcript in
  logs; all lints boundaries green; SMOKE steps added; test floor raised.

## Dependencies / sequencing

- Requires shipped `live-partials` live consumer + bubble; M4 is the last milestone.
- Touches `AppBootstrap` (cloud route, egress fold, key read at session start, probe),
  session record/attribution types, and possibly `WidgetEgressState` — coordinate the
  deliberate G5 re-anchor once.
- Real provider pivots (exact close/terminate/timeout) depend on M2's verified constants.

## Open questions (decide in tech plan)

- Where the cloud route decision lives in the dictation loop (resolver slot vs router branch
  per session) while keeping one live pipeline path and exact-once record finalization; implies
  how missing-key/fallback-before-audio is sequenced without racing the feed.
- How to define "before any audio is sent" precisely (transport connect+auth ack vs first
  binary frame) and how the fallback switches to the local engine mid-session without losing
  already-buffered audio (the feed has buffered chunks from session start; fallback must
  replay the whole session's audio into the local stream).
- Bounded finalize timeout per provider (research suggests ≤2 s; tune) and how the timeout
  interacts with the existing transcribing UI/cancel semantics.
- Whether the provider identity strings are fixed constants in the provider catalog and how
  the transcript/audit/ledger display names read (e.g. "Deepgram Nova-3 (BYOK)").
- Whether cloud sessions require the local engine to be prepared before starting (for
  fallback) or lazily on fallback only; startup cost/UX trade-off.
