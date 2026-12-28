# PRD: byok-cloud-stt

> **Unit:** opt-in cloud streaming speech-to-text with the user's own API key
> (`byok-cloud-stt`) · **Owner:** aliz · **Date:** 2026-12-27 · **Status:** planning — no code
> until approved.
> **Source:** founder planning session 2026-12-27 (decisions recorded below) + external
> research pass (`reports/Streaming ASR models for Vocca.md`,
> `research_notes/Streaming ASR models for Vocca/cloud-streaming-stt-apis.md`).
> **Authority:** `docs/technical/CAPABILITY_ROADMAP.md` C6 (BYOK cleanup precedent),
> `docs/technical/ARCHITECTURE.md` (I2 zero-network default, H8 transport confinement, BYOK
> key in Keychain), `docs/ROADMAP.md` (BYOK row: opt-in, badged, user's API key),
> `docs/planning/live-partials/prd.md` (live bubble/pipeline this unit reuses).
> **Predecessor:** `live-partials` ships first (D1); this unit is planned now and built after.

---

## Problem Statement

Vocca's dictation is local-only today. Users who prefer a hosted streaming model — for
accuracy, latency, language coverage, or simply because they already pay for an API — have no
path, while the repo already has the clean precedent for user-supplied credentials: cleanup
BYOK (`DefaultLLMTransport`, Keychain key, persistent egress badge, default off, zero-network
default). Meanwhile the research pass shows a crowded but compatible 2026 streaming market:
most providers accept 16 kHz mono PCM16 over WebSocket with a single user API key and return
interim partials plus a final (Deepgram Nova-3, AssemblyAI STT-3.7 Realtime, ElevenLabs,
Soniox, xAI, Mistral, etc.), at $0.12–$1.02/hr list.

There is currently no cloud STT seam, no realtime transport, no key storage for speech, no
settings surface, and no wiring into the dictation session. Also, sending audio off the Mac
is a privacy change that must never happen by default or silently.

**What happens if we don't build this:** users who want cloud accuracy/latency stay on local
only; the "bring your own provider" story stops at cleanup. This unit adds the cloud lane
without weakening the local-first default (I2: default config makes zero network calls — the
zero-network CI interposer stays a permanent release blocker).

## Founder decisions (2026-12-27)

| # | Question | Decision |
|---|----------|----------|
| D1 | Scope | Local live first (`live-partials`), **BYOK cloud second**. |
| D2 | Shape | **Curated providers, opt-in BYOK**; default off; key in Keychain; persistent egress badge; 1–2 real providers first. |
| D3 | First providers | **Deepgram Nova-3 (default)** and **AssemblyAI STT-3.7 Realtime**; both adapters ship in the same milestone (so the seam is proven by two real implementations). |
| D4 | Settings shape | **Speech tab "Cloud transcription (BYOK)" section**: on/off, provider picker, SecureField API key, fixed recommended model shown read-only, list rate. |
| D5 | Consent | **Explicit enable + key is consent**; default off; persistent egress badge while active; matches cleanup BYOK precedent. |
| D6 | Key storage | **Keychain, one item per provider**; keys never in files/logs; each provider's key independently clearable. |
| D7 | Failure behavior | **Local fallback only before any audio is sent**; once audio started streaming to cloud, a failure shows a clear failure notice — never a silent second engine or hidden second charge. |
| D8 | Cost visibility | **Show provider list rate only**; no cloud-minutes ledger or spend estimate in v1. |
| D9 | Key validation | **No test button**; first failed dictation maps 401/403 to a clear "check your key in Settings" notice. |
| D10 | Default provider | **Deepgram Nova-3** preselected when cloud is first enabled. |
| D11 | Live display | Cloud partials use the same live bubble contract as local (`live-partials`, muted provisional, hidden until first partial, kept through final, collapsed on cancel). |

---

## Founder amendment (2026-12-28): expanded curated providers

The founder asked for more BYOK providers and a bigger product explanation. Cloud transcription
now ships **seven curated adapters** behind the same seam — the original Deepgram Nova-3
(default) and AssemblyAI STT-3.7 Realtime, plus **OpenAI gpt-live-transcribe** (24 kHz PCM16
with in-app linear resampling, Realtime transcription session + manual commit), **Google
Gemini Transcribe Live 1** (Gemini Live `BidiGenerateContent` WebSocket, `x-goog-api-key`,
manual activity start/end, 10-minute session cap), **ElevenLabs Scribe v3 Live**
(`xi-api-key`, `input_audio_chunk` manual commit), **Soniox STT RT v6**
(`Authorization: Bearer`, start config + binary PCM16 + empty-frame finish, token-level
final/non-final), and **xAI Grok Voice Transcribe 2.0** (`Authorization: Bearer`, query-param
config, wait for `transcript.created`, binary PCM16, `audio.done`). Every provider has its own
catalog facts (fixed model id, list rate with checked date, egress endpoint, privacy note) and
the same per-provider Keychain item, persistent egress badge, one-socket-per-dictation lifecycle,
pre-audio local fallback, post-audio failure notice, and 401/403 check-key copy. Scripted
transport tests pin request URLs/headers, audio framing (including OpenAI's 24 kHz resample),
partial/final mapping, finish/close messages, auth errors and timeouts; real keyed provider
smoke remains founder-run. README and the landing page now present BYOK as a first-class feature
(local by default; choose your provider for STT and/or cleanup).

---

## Goals & Success Metrics

- **G1 — Two real streaming providers, one seam.** Deepgram Nova-3 and AssemblyAI STT-3.7
  Realtime ship behind one provider-agnostic cloud STT seam; a scripted transport proves the
  contract in CI without any network dial.
- **G2 — Privacy-honest opt-in.** Default config makes zero network calls and cannot construct
  a cloud provider; enabling requires an explicit toggle + key in `Settings → Speech`; an egress
  badge is visible whenever cloud transcription is active; audio only leaves the Mac during a
  dictation session while cloud is enabled. The user can turn it off and return to local.
- **G3 — Live words over cloud too.** While streaming, partials reach the live bubble during
  `.recording`; at key-up the provider is finalized and the final takes the existing
  cleanup → injection → failsafe → audit → record path with a non-local engine identity.
- **G4 — Cost/session safety.** One socket per dictation; opened on session start (never at
  app launch), finished + closed on every terminal (key-up, cancel, ceiling, capture failure,
  app quit); bounded finalize timeout and watchdog; no idle sockets (AssemblyAI bills session
  time including idle).
- **G5 — Failure honesty.** Fail before first audio sent → run the session locally and tell
  the user; fail after audio was sent → clear reason-only failure notice, no silent fallback.
  401/403 produce a "check your API key" action hint.
- **G6 — No regressions.** Local engines, zero-network probe, egress badge, cleanup, test floor
  and all seam lints green (with the deliberate H8 URLSession permit amendment recorded).

**Not claimed:** independent accuracy/latency rankings (provider numbers are vendor-claimed),
actual provider pricing beyond the checked list rates (dated in copy), or that cloud is better
than local for any user.

---

## Milestones / aspects

| Milestone | Aspect spec | Modules | Depends on | Exit gate |
|---|---|---|---|---|
| **M1 — cloud STT seam + transport boundary** | `cloud-stt-seam/spec.md` | `VoccaCore`, `VoccaASR`/transport adapter, tests | — | Foundation-free provider seam + event model; one URLSession-naming transport file (lints amended); scripted transport; zero-network default probe unchanged |
| **M2 — Deepgram + AssemblyAI adapters** | `cloud-providers-deepgram-assemblyai/spec.md` | `VoccaASR` (cloud provider files), tests | M1 | Both adapters' request/response/close semantics pinned against scripted sockets; privacy opt-outs set; auth/error classification; no real network in CI |
| **M3 — Settings section + Keychain** | `cloud-settings-keychain/spec.md` | `VoccaUI`, `VoccaCore`, `VoccaBootstrap`, Keychain adapter | M1 (provider catalog), can parallel M2 | Speech tab section, toggle default off, provider picker, per-provider Keychain items, list rate, egress badge, copy pins; default zero-network |
| **M4 — cloud dictation wiring** | `cloud-dictation-wiring/spec.md` | `VoccaBootstrap`, `VoccaCore`, `VoccaASR` | M1–M3 + `live-partials` M2/M3 | PTT cloud session over live bubble; final through decision table; fallback-before-audio-sent; close on every terminal; probe + SMOKE |

M1 first; M2 and M3 can proceed in parallel once the seam/catalog exists; M4 integrates.
`live-partials` must have shipped its live pipeline/bubble before M4 lands (or M4 waits on
it).

---

## Requirements

### Must-have

- **R1 — Provider seam & catalog (M1).** A Foundation-free core seam for cloud streaming STT
  sessions (start / send 16 kHz mono PCM16 chunks / finish / cancel, yielding cumulative
  partial snapshots + final or typed error) plus a curated provider catalog (id, display name,
  fixed model id, list rate + as-of date, egress endpoint, adapter factory). `VoccaCore` names
  no Foundation/network types; adapters/transport live behind seams.
- **R2 — Transport boundary (M1).** The real WebSocket transport (`URLSessionWebSocketTask` or
  equivalent) is confined to one reviewed file, added to the H8 URLSession permit list (from
  two files to three) and `ARCHITECTURE.md` updated deliberately; tests use a scripted/in-memory
  transport; the default composition never constructs the real transport; `ZeroNetworkTests`
  stay green.
- **R3 — Deepgram Nova-3 adapter (M2).** `wss://api.deepgram.com/v1/listen`, `Authorization:
  Token <key>`, `model=nova-3`, `encoding=linear16`, `sample_rate=16000`, `channels=1`,
  `interim_results=true`, plus mandatory model-improvement opt-out (`mip_opt_out=true`);
  binary PCM16 chunks (~80–100 ms); interim/final result mapping to cumulative partial/final;
  `CloseStream` on key-up and bounded wait for final; socket closed immediately after; error
  mapping.
- **R4 — AssemblyAI STT-3.7 Realtime adapter (M2).** `wss://streaming.assemblyai.com/v3/ws`,
  `Authorization: <key>` (raw, no Bearer), 16 kHz mono PCM16, `Turn` event mapping (current
  turns as cumulative partial, `end_of_turn: true` as finalized pieces/final), explicit
  `Terminate` on key-up + bounded wait then close immediately (session-duration billing); the
  documented training/retention opt-out is verified and applied/tested (if it is account-level,
  the Settings copy must say so honestly).
- **R5 — Settings + Keychain (M3).** Per D4–D6/D8–D10: Speech tab section, toggle default off,
  provider picker default Deepgram, fixed model read-only, SecureField key per provider,
  Keychain item per provider through the existing Security-confined adapter pattern (one file
  permitted to name `SecItem`/`kSec`; extend it for arbitrary service/account rather than
  adding a second Security file), list rate with date/source note, consent copy explaining
  audio leaves the Mac, persistent egress badge while active, no test button, independent
  clear/switch. Missing key keeps cloud unusable with a visible inline state (never silently
  falls back without notice).
- **R6 — Dictation wiring (M4).** When cloud is enabled with a key, a dictation session streams
  audio to the selected provider from the existing mic/feed path; partials go to the same live
  bubble; on key-up finalize → provider final → cleanup → injection ladder → failsafe → audit →
  session record (engine identity non-local, e.g. `cloud.deepgram.nova-3`). Every terminal
  closes the socket; cancellation closes immediately and never injects; session ceiling
  bounds duration. Switching cloud off returns to the stored local engine selection;
  mid-session switches wait until next session.
- **R7 — Failure semantics (M4).** If the provider cannot start or fails before any audio
  chunk has been sent (missing/invalid key at connect, connect timeout, DNS/network failure
  before first send), run the same session locally and surface a visible notice that cloud
  failed and local was used. Once audio has been sent, any failure ends with a clear
  reason-only failure notice (401/403 → "check your API key in Settings → Speech"); no local
  retry, no silent switch. Logs carry no API key or audio/transcript content.
- **R8 — Invariants, probes & docs (M1–M4).** Zero-network default probe unchanged; a scripted
  cloud probe drives the wired fake path inside the interposer and asserts partials + final +
  zero-injection-before-final; egress badge tests both directions; `SMOKE_CHECKLIST.md` steps
  written for real Deepgram/AssemblyAI runs (founder-run with real keys; recorded, never
  gated); `ARCHITECTURE.md`/`PRODUCT_SPEC.md` updated (transport permit, provider section,
  copy); test floor raised; G5 re-anchors deliberate.

### Should-have

- **S1 — Partial cadence sanity.** Provider partials displayed at a readable rate (no UI
  churn faster than a frame; coalesce if the provider floods).
- **S2 — Settings copy states the checked date for list rates** and links provider privacy/
  pricing docs in text (no network fetch).
- **S3 — Provider outage clarity.** Distinguish auth vs network vs provider 5xx in copy where
  cheap; keep taxonomy minimal.

### Nice-to-have (explicitly deferred)

- **N1 — More providers** (Soniox ~$0.12/hr with default ZDR; ElevenLabs Scribe v3 Live
  $0.22/hr 90+ languages; xAI simplest protocol; OpenAI $1.02/hr 24 kHz).
- **N2 — Cloud-minutes tracking / estimated spend / budget cap** (D8).
- **N3 — Key test button / account status** (D9).
- **N4 — Custom/generic OpenAI-compatible endpoint** (earlier option not chosen).
- **N5 — Cloud cleanup provider changes / streaming cleanup** (existing cleanup BYOK
  untouched).
- **N6 — Cloud TTS / converse loop path.**

---

## User Personas & Scenarios

- **The local-first default user.** Never opens the cloud section; zero network calls at
  launch, during dictation, and at quit; every dictation runs the local engine; no egress
  badge.
- **The pro user with a Deepgram key.** Opens Settings → Speech, enables Cloud transcription,
  picks Deepgram (default), pastes key, sees the egress badge and rate; records; muted live
  words appear from Deepgram partials through the bubble; releases; final is cleaned and typed
  into the focused app; record attributes the cloud engine.
- **The user with an AssemblyAI key.** Picks AssemblyAI, pastes key; same flow; socket closes
  right after final so session-time billing stops.
- **The bad-key user.** Enters a wrong key; the next dictation fails at connect (before audio
  sent) → session falls back locally and shows a notice; once audio already streamed and a
  mid-session error occurs → failure notice telling them to check their key in Settings.
- **The privacy switcher.** Turns cloud off mid-day: next dictation uses the stored local
  engine; egress badge clears; key stays in Keychain until explicitly cleared.

---

## Technical Considerations

- **Chosen providers (research, checked 2026-12-27):** Deepgram Nova-3 streaming ~$0.288/hr
  promo (list ~$0.462), `Authorization: Token`, 16 kHz linear16, `mip_opt_out=true` mandatory,
  `/v1/listen`; AssemblyAI STT-3.7 Realtime $0.30/hr billed per open WebSocket session
  (idle counts, auto-close 3 h) → close immediately, `Terminate` on key-up, training opt-out
  required. Neither needs the 24 kHz/commit path OpenAI uses; both fit the 16 kHz PCM16
  canonical seam.
- **Audio path.** Microphone/`AudioBuffer` is already 16 kHz mono float; the cloud adapter
  converts to PCM16 little-endian and sends ~80–100 ms chunks. No format conversion outside
  the cloud adapter; the existing feed/session ownership stays.
- **Module/lint placement.** `VoccaCore` holds the provider seam/catalog/events (Foundation-
  free, no network types). Provider adapters live in an ASR-side module/folder (e.g.
  `Sources/VoccaASR/Cloud/`) and talk only through the transport seam; the real WebSocket
  transport lives in one new file added to the H8 URLSession permit list and documented in
  `ARCHITECTURE.md:16`. The Keychain read/write lives in the existing Security-confined
  adapter (`VoccaText/LLM/SystemKeychainKeyProvider.swift` shape — consider moving/generalizing
  the adapter without adding a second Security-permitted file). Both amendments are reviewed,
  linted, and pinned.
- **Default isolation.** The composition root must construct no cloud provider/transport/key
  read in the default configuration; the cloud wiring is only reachable when the persisted
  toggle is on. The zero-network interposer must see zero connections.
- **Session lifecycle.** Socket open → start handshake → audio stream → finish on key-up →
  bounded wait for final → close. Never reuse sockets across sessions; never open at launch;
  cancel path closes with a bounded cleanup; watchdog caps waits. Provider-specific finish
  messages and timeouts are pinned in adapter tests.
- **Egress badge.** Existing widget egress state is folded from the resolved cleanup provider's
  `requiresNetwork`/endpoint (`AppBootstrap.swift:594-605`). Cloud ASR adds a second egress
  source: while cloud transcription is enabled+configured, the badge must be active/persistent
  and its hover copy must name the provider/endpoint (redesign the single folded state into a
  truthful union if needed; same glyph family/copy tests).
- **Record/attribution.** Session records currently attribute local engine identity; cloud
  sessions record a non-local `EngineIdentity` (`isLocal: false`, provider/model id) so
  transcripts/ledger/audit show cloud origin. No partial reaches the injector; final route is
  unchanged.
- **Privacy copy.** Provider retention/opt-out facts are dated; if a provider's opt-out is not
  per-request or is enterprise-only, copy must state the actual posture rather than implying
  zero retention. No claims beyond checked docs.

## Side effects & blast radius

**Checked:**
- Cleanup BYOK key/transport precedent: `DefaultLLMTransport` (URLSession-permitted),
  `SystemKeychainKeyProvider` (Security-permitted), egress badge state/fold, Settings bindings
  patterns, `CleanupConfigStoreTests` key-material checks.
- Transport lints: `ModelDownloaderSeamTests` (URLSession permitted list), `Keychain` scan in
  `InjectionSeamBoundaryTests`, module-boundary tests (`VoccaUI` imports only `VoccaCore`).
- Dictation session/router/pipeline terminals and `SpeculativeFeed` ownership (via
  `live-partials`), `WidgetEgressState`, `EngineIdentity`, transcript attribution, usage
  ledger, zero-network probe.

**Found:**
- Adding a third URLSession-naming file is a deliberate amendment to a permanent-release-
  blocker lint; must be reviewed with a planted-violation guard and architecture doc update.
- Keychain adapter is currently single-key (`dev.vocca.Vocca.byok-key`) and one-file
  Security-permitted; per-provider keys require generalizing it while keeping the permit list
  at one file.
- AssemblyAI's session-duration billing makes "close on every terminal" a cost-safety
  requirement, not just hygiene.
- Egress badge currently models one cleanup provider; cloud ASR makes it a union of two
  egress sources and needs honest hover copy.

**Not checked (until tech plans):**
- Exact provider API field names/opt-out mechanisms live against the real services (docs were
  checked 2026-12-27; model IDs/prices/preview status can change; Deepgram `mip_opt_out`
  query semantics and AssemblyAI opt-out parameter must be verified before coding).
- Real WebSocket behavior on macOS (backgrounding, sleep/wake, App Sandbox outbound
  entitlement) — SMOKE only; no live provider calls in CI.
- Vendor terms granting redistribution/attribution requirements for mentioning providers in
  the app (plain text provider names/prices).

---

## Out of scope

- Other cloud providers (Soniox/ElevenLabs/xAI/OpenAI/Azure/AWS/GCP), custom endpoints,
  model-ID editing, live model discovery.
- Local streaming engine/model selection and the live bubble design (owned by
  `live-partials`).
- Cloud cleanup/TTS/LLM changes; context payload changes; converse loop.
- Minutes/spend tracking or budget caps; key test buttons.

## Open questions for the tech plans (not blocking this PRD)

1. Toggle scope semantics: cloud applies globally to all dictations when enabled (D4/D5) vs
   per-mode; confirm while writing wiring spec (current decision: global dictation cloud
   when enabled+key, local engine selection preserved when off).
2. Does the cloud session replace the local engine in `DictationEngineResolver` or sit as a
   route choice in the dictation loop? Keep one seam and avoid constructing both engines
   unnecessarily; decide in M1/M4 plan.
3. Egress state representation for two sources (union type vs derived) and copy ownership;
   decide in M3/M4 plan.
4. Exact provider opt-out request parameters and whether AssemblyAI's opt-out is account-level
   (affects Settings copy) — verify against provider docs at implementation time.
5. Should cloud sessions still require a local model to be prepared/ready (fallback path
   needs it), and how does first-run/onboarding handle cloud enabled before any local model?
