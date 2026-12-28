# Aspect spec — `live-transcript-bubble`

**Parent PRD:** `docs/planning/live-partials/prd.md` · **Modules:** `VoccaUI`, `VoccaCore`
(settings persistence), `VoccaBootstrap` (wiring) · **Depends on:** M2 for a live partial
source (view/reducer work can start against the existing store/sink) · **Milestone:** M3.

## Problem slice

`WidgetStateReducer.partialText` stores the bounded newest partial (`WidgetAction.partial(_:)`);
`WidgetStateStore.presentPartial(_:)` is the sink's fold; but `WidgetView` never reads
`partialText` — no bubble, no partial text. `PRODUCT_SPEC.md` has no streaming-partials
contract (the `speculative-asr` record found this gap). The founder chose a bubble under the
pill reusing the reply-bubble pattern (D2): pill stays compact, bubble shows live words while
recording and through transcription, then collapses on delivery. The bubble is display-only;
it never injects or copies into the focused field.

## In-scope requirements

1. **Bubble in the widget.** In `RECORDING` and `TRANSCRIBING` (dictation only), when
   `partialText != nil`, render a transcript bubble beneath the pill:
   - hidden until the first partial (no empty/placeholder bubble before words exist — D6);
   - **muted/secondary provisional styling** while streaming, distinct from delivered text;
   - reply-bubble chrome pattern: card/material surface, hairline, scrollable past the bound
     (`WidgetTiming.maxPartialCharacters`), selectable text, same 420 pt max width;
   - panel refits via the existing `fittingSize` mechanism; never steals focus / never
     becomes key; pointer interactions do not interrupt dictation;
   - VoiceOver accessibility label exposes the provisional transcript (copy pinned in
     `WidgetCopy`).
2. **Lifecycle (D6).** Last partial persists through `TRANSCRIBING`; cleared when the final
   is delivered (`DELIVERED`) and on adoption into any non-dictation state (`IDLE`,
   `OPENING`, `CONVERSING`); Escape/cancel collapses bubble+pill immediately with no leftover
   partial; outside `RECORDING`/`TRANSCRIBING`, a stray `.partial` fold stays dropped (existing
   reducer guard); no partial survives into `DELIVERED`.
3. **Speech setting (D5).** A persisted setting in `Settings → Speech` ("Show live words
   while recording" — final copy pinned in Settings copy) default **on**:
   - when off, partials do not render (sink/wiring or reducer/view gate — decide in tech
     plan; no effect on final transcription/injection, no effect on engine selection);
   - persisted across launches with tolerant decode/default-on for absent key (existing
     settings store pattern); applies at next session start (settings live-controls
     precedent; no mid-session churn unless the existing pattern allows it);
   - hidden/disabled meaning for engines without live streaming is handled naturally (no
     partials arrive; D7). No engine identity branching in the view.
4. **Copy & spec.** Add `WidgetCopy` entries (accessibility labels/labels) and Settings copy
   (label + detail explaining provisional words vs final typed text); update
   `PRODUCT_SPEC.md` with the streaming-partials surface contract (bubble, states, muted
   provisional style, lifecycle, toggle); add a SMOKE step for the founder to observe real
   live words on a real microphone (recorded, never gated).
5. **Invariants & tests.** `WidgetAction` closed set stays unchanged (`.partial` already
   exists); reducer invariant pins continue to prove no partial in non-live states; widget
   view tests/snapshots cover hidden-until-first-word, muted styling, lifecycle, toggle off,
   cancel collapse; no focus/key behavior change; no new network/process symbols.
6. **Reply-bubble reuse without breaking reply rendering.** Sharing chrome/components with the
   reply bubble must keep the CONVERSING reply behavior (and its tests) untouched.

## Out of scope

- The live pipeline/engine changes (M1/M2/M4).
- Showing partials in the target app, in the menu bar, in the onboarding window outside the
  normal widget store path, or persisting them to disk/usage ledger.
- Design changes to the pill's five cues or confirmation card.
- Cloud BYOK UI (separate unit).

## Acceptance criteria (written first — RED)

- `A1` — During `RECORDING` with `partialText != nil`, the widget view renders the bubble
  beneath the pill with provisional/muted styling; with `partialText == nil`, no bubble is
  rendered.
- `A2` — `TRANSCRIBING` keeps the last partial visible; `DELIVERED`/`IDLE`/`CONVERSING`
  render no bubble; a stray `.partial` fold in those states stores nothing.
- `A3` — Escape/cancel collapses bubble immediately; no partial remains copyable/visible.
- `A4` — Bubble fits the reply-bubble chrome rules (bounded text, scroll, selectable,
  420 pt max width) and the panel window resizes to fit without taking focus.
- `A5` — Speech toggle defaults on, persists off/on, and with it off no live partial renders;
  final transcription and injection are unchanged.
- `A6` — VoiceOver label and Settings copy pinned (`WidgetCopyTests`/copy scans); no literal
  copy outside copy files.
- `A7` — `PRODUCT_SPEC.md` streaming contract updated; SMOKE step added; existing reply
  rendering tests, zero-network probe and widget invariants green; test floor raised.

## Dependencies / sequencing

- Consumes the partial sink/pipeline from M2; can develop view/tests against the store before
  M2 lands.
- Touches `AppBootstrap` if the toggle/filter lives in wiring — coordinate G5 re-anchors with
  M2/M4.
- Owns the `PRODUCT_SPEC.md` streaming-partials contract; `live-stream-pipeline` only emits
  partials.

## Open questions (decide in tech plan)

- Does the toggle gate at the wiring/sink (don't fold partials when off) or the reducer/view
  (fold then hide)? Pick the one that keeps the widget store a single source of truth and
  avoids hidden state divergence.
- Exact visual token for "muted provisional" within `VoccaTheme` (existing secondary text
  style vs new token) and whether the bubble needs a subtle live indicator.
- Is the bubble shown in the onboarding TRY IT surface too (if onboarding shares the widget
  store path) — verify the onboarding composition before deciding; default should follow the
  setting, not special-case.
- Accessibility live-region behavior: announce the final only, not every partial (avoid
  VoiceOver chatter); pin the chosen behavior.
