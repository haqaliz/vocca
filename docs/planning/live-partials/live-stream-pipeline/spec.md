# Aspect spec — `live-stream-pipeline`

**Parent PRD:** `docs/planning/live-partials/prd.md` · **Modules:** `VoccaCore`,
`VoccaBootstrap` (+ tests; `VoccaAudio` only if feed changes are needed) · **Depends on:**
nothing (stub engine proves the path; real streaming engine lands in M1/M4) ·
**Milestone:** M2.

## Problem slice

`SpeculativeFeed.start()` runs at `.opening` and yields 50 ms chunks into an `AsyncStream`,
but `AppBootstrap.deliver(.ended(.completed))` only calls
`pipeline.routeStreaming(chunks:target:sessionID:)` after the session has ended. The engine
therefore consumes buffered chunks after key-up; no partial exists during `.recording`.
`DictationPipeline` owns the decision table and finalization; the router owns the session
lifecycle and the feed's start/terminate/cancel.

This aspect moves stream consumption into the live session: while recording, engine partials
flow to `PartialTranscriptSink`; at key-up the stream closes and the engine's final takes the
existing `routeFinal` path. Nothing about partial visibility or UI changes here.

## In-scope requirements

1. **Live stream consumption.** For a completed session, start consuming `engine.stream(chunks)`
   when the session begins (at the same boundary the feed starts, before/at `.recording`,
   not at `.ended`), so chunks are consumed as they arrive during recording. Partials
   (`isFinal == false`) emit to `partialSink` as they arrive. Exactly one final
   (`isFinal == true`) terminates the stream and routes through `routeFinal` (cleanup →
   injector ladder → failsafe → audit → session record), byte-identical in decision semantics
   to today's final route.
2. **Terminal semantics, exactly once.**
   - `.ended(.completed)`: terminate the feed with the captured audio (closing the chunk
     stream); the live consumer drains to the engine's final then finalizes the record once.
   - `.ended(.cancelled)`: cancel the live consumer + feed; close record `.aborted`, no final,
     no injector touch (never route a cancelled outcome through streaming as `.emptySkip`).
   - `.captureUnavailable`: cancel/close consumer + feed; keep existing record/notice rules.
   - Escape during transcribing: cancel the route task, `.aborted`, no injection.
   - No terminal leaves an orphan task or an open stream; a second session starts fresh.
3. **Ownership / feed contract preserved.** `SpeculativeFeed` remains the ring's one
   consumer (50 ms cadence, per-session reset, one-shot terminate/cancel, nothing read while
   idle). The live consumer is the one reader of `feed.chunks` for that session.
4. **Partial-only guard.** The `TextInjector` is never called before the final; the
   zero-injection-before-final acceptance runs over a live session (partials observed in the
   sink while the injector ledger is empty; then one injection with the final). Non-streaming
   engines (batch default: one final, no partials) work through the same path with no branch
   on `supportsStreaming`.
5. **Latency ledger / instrumentation.** Preserve the closed four-span contract and existing
   ledger rows honestly. Pre-key-up streaming work is display/accumulation and carries no
   latency-budget claim (the `speculative-asr` decision); record how the ASR span is measured
   after the move (tech plan must name the exact rule; no silent redefinition). Existing
   latency/probe assertions are updated deliberately where the old key-up-entry assumption
   was pinned.
6. **Composition & probes.** `AppBootstrap` wires the live route (partial sink remains the
   widget store fold); scripted-input probe/test proves partials arrive **before** key-up and
   the final arrives after key-up with zero injection before the final. G5 pin re-anchors are
   deliberate and recorded.
7. **Bubble toggle hook (prepared).** Provide the seam/toggle check point for M3 without
   requiring a second pipeline rewrite (e.g. sink/wiring respects the setting in M3; this
   aspect keeps the sink as the single partial destination).

## Out of scope

- Rendering the bubble or adding the Speech toggle (M3).
- Adding/changing models, picker rows, downloads (M1/M4).
- Changing capture, format conversion, endpointing, cleanup, injection ladder, failsafe,
  audit or wake/ceiling logic.
- Cloud providers.

## Acceptance criteria (written first — RED)

- `A1` — Over a scripted growing feed + streaming stub engine, partials reach the sink
  **during** `.recording` (before `.ended` is delivered), and the injector ledger is empty
  until the final.
- `A2` — `.ended(.completed)` closes the feed stream, the engine emits exactly one final, the
  final routes through the existing decision table once, and the record is finalized exactly
  once.
- `A3` — `.ended(.cancelled)` and Escape during transcribing produce `.aborted`, no injection,
  no `.emptySkip`, and cancel both the consumer and the feed.
- `A4` — `.captureUnavailable` keeps its existing record/notice behavior; no orphan task/feed.
- `A5` — A second session after a completed/cancelled one gets a fresh feed stream and fresh
  live consumer; the first session's final never bleeds into the second.
- `A6` — Non-streaming/batch engines yield one final and no partial through the same live
  path (no branch on `supportsStreaming`; no-branch scan green).
- `A7` — Latency ledger/probe assertions updated deliberately; closed-span contract green;
  composed default facts/probes green (G5 re-anchor recorded if needed).
- `A8` — Live probe (scripted audio) runs inside the zero-network interposer and reports
  partials-before-key-up + zero-injection-before-final; test floor raised.

## Dependencies / sequencing

- Independent of M1. M3 needs a partial source to display; it can develop against a stub
  sink/probe before M2 merges, but real bubble behavior ships after M2.
- Modifies `AppBootstrap` and `DictationPipeline`, so coordinate G5 re-anchors with M3/M4.

## Open questions (decide in tech plan)

- Is the live route a new pipeline method (e.g. `streamLive(...)`) or does `routeStreaming`
  become a long-lived session task whose final is awaited at `.ended`? Decide from exact-once
  record and cancellation needs.
- Where does the task live: a root-owned session task in `AppBootstrap` vs inside the
  pipeline? Must survive `.ended` delivery ordering and be cancellable by Escape/terminals.
- Exact rule for the ASR span/ledger after moving consumption pre-key-up (see requirement 5).
- Minimum first-chunk threshold: keep `SpeculativeFeed`'s sub-minimum hold for the configured
  engine; how the per-engine predicate is selected for the new engine (M4 adds it).
