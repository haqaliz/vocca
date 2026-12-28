# Aspect spec — `cloud-providers-deepgram-assemblyai`

**Parent PRD:** `docs/planning/byok-cloud-stt/prd.md` · **Modules:** `VoccaASR` cloud provider
adapters (+ tests) · **Depends on:** `cloud-stt-seam` · **Milestone:** M2.

## Problem slice

M1 defines a provider-agnostic cloud STT session seam over a scripted transport. This aspect
implements the two chosen real providers in the same milestone (D3) so the seam is proven by
two real adapters rather than one:

- **Deepgram Nova-3** (`wss://api.deepgram.com/v1/listen`; `Authorization: Token <key>`;
  `model=nova-3`, `encoding=linear16`, `sample_rate=16000`, `channels=1`,
  `interim_results=true`, mandatory `mip_opt_out=true`; binary PCM16 chunks; results with
  `is_final`/`speech_final`; close/flush via `CloseStream`).
- **AssemblyAI STT-3.7 Realtime** (`wss://streaming.assemblyai.com/v3/ws`; raw
  `Authorization: <key>` header, no Bearer; 16 kHz mono 16-bit PCM; `Turn` events carrying
  transcript/`end_of_turn`/order; `Terminate` on key-up; billed per open session duration so
  close immediately after final).

Exact field names/parameters/opt-out mechanisms must be re-verified against provider docs at
implementation time (docs checked 2026-12-27; preview/version drift is a known risk).

## In-scope requirements

1. **Deepgram adapter** over the M1 transport:
   - Builds endpoint/query/headers as pure testable values; key only in the auth header;
     never logged; never in URLs; `mip_opt_out=true` present in every connection.
   - Sends each 80–100 ms PCM16 chunk as a binary frame; maps provider interim/final result
     messages into cumulative partial snapshots / final; handles `speech_final`/final results
     and ignores/terminates safely on malformed frames; surfaces provider error messages as
     typed failures.
   - On `finish()`: sends the documented flush/close message (`CloseStream` or current docs
     equivalent), waits bounded (e.g. ≤2 s, tunable constant) for the final result, then
     closes the socket/transport unconditionally. On `cancel()`: closes immediately.
2. **AssemblyAI adapter** over the M1 transport:
   - Builds endpoint/query/headers as pure testable values; raw auth header; key never logged/
     in URLs; documented training/retention opt-out applied (if account-level, record that
     fact in Settings copy notes and test the request stays consistent).
   - Sends PCM16 binary frames at the documented cadence; maps `Turn` events (finalized turns +
     active turn) into cumulative partial snapshots and a final; handles `turn_order`/session
     lifecycle errors as typed failures.
   - On `finish()`: sends documented `Terminate` message, waits bounded (≤2 s tunable) for the
     final turn, then closes immediately (session-duration billing safety). On `cancel()`:
     closes immediately.
3. **Shared normalization + error taxonomy.** Both adapters yield the seam's cumulative
   partial/final events; map HTTP/WebSocket/auth failures to `unauthorized` (401/403/key
   rejected), `network` (connect/DNS/close before final), `timeout` (bounded finish exceeded),
   `provider` (error event/malformed); no provider-specific type leaks past the seam.
4. **Provider catalog registration**: fixed model ids and display names/rates wired into the
   M1 catalog (Deepgram `nova-3`, AssemblyAI `stt-3.7-realtime` — exact id from docs pinned
   in tests).
5. **Scripted-transport test suite**: both adapters' handshake/query/headers/audio frames/
   close messages pinned against scripted sockets; incoming event fixtures map to expected
   partial/final sequences; mid-stream close, auth failure, malformed frame, finish timeout,
   cancel paths; no real network calls.
6. **No secret leakage**: tests/source scans assert key never appears in logs/error strings/
   URLs; adapter files name no forbidden network symbols beyond the M1 transport file.

## Out of scope

- The seam/transport implementation itself (M1) and Keychain/settings (M3).
- Other providers; editable model ids; live provider testing in CI (founder SMOKE only).

## Acceptance criteria (written first — RED)

- `A1` — Deepgram adapter request pin: exact URL/query (including `model=nova-3`,
  `linear16`, `16000`, `interim_results=true`, `mip_opt_out=true`) and `Authorization: Token`
  header; audio frames are exact PCM16 bytes; `CloseStream` sent on finish; socket closed.
- `A2` — AssemblyAI adapter request pin: exact URL/query/headers (raw key, no Bearer), 16 kHz
  mono PCM16 frames, `Terminate` on finish, socket closed immediately after final/timeout.
- `A3` — Event mapping rows for both providers: interim/snapshot updates produce monotonic
  cumulative partial text; partials never regress or reset silently; final matches provider
  final; `end_of_turn`/final-turn handling; malformed/unknown events produce typed provider
  errors without crashes.
- `A4` — Error taxonomy rows: 401/403 → unauthorized; connect/early close → network; finish
  timeout → timeout; provider error → provider; cancel → cancelled (no error surface).
- `A5` — Secret scans/tests: the test key never appears in constructed URLs/logs/errors;
  adapter files name no URLSession; the M1 transport remains the only permitted file.
- `A6` — Catalog lists both providers with fixed model ids/rates/display names; copy data
  pinned; no other provider reachable; test floor raised.

## Dependencies / sequencing

- Requires M1's seam, scripted transport and PCM16 helper.
- M3 settings copy needs the provider display/rate/opt-out facts from this aspect; sequence
  catalog facts early or coordinate.
- M4 wiring consumes the adapter factory from the catalog.

## Open questions (decide in tech plan)

- Exact Deepgram close semantics (send `CloseStream` then wait for `CloseStream`/final vs
  `Finalize` message) and how cumulative interim transcripts are assembled from its
  `Results` payloads — confirm against live docs/fixture captures before coding.
- Exact AssemblyAI opt-out parameter name/scope and the v3 message schema for `Terminate`/
  final turn; account-level vs request-level training opt-out affects Settings copy.
- Whether adapters should request `smart_format`/punctuation (Deepgram) or rely on provider
  defaults; transcript output should be reasonable dictation-ready text without conflicting
  with local cleanup stages — decide in tech plan.
- Retry/reconnect: assumed none (single session per dictation); confirm no automatic retry on
  network failure to avoid double billing/audio duplication.
