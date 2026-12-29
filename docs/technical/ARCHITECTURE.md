# Vocca: Architecture

> **Status: authoritative.** Per `CLAUDE.md`, this document governs technical direction once it exists — it now does. Where this contradicts the "proposed" tech direction in `CLAUDE.md`, this wins. Where it contradicts `docs/ROADMAP.md` on *sequencing*, the roadmap wins.

This is the build document. `ROADMAP.md` says what we prove and when; `CAPABILITY_ROADMAP.md` says what gets built in what order; **this says what the things actually are** — the types, the interfaces, the threading rules, and the failure semantics that let fourteen capabilities built weeks apart line up.

---

## 1. The invariants the architecture exists to enforce

Every structural decision below traces to one of these. If a design choice doesn't serve one, it's a preference, not architecture.

| # | Invariant | How the architecture enforces it |
|---|-----------|----------------------------------|
| **I1** | **A transcript is never lost** | `TranscriptCustody` (§10) owns every transcript from ASR completion to confirmed delivery. Nothing can drop it, including a crash. |
| **I2** | **Zero network in the default config** | Network access is confined to three named types: **`ModelDownloader`** (the model store's download machinery, `VoccaASR/Models/`, which owns the first file permitted to name `URLSession` — asserted by a lint, H8), **`DefaultLLMTransport`** (`VoccaText/LLM/`, the second `URLSession`-naming file, named by `llm-transport` as C6's BYOK client), and the opt-in cloud-STT WebSocket transport **`DefaultCloudSTTTransport`** (`VoccaASR/Cloud/CloudSTTTransport.swift`, the third file, added by `byok-cloud-stt` M1 — the H8 lint confines all three, and a fourth file never joins them). The cloud transport is only constructed when the user enables BYOK cloud transcription with a key; its `connect` waits for the WebSocket handshake (HTTP 401/403 maps to `CloudSTTError.unauthorized` before audio is sent); a CI interposer asserts zero connections on the default path and the scripted cloud probe drives the fake path inside it (§14). |
| **I3** | **Latency is budgeted per span** | The dictation pipeline (§6) has an explicit per-stage budget; every stage reports its own timing. |
| **I4** | **Every seam has ≥2 implementations** | §5 lists them. A seam with one implementation is an assertion, not a seam. |
| **I5** | **Cleanup and context can never break dictation** | Both are architecturally *optional* stages that degrade to pass-through on any failure or timeout. |
| **I6** | **The UI thread never blocks on I/O, models, or AX** | Actor isolation (§7). AX calls on the main thread freeze the app — this is a documented macOS trap, not a theoretical one. |

---

## 2. Process and language model

**One process. One language. No IPC on the latency path.**

```
Vocca.app  (single process, Swift 6, strict concurrency)
│
├── VoccaBootstrap Swift    — @main, composition root         @MainActor
├── VoccaUI        SwiftUI  — widget, settings, onboarding    @MainActor
├── VoccaCore      Swift    — orchestration, session state    actors
├── VoccaAudio     Swift    — capture, playback, VAD          realtime + actor
├── VoccaHotkey    Swift    — the CGEvent tap behind the seam tap callback + actor
├── VoccaASR       Swift    — ASREngine implementations       actor
├── VoccaText      Swift    — cleanup, dictionary             actor (pure-ish)
├── VoccaInject    Swift    — AX / Pasteboard / CGEvent       actor (never main)
├── VoccaSpeech    Swift    — SpeechSynthesizer impls         actor
└── VoccaBridge    C/C++    — reserved: second C-ABI consumer  isolated
```

> **Amended (`second-asr-engine`, 2026-08-10).** This row used to read *"whisper.cpp, Kokoro if
> needed"* — the assumption that a C-ABI consumer needs its own C/C++ module. C3 proved
> otherwise: the whisper.cpp bridge ships **inside `VoccaASR`** as `VoccaASR/Whisper/WhisperCAPI.swift`,
> one file per seam (the H7/H8b precedent — the one file permitted to name the `whisper_` /
> `WHISPER_` / `import whisper` family, pinned two-sided by `WhisperSeamTests`). The bridge is
> translated C with no decisions, so it needs no module boundary of its own; it only needs the
> lint. `VoccaBridge` stays reserved for a *second* C-ABI consumer that genuinely needs its own
> module boundary — Kokoro (C9) would be the first candidate, and the reserve is written, not
> promised.

**Why single-process Swift** (locked in planning): direct access to `AXUIElement`, `CGEvent`, and `NSPasteboard` without a bridge; FluidAudio's CoreML/ANE models drop in natively; and nothing sits between key-up and text-on-screen except our own code. A Tauri/Rust shell would buy cross-platform we explicitly deferred and cost us the ANE path — the fastest ASR route available on this hardware.

**Swift 6 strict concurrency is on from commit one.** Retrofitting it onto an audio pipeline with a realtime thread, an actor graph, and main-thread UI is materially harder than starting with it.

Modules are **Swift Package Manager targets** in one repository. The dependency graph is strictly acyclic and **points inward to the core**: `VoccaCore ← {VoccaAudio, VoccaHotkey, VoccaASR, VoccaText, VoccaInject, VoccaSpeech}`, with one deliberate outward exception — the composition root: `VoccaBootstrap → {VoccaCore, VoccaAudio, VoccaHotkey, VoccaASR, VoccaInject, VoccaUI}`. It is the only module permitted to import adapters, and it is itself imported by nothing but the zero-network probe (see §14). `VoccaContext` joined the root's set in the C12 wiring close (2026-09-18): the root composes the real `AccessibilityContext` and its `PersistentConsentStore` — the module-boundary lint proves the import, the manifest-pin test proves the dependency.

> **Amended (`dictation-loop`, 2026-08-12).** This paragraph previously read
> `VoccaBootstrap → VoccaUI → VoccaCore ← {…}` — the root had no edges because the loop was not
> wired. The dictation-loop unit gave the root its edges: `configure` composes the tap, the
> session machine, the microphone, the engine, the ladder and both panels, so the root must name
> the adapters. The amendment is exactly the rule it appears to break: the *adapters* still point
> only at the core (the seam lints enforce it file by file), and the root's imports are what make
> the composed loop drivable by `VoccaNetworkProbe` inside §14's coverage guard. `VoccaBootstrap`
> gained `VoccaCore`, `VoccaAudio`, `VoccaHotkey`, `VoccaASR`, `VoccaInject` and `VoccaUI`; it is
> still imported by no module except the probe.

> **Amended (`deterministic-cleanup`, 2026-08-15).** The inward-ring graph above has declared
> `VoccaText` since planning — the enforced lint never matched it until the rules-engine aspect
> moved the module to the adapters (the reviewed `ModuleBoundaryTests` edit, `VoccaAudio`'s
> precedent): declaration and enforcement now agree, because `VoccaText/Rules/` implements the
> `CleanupProvider` seam's engine, whose vocabulary (`ReplacementRule`) lives in the core.

**`VoccaCore` imports nothing** — not Foundation, not a system framework, and not a sibling module. It owns the seams (`HotkeyEventSource`, `SessionAudioSource`, `ASREngine`, `SpeechSynthesizer`, …) and the plain-data vocabulary they are phrased in (`RawKeyEvent`, `ModifierSet`, `SessionOutcome`, …). **Adapters depend on the core** to implement those seams, and each imports `VoccaCore` and no other Vocca module. This is what makes each capability testable in isolation: every branch worth testing is expressed in types a `swift test` run can construct on a machine with no permissions, no microphone and no network, and the untestable half is reduced to translation with no decisions in it.

> **Amended (`hotkey-source`, 2026-08-05).** This paragraph previously declared the arrow the other way — `VoccaCore → {leaves}`, with "leaf modules never import `VoccaCore`". That was never consistent with the enforced rule that `VoccaCore` imports nothing at all (`CoreBoundaryTests`, an empty allow-list), and so it was never realised: the core could not depend on a leaf without an import the other lint forbids. It went unnoticed because every leaf was a placeholder. `VoccaHotkey` is the first module to implement a core-owned seam — its flag translation returns a `ModifierSet` — which forced the resolution. The direction above is the one that survives: `VoccaCore` importing an adapter is the actual architectural error, because it is what would drag `CGEvent` and `AVAudioEngine` into the one module that must have neither. **The empty allow-list is the property being protected, and it is unchanged.** A module that has not yet implemented a seam stays a leaf and may still import nothing; `VoccaAudio` moves when `SessionAudioSource` gets a real implementation.
>
> **Amended (`local-asr`, 2026-08-09).** `VoccaASR` joined as the second adapter, implementing the `ASREngine` seam (Parakeet via FluidAudio) and the model store. Its move is the reviewed edit `ModuleBoundaryTests` demands — and it carries the same confinement discipline as `VoccaHotkey`'s, one file further out: the SDK itself is confined to exactly one `Sources/` file by the H8b lint (`ParakeetSeamTests`), so the dependency can never leak a decision (or an egress path — `ModelHub` is in the linted family) into a module CI can test.

**But SwiftPM alone cannot produce a shippable app, and that is a structural fact, not a packaging detail.** An SPM `.executable` builds a bare Mach-O, not a bundle — and macOS TCC keys every grant to a **bundle identifier plus a code signature**. A bare executable therefore cannot carry `NSMicrophoneUsageDescription` (so the microphone prompt has nothing to say), and cannot durably hold a Microphone or Accessibility grant across rebuilds. So the repository also carries a **thin Xcode app target** (`App/`, `Vocca.xcodeproj`) that owns *only* bundle assembly, `Info.plist`, entitlements, and signing. Every line of real code stays in the local SPM packages — which is what keeps modules testable headlessly and keeps them inside the zero-network coverage guard (§14), since the guard walks package targets.

One entitlement deserves naming here because it is routinely misfiled as sandbox-only: **`com.apple.security.device.audio-input` is a hardened-runtime capability and applies *outside* the sandbox too.** We are not sandboxed (§13) and we are hardened-runtime, so we still need it. Omit it and the microphone is denied outright — and the permission prompt never appears at all, which presents as "the mic is broken" rather than as a permissions problem.

---

## 3. Directory layout

```
Sources/
  VoccaBootstrap/            # @main, composition root, permission bootstrap.
                             #   Deliberately an SPM target and not the Xcode app
                             #   target, so the composition root is inside §14's
                             #   zero-network coverage guard like everything else.
  VoccaUI/
    Widget/                  # the floating pill + its states
    Settings/
    Onboarding/              # the five-step first-run flow (shipped `first-run-permissions`,
                             #   2026-08-27)
  VoccaCore/
    Session/                 # DictationSession, ConverseSession
    Mode/                    # SessionMode + SessionModeMachine — the explicit mode
                             #   machine (REAL since `dual-mode`, 2026-09-16):
                             #   SessionModeIntent/Effect, ModeSession, the closed
                             #   transition table, the TextInjector prohibition
    Custody/                 # TranscriptCustody — I1 lives here
    Pipeline/                # stage orchestration + latency spans
    Config/                  # Configuration, persistence, defaults
  VoccaAudio/
    Capture/                 # AudioCapture impls
    Playback/                # duckable output for barge-in — REAL since C10
                             #   (`turn-taking-barge-in`, 2026-09-15):
                             #   `SystemPlayback.swift`, the directory's first file
                             #   (the `PlaybackEngine` conformance, `SystemPlaybackOutput`
                             #   behind the `PlaybackOutputSeam`)
    VAD/                     # RESERVED — the seam types live in VoccaCore; the real
                             #   FluidAudio-backed adapter lives in `VoccaASR/VAD/`
                             #   (`SileroVAD.swift`) because FluidAudio is confined to
                             #   VoccaASR by the H8b lint, so this directory stays a
                             #   paper reservation (recorded, `sdk-adapters`, 2026-09-15)
  VoccaHotkey/               # The CGEvent tap, and the flag translation above it.
                             #   The HotkeyEventSource seam it implements is declared
                             #   in VoccaCore with every other seam (§2) — a module
                             #   that imports nothing cannot name CGEventFlags, which
                             #   makes half of acceptance H7 a compile-time property
                             #   rather than a text lint. Amended `hotkey-source`,
                             #   2026-08-05; this line used to place the seam here.
                             #   Separate from VoccaInject even though both speak
                             #   CGEvent: one reads the keyboard, one writes it, and
                             #   they fail for entirely different reasons.
  VoccaASR/
    Parakeet/                # FluidAudio-backed
    Whisper/                 # whisper.cpp-backed; WhisperCAPI.swift is the bridge —
                             #   the one file in Sources/ permitted to name the C ABI,
                             #   seam-pinned two-sided (WhisperSeamTests). Amended
                             #   `second-asr-engine`, 2026-08-10.
    Models/                  # ModelRegistry, download, verify
  VoccaText/
    Rules/                   # deterministic cleanup
    Dictionary/              # user replacement rules
    LLM/                     # Ollama, BYOK
  VoccaInject/
    Ladder/                  # the four-rung strategy
    Keystroke/               # the one CGEvent-naming file in the module (H7 per-seam table)
    Accessibility/           # AX wrappers, Secure Input detection
    Clipboard/               # save/set/paste/restore protocol
    Memory/                  # InjectionStrategyStore
  VoccaSpeech/
    Kokoro/
    System/                  # AVSpeechSynthesizer
  VoccaContext/              # P4 — ContextProvider — SHIPPED (context-provider, 2026-09-18):
                             #   the AX adapter + its per-seam AX/Secure Input permits, the
                             #   consent store (bundle IDs only, the never-read gate)
  VoccaActions/              # P4 — ActionProvider — PARTIAL (mcp-protocol, 2026-09-20):
                             #   the audit store, AuditActionProvider, and the MCP protocol layer
                             #   (MCPTransport, MCPSession, MCPProvider) — with NO transport that
                             #   touches the OS. Nothing spawns, connects or dials; the stdio
                             #   transport is a later slice where D2 is the whole conversation
                             #   (earlier: action-safety-spine, 2026-09-19):
                             #   the append-only audit store only (one file per event, ordinal
                             #   names, monotonic Duration instants). The seam, the vocabulary
                             #   and the gate live in VoccaCore/Actions/; the MCP client is a
                             #   later slice and NO transport exists — a lint forbids every
                             #   transport and subprocess family in this module (D2)
  VoccaConversation/         # P3 — ConversationRecording — SHIPPED (turn-history, 2026-10-11):
                             #   the adapter for the `ConversationRecording` seam in
                             #   VoccaCore/Conversation/ — `ConversationHistoryStore`, the
                             #   bounded recent-turns window over `conversation.json` (50
                             #   turns, 2000-character caps, oldest-first eviction, clear
                             #   deletes the file), the ninth FileManager seam, its own
                             #   one-file permit
  VoccaBridge/               # RESERVED — a second C-ABI consumer (Kokoro, C9) would
                             #   claim it. C3's whisper bridge lives in VoccaASR/Whisper/
                             #   instead (see the §2 amendment). Amended `second-asr-engine`,
                             #   2026-08-10.
  VoccaNetworkProbe/         # TEST-ONLY. Links every module and exercises it under
                             #   the interposer for §14. Never shipped.
  CVoccaNetworkInterposer/   # TEST-ONLY. dyld interposer over connect(2), loaded
                             #   into the probe. Never shipped, never linked by app code.
App/                         # the thin Xcode app target — Info.plist, entitlements,
                             #   signing. No logic lives here (§2).
Tests/
  <mirrors Sources>/
  Fixtures/                  # audio, transcripts, golden outputs
  Harness/                   # app matrix driver, fault injection, benchmarks
```

> **Amended (`injection-adapters`, 2026-08-09).** Acceptance H7 became a **per-seam** rule when the
> injection ladder's keystroke rung needed a second `CGEvent`-naming file. The tap seam keeps its
> rule untouched — one permitted file, `VoccaHotkey/CGEventTapSource.swift` — and the keystroke
> seam gains one permitted file of its own, `VoccaInject/Keystroke/KeystrokeSource.swift`, the sole
> CoreGraphics-naming file in its module. The seam lint's permitted-file list is now a table keyed
> by seam (`InjectionSeamBoundaryTests`): one file per seam, ever, with the old tree-wide
> "at most one file" assertion replaced by a per-seam count assertion (the successor of
> `HotkeySeamBoundaryTests.testAtMostOneFileMayNameEventTypes`, not a weakening). Both permitted
> files are pinned two-sided — each must actually name the family, and nothing else in `Sources/`
> may — and the laundering-route rules (no typealias in a permitted file, no `@_exported` of a
> non-Vocca module anywhere, no extension of a CoreGraphics type under a local protocol) now hold
> against the table's union.

---

## 4. Core types

These are the contracts every seam speaks. They're deliberately small and `Sendable` — they cross actor boundaries constantly.

```swift
// ─── Audio ────────────────────────────────────────────────────────────────
/// Immutable PCM. 16 kHz mono Float32 is the canonical interchange format;
/// engines that want something else convert internally, never the caller.
struct AudioBuffer: Sendable {
    let samples: [Float]          // 16 kHz mono, -1.0...1.0
    let sampleRate: Int           // always 16_000 at seam boundaries
    var duration: TimeInterval { Double(samples.count) / Double(sampleRate) }
}

// ─── Transcription ────────────────────────────────────────────────────────
struct Transcript: Sendable {
    let text: String
    let segments: [TranscriptSegment]
    let engine: EngineIdentity     // never nil — I1 depends on attribution
    let isFinal: Bool              // false for streaming partials (C7)
    let audioDuration: TimeInterval
}

struct TranscriptSegment: Sendable {
    let text: String
    let range: Range<TimeInterval>
    let confidence: Float?         // nil where the engine exposes none
}

struct EngineIdentity: Sendable, Hashable {
    let id: String                 // "parakeet-tdt-0.6b-v3", "whisper-large-v3-turbo"
    let displayName: String
    let isLocal: Bool              // false ⇒ egress badge is mandatory
}

// ─── Injection ────────────────────────────────────────────────────────────
struct TargetContext: Sendable {
    let bundleID: String?
    let windowTitle: String?
    let isSecureInput: Bool        // IsSecureEventInputEnabled() at capture time
    let axElement: AXElementRef?   // opaque; nil when AX is unavailable
}

enum InjectionRung: String, Sendable, CaseIterable {
    case accessibility, clipboardPaste, keystrokeSynthesis, widgetFailsafe
}

struct InjectionResult: Sendable {
    let rung: InjectionRung         // which rung actually delivered
    let attempted: [InjectionRung]  // full ladder trace, for C8's memory
    let verified: Bool              // did we read back and confirm?
    let elapsed: Duration
}

// ─── Cleanup ──────────────────────────────────────────────────────────────
struct CleanupContext: Sendable {
    let target: TargetContext
    let mode: SessionMode              // consumed at last — per-mode provider selection,
                                       // `CleanupResolver.resolve(mode:)` (`dual-mode`,
                                       // 2026-09-16)
    let dictionary: [ReplacementRule]
    let budget: Duration            // exceed it and we return raw — I5
}

// ─── Errors ───────────────────────────────────────────────────────────────
enum VoccaError: Error, Sendable {
    case permissionDenied(Permission)
    case modelUnavailable(EngineIdentity, reason: String)
    case captureFailed(underlying: String)
    case transcriptionFailed(EngineIdentity, underlying: String)
    case injectionExhausted(attempted: [InjectionRung])  // ⇒ failsafe, never a loss
    case cleanupTimedOut                                  // ⇒ raw text, never a loss
    case cancelled
}
```

**A deliberate absence:** there is no `case transcriptLost`. It is not representable, because no code path is allowed to produce it. `injectionExhausted` is not a loss — it means the ladder fell through to the widget, which is a *successful* outcome under I1.

---

## 5. The seams

Each protocol below is the pluggable boundary named in `CAPABILITY_ROADMAP.md`. The "implementations at ship" column is the I4 proof.

| Seam | Protocol | Implementations at ship | Hosted tier slots in? |
|------|----------|------------------------|----------------------|
| Capture (dictation) | `SessionAudioSource` | `MicrophoneSource` | No — always local |
| Capture (voice loop, C10) | `ContinuousAudioSource` | `StreamingCapture` | No — always local |
| ASR | `ASREngine` | `ParakeetEngine`, `WhisperCppEngine` | **Yes** |
| Cleanup | `CleanupProvider` | `RulesCleanup`, `OllamaCleanup`, `BYOKCleanup` — per-mode provider selection real since `dual-mode` (2026-09-16): `resolve(mode:)` with the persisted per-mode keys | **Yes** |
| Injection | `TextInjector` | `LadderInjector` + per-rung strategies | No — always local |
| Strategy memory | `InjectionStrategyStore` | `PersistentInjectionStrategyStore`, `EphemeralInjectionStrategyStore` (tests) | No |
| TTS | `SpeechSynthesizer` | `KokoroEngine`, `SystemSynthesizer` | **Yes** |
| VAD | `VoiceActivityDetector` | `SileroVAD` (FluidAudio `VadManager`, in `VoccaASR/VAD/` — H8b), `EnergyVAD` (fallback/tests) | No |
| Turn detection | `TurnDetector` | `SilenceThresholdDetector` (shipped); `ParakeetEOU` **PENDING** — Branch B, the EOU is ASR-integrated in the pinned SDK, not a standalone scored call (`sdk-adapters`, 2026-09-15) | No |
| Reply generation | `ReplyGenerator` | `EchoReplyGenerator` (the shipped default — your words back byte-for-byte), `AcknowledgmentReplyGenerator` ("Vocca is listening.") — two deterministic locals (`reply-seam`, 2026-09-16); **C13's real agent slots in behind this seam** | **Yes** |
| Mode (dictate/converse) | `SessionMode` + `SessionModeMachine` | the explicit state machine (`VoccaCore/Mode/`) — chord-keyed, no implicit switching, the injection path reachable only from the dictate state (type/assertion-enforced; `mode-machine`, 2026-09-16) | No — always local |
| Conversation recording | `ConversationRecording` | **real since `turn-history` (2026-10-11)**: the seam in `VoccaCore/Conversation/` (Foundation-free, `async` never `async throws` — the `local-data-provider` lesson; `recordTurn` + `markLastTurnInterrupted`), the adapter `ConversationHistoryStore` in **`VoccaConversation`** — the bounded recent-turns window persisted to `conversation.json` (50 turns, oldest-first eviction — the recorded divergence from the settings stores' refuse-never-clamp — 2000-character caps, clear deletes the file, the ninth FileManager seam). The converse driver records at the reply-commit point, awaited before `.speakReply`; barge-in marks the interrupted turn. Driven by `PROBE-CONVERSATION` inside the zero-network interposer | No — always local |
| Context | `ContextProvider` | `AccessibilityContext`, `NullContext` — **real since `context-provider` (2026-09-18)**: the seam in `VoccaCore/Context/` (`ContextSnapshot`, the sync non-throwing contract — D1), `NullContext` the shipped default (reads nothing), `AccessibilityContext` in `VoccaContext` behind its own per-seam AX and Secure Input permits (Secure Input refused first); the per-app consent gate (bundle-IDs-only store, the never-read decision) and the AND-gated BYOK payload field are the same unit's; the **cwd metadata read** (`active-project-detection`, 2026-10-01) — `WorkingDirectoryRead` (its own seam file in `VoccaContext/Accessibility/`, a resolver over an injected libproc closure: one `proc_pidinfo(PROC_PIDVNODEPATHINFO)` call, the path in `pvi_cdir.vip_path` — never `vi_cwd` — every failure → `nil`) feeding `AccessibilityContext.workingDirectory()` (the additive defaulted read, Secure Input refused first); the metadata lane is D1 — never in `ContextSnapshot`, never in the BYOK payload | **No — by design** |
| Harness skills | `HarnessSkillResolver` (`VoccaContext/Skills/`) + pure `HarnessSkillRewriter` (`VoccaCore/Skills/`) | **real since `harness-skill-invocation` (2026-12-28)**: local project and personal skill/command catalog reading from directory names plus skill frontmatter only (never bodies) (project: `.claude/skills` + `.claude/commands`, `.agents/skills` + `.codex/skills`, `.opencode/skills` + compat + `.opencode/commands`; home: the same under `~/.claude`, `~/.agents` + `~/.codex`, `~/.config/opencode`), libproc descendant detection of every focused-app `claude` / `codex` / `opencode` process, and deterministic spoken-name rewriting to `/`, `$` or `@` invocation (Jaro-Winkler + phonetic suffix tolerance, frontmatter trigger/suffix aliases, exact-only single-token bare leading names, bare invocation when frontmatter `arguments:` is empty). When a terminal hosts several sessions, every candidate's catalog is checked, a unique skill match wins, and ambiguous matches prefer a window-title flavor/path hint then the flavor with the most session processes. The optional `skillInvocation` closure on `DictationPipeline` runs after cleanup and before live-text commit/injection, fail-open; Secure Input is refused first. The tenth FileManager seam is `VoccaContext/Skills/HarnessSkillFileSystem.swift`; no network, frontmatter-only reads (never bodies) | No — always local |
| MCP transport | `MCPTransport` | `InMemoryMCPTransport`, **`StdioMCPTransport`** — real since `stdio-transport` (2026-09-21); **guardrail 7 met**. The stdio child is **not observable** by the zero-network interposer (**D2**); the answer is that the default configuration configures no server and therefore **cannot create one**, the BYOK precedent of unreachable-rather-than-excepted. `spawnsSubprocess` is a declared value | No |
| Actions | `ActionProvider` | `NullActionProvider` (the shipped default — zero tools, refuses everything) and **`AuditActionProvider`** (`VoccaActions/Providers/` — an actor over the real audit store: `audit.count` read-only, `audit.clear` destructive) — **real since `local-data-provider` (2026-09-19); guardrail 7 MET**; `MCPProvider` exists behind the protocol layer (`mcp-protocol`, 2026-09-20) but is **not composed** — it is discovered per server, a later slice's wiring; **`ShellProvider`** is real since `shell-provider` (2026-09-22) — see the shell row below, composed arm-surface-only; **`CodingAgentProvider`** is real since `coding-agent-handoff` (2026-10-01) — see the agent row below, composed arm + voice-reachable [not in the shipped app — see converse-intent-wiring: an agent phrase fails closed, nothing spawns; needs the provider-routing follow-up] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it] (the fifth real provider). The surface is real since `action-surface-wiring` (2026-09-21): **`ActionExecutor`** (the gate's one caller in the shipped configuration — every decision recorded, `auditRecorded` honesty), **`ActionConfigStore`** (one byte-pinned `action-config.json` — servers + enablement, tolerant decode, absent is off, no arguments ever), the widget confirmation card, and the Actions tab. The policy floor is **`.none`, recorded as a decision** — see the annotation below. The seam is **`async`** — see the annotation below, which is the reason | No |
| Intent | `IntentResolver` | `KeywordIntentResolver` (token-scored over a seeded synonym table, the not-confident threshold 0.75 → the spoken ask naming the resolver's own top ≤3 candidates, nothing executes; the seed pin makes a retune a reviewed edit) + `PhraseIntentResolver` (exact normalized match over the user's `intent-phrases.json`, never asks; **the composed default since `phrase-intent-resolver`**, 2026-09-25) + `NullIntentResolver` (`.none` for every utterance; the composed default until the N1 flip) + **`CompositeIntentResolver`** (phrase first, keyword on the phrase leg's `.none`, the shell provider excluded from the fallback's catalog and discarded from its result — composed only when the user's `keywordFallback` switch is on; `composite-intent-resolver`, 2026-10-04) — real since `intent-layer` (2026-09-22); **the guardrail-7 claim: two real classifiers, composed together behind an opt-in switch** — the composed default is still the phrase resolver alone | **Yes** — a hosted/BYOK classifier is a later *addition* to the seam, never this slice, never a replacement |
| Shell execution | `ShellExecutor` (engine) + `ShellProvider` (provider) | **real since `shell-provider` (2026-09-22)**: `ShellExecutor` runs the **fixed argv** via `Process` — never `/bin/sh -c` — over an injected clock with a counted wait, terminate→poll→SIGKILL→poll reaping (never `waitUntilExit`), bounded capture, failures as returned values; `ShellProvider` (`dev.vocca.shell`) over it: the **argv-derived sentence** (describe and invoke share one render, so sentence and argv cannot drift), **destructive by default** (`readOnly` absent → `.destructive`); definitions persist in **`shell-commands.json`** (shape-only, caps refuse never clamp); composed **arm-surface-only** (the intent seam has no shell row — `intentShellRows=0`). The transport-permit lint's permitted set widened from exactly one file to exactly two — **the default configuration cannot create a shell child** (D2, narrowed in writing; an *enabled* command's egress is never provable) | No |
| Coding agent execution | `ShellExecutor` (engine, shared with shell) + `CodingAgentProvider` (provider) | **real since `coding-agent-handoff` (2026-10-01)**: `CodingAgentProvider` (`vocca.agent`) serves the registry's `coding-agents.json` rows (definitions only, absolute paths, `timeoutSeconds` default 30 / cap 600, the explicit `environment` field, **no `readOnly`** — an agent is never read-only, `outwardFacing` for every row by construction) over the **reviewed `ShellExecutor`** — no new engine, so the transport-permit lint **stays at exactly two files**; the **argv-derived sentence** (one render shared by describe and invoke), the arguments-refusal pin (an agent row declares no parameters — any supplied arguments are refused); composed **arm + voice-reachable** [not in the shipped app — see converse-intent-wiring: an agent phrase fails closed, nothing spawns; needs the provider-routing follow-up] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it] (a phrase row naming `vocca.agent` resolves once enabled — the store refuses only `dev.vocca.shell`), `spawnsSubprocess=false` declared for the composed default (an absent registry is zero rows — **the default configuration cannot create an agent child**; an *enabled* agent's egress is never provable) | No |

> *Annotated (`local-data-provider`, 2026-09-19) — **the seam is `async` because its first real
> implementation could not be written otherwise**, and that is guardrail 7 doing its job.*
> `action-safety-spine` shipped `describe`/`invoke` as **synchronous**, which C12's
> `AccessibilityContext` can satisfy only because AX is a synchronous C API — its `nonisolated`
> witness never awaits. The audit store is an **actor** with `async throws` methods, and a
> `nonisolated` synchronous function cannot await an actor, so `AuditActionProvider` was
> **unwritable** against the shipped contract. The compiler said so directly: *"type
> `SuspendingActionProvider` does not conform to protocol `ActionProvider`."*
>
> This is not specific to one provider. It applies to any provider whose work is asynchronous —
> MCP over stdio, file I/O, a subprocess. The seam therefore became
> `func describe(_:) async -> ActionSummary` and
> `func invoke(_:confirmation:) async -> ActionOutcome`. **`async`, never `async throws`**:
> failure stays a *returned* value so an omitted `catch` cannot silently drop an audit record —
> the property `action-safety-spine` built deliberately, preserved verbatim and now pinned by
> unapplied references so adding `throws` breaks the file.
>
> **Both** operations are async, and the reason is C13's own concreteness requirement rather than
> anticipation of MCP: the confirmation must say *"Permanently delete 12 entries from the action
> audit log. This cannot be undone."* — and that count requires a read. A synchronous `describe`
> forces vague copy, the exact failure C13 names.
>
> **The cost of finding it here versus later:** two call sites and two new tests. Inside the MCP
> slice it would have meant redesigning the gate underneath a half-built transport.
>
> One property worth knowing about the audit log: **clearing it is itself an auditable action, and
> the record is written *after* the clear**, so the log is never empty afterwards — it holds
> exactly the record of its own clearing. A log an action can silently empty is not an audit log.
> The wrong ordering is pinned by a counterfactual test, so the property cannot be "simplified"
> away unnoticed.

> *Annotated (`action-safety-spine`, 2026-09-19) — the Actions row is the safety spine only.*
> The seam, the plain-data vocabulary, `BlastRadius` and `ActionGate` live in
> `VoccaCore/Actions/` (Foundation-free — Core's import allow-list is empty); the append-only
> audit store lives in `VoccaActions/`. **Nothing executes:** `NullActionProvider` exposes zero
> tools, and the gate is the only site that may mint an `ActionConfirmation` (its initializer is
> `internal`, and a lint spanning `Sources/` **and** `Tests/` confines construction to
> `ActionGate.swift`, so a forging test fails even though it would compile).
>
> Two trust boundaries are recorded rather than implied. **The blast radius is the provider's own
> claim** and nothing verifies it, so local policy may only ever *escalate* it, never
> de-escalate — a lying provider can therefore only cause the user to be asked more often than
> necessary, never less. **`ActionApproval.granted` asserts a human approved and cannot verify
> it** (N2); the guarantee actually delivered is narrower and is stated as such — there is
> exactly one path to `invoke`, it runs through the gate, and the gate applies the policy.
>
> **Deviation D2 — the zero-network invariant is blind through a spawned child.** Measured, not
> assumed: the interposer counts loopback as NETWORK on purpose, so an MCP server on `127.0.0.1`
> is a violation and stdio is the only permitted transport — but a restricted child ignores
> `DYLD_INSERT_LIBRARIES` *and purges it from the environment it passes on*, so
> `/usr/bin/env node server.js`, any shell wrapper and any Apple platform binary are invisible.
> The failure mode is a **green test while a child egresses**. This unit cannot fix that; it
> ships the prohibition lint so reaching for a transport is a reviewed edit, and `PROBE-ACTIONS`
> proves only that the audit store reaches no network name.

> *Annotated (`action-surface-wiring`, 2026-09-21) — the Actions row's policy and execution
> path.* **The policy floor is `.none`, recorded as a decision, not an unexamined default.**
> The wiring supplies it deliberately: the F1/F2 fail-safes already force confirmation on
> anything without a genuine `readOnlyHint` (absent means unsafe), so a stricter floor —
> say `.destructive` — would force confirmation even on genuinely read-only tools and break
> M3's read-only-runs-directly contract. Escalate-only means the floor can only raise;
> `.none` is the minimal honest floor.
>
> **The executor is the gate's one caller in the shipped configuration.** `ActionExecutor`
> (`VoccaActions/`) owns gate-submit + audit-record: every decision the gate produces —
> `autoRanReadOnly`, `confirmed`, `refused` (including `toolNotEnabled` and
> `approvedSentenceMismatch`), `dryRun` — lands in the append-only store, and a recording
> failure never throws through (the decision stands, `auditRecorded == false`, logged
> loudly). The sentence binding is live in its path: the executor always passes the exact
> sentence the caller showed, so an approval cannot be replayed against a different action
> (N2's tightening).
>
> **Server configuration and enablement persist in one file, `action-config.json`**
> (`ActionConfigStore`, `VoccaActions/Config/`): `servers` (absolute `executablePath` only —
> the `StdioMCPTransport.Configuration` contract, no PATH lookup; cap 8) and `enablement`
> rows (providerID/toolID, no arguments ever; cap 512). Tolerant decode — a corrupt file
> loads as empty with a loud log, never a throw; unknown keys refused; atomic writes;
> **absent is off**.
>
> **D2 on the surface.** Discovery is explicit user action by design (R4 — the spawn is the
> trust the user extends), and in this slice the composed wiring cannot even spawn:
> discovery answers a bounded `discovery.unwired` refusal because no transport is wired, so
> the default configuration cannot create a child **and no surface action can either**. The
> Actions tab's copy says where the claim stops — *"Configuring a server is trust extended
> to its author, not a guarantee we can make."*

> *Annotated (`intent-layer`, 2026-09-22) — **the §8 escape-valve decision and the voice leg
> (the Intent row above).** The §8 question the action layer reserved for its "next slice" is
> decided, not deferred: **the never-silenceable blast-radius floor ships as a pinned
> invariant.** `EscapeValveTests` names `BlastRadius.requiresConfirmation`
> (`BlastRadius.swift:56-63`) as the floor and enumerates every shape a submission can take —
> approval × policy × mode — asserting an outward-facing invocation never auto-runs; the
> raising-floor leg shows the escalation can only ever raise (a lying provider can only cause
> the user to be asked more often, never less). The other two §8 shapes — time-boxed scoping
> ("this tool, next 10 minutes") and per-tool trust that decays — are **decided and
> deferred** with their blockers recorded: a persisted trust state plus changed approval
> semantics, which M4a binds ("don't ask again" has no representation in the type). The
> wiring's current floor stays **`.none`, recorded as a decision** — the §8 floor is about
> what *future* trust cannot silence, a different axis from today's policy.
>
> **The voice leg composes over the same executor and the same card** (`IntentWiring`,
> VoccaBootstrap): the resolver's catalog is the enablement, never-read (a disabled tool is
> never resolved to, never described, never called — M7 extended to the intent step), the
> executor is the **shared** `root.actionExecutor` (the gate's one caller, unchanged), the
> card is presented with the sentence re-rendered after the record and a fresh generation
> token (the card-up guard refuses a second presentation), and the confirm/decline closures
> are the surface's own. The composed default resolves nothing — `NullIntentResolver`,
> `intentResolved=0` as an effect of the composed root, `spawnsSubprocess=false` as a
> declared value — and the dictation path is byte-for-byte untouched (G5 re-anchored once,
> deliberately: `aa12c723…` → `ecfcdb4b…`; the dictation digests unchanged).

> *Annotated (`phrase-intent-resolver`, 2026-09-25): the intent row above gains its second
> real classifier, and the composed default flips.* `PhraseIntentResolver` is an exact
> normalized match over the user's `intent-phrases.json` (`IntentPhraseStore` in
> `VoccaActions/Config/`: shape-only, tolerant, caps that refuse, and **a shell-target row
> refused at load**). `composeIntentWiring` takes a per-turn `resolverProvider`, read each
> turn and never at composition. **The composed default is now that phrase resolver**, not
> `NullIntentResolver`: it voice-acts [corrected 2026-10-04: the leg is not wired into the shipped converse path — see composite-intent-resolver] [resolved 2026-10-08 by converse-intent-wiring: the leg is wired; phrase rows over the audit tools act by voice, a phrase naming a coding agent does not yet] [resolved 2026-10-10 by intent-provider-routing: an agent phrase now reaches the agent's card] only after the user writes a phrase **and** enables the
> tool, and with no file it resolves nothing (`intentResolved=0` unchanged). The
> guardrail-7 claim is now **two real classifiers, not composed together**. G5 was
> re-anchored once, deliberately: `e9aa45bb…` → `eba72eaf…`; the dictation digests are
> unchanged.

> *Annotated (`composite-intent-resolver`, 2026-10-04): the two classifiers compose, opt-in.*
> `CompositeIntentResolver` (`VoccaCore/Intent/`, Foundation-free) asks the phrase resolver
> first and returns any non-`.none` answer untouched; on `.none` it asks `KeywordIntentResolver`
> over the catalog with every `dev.vocca.shell` and `vocca.agent` row removed, and discards a
> keyword `.toolCall` that names either provider anyway (the identifiers are supplied by the
> composition root — `VoccaCore` cannot name them; the agent exclusion is deliberate, a phrase
> row may still name an agent; the match is case-sensitive — a hand-edited `DEV.VOCCA.SHELL`
> row fails as an unknown tool at the executor, no child can result). The switch is `keywordFallback`, an additive field of
> `intent-phrases.json` (absent → off, the F1 no-coercion rule, read per turn, hand-edited —
> no settings row). **The composed default is still `PhraseIntentResolver`**: with the switch
> off, `AppBootstrap.composeIntentResolver(file:)` returns the bare phrase resolver and the
> composite is not on the path (PROBE-INTENT-DEFAULT unchanged); with it on, the composite with
> the shell and coding-agent providers excluded (PROBE-INTENT-COMPOSITE). **The intent leg is
> not wired into the shipped converse path:** `AppBootstrap.configure` calls
> `composeConverseWiring` without `intentProvider`/`intentActionHandler` (nil defaults), so in
> the real app neither resolver is reached by voice — every utterance echoes; only tests and
> probes drive `root.intentWiring` (pre-existing since `phrase-intent-resolver`; wiring it is
> the recommended next unit, a founder call). Once wired, a keyword hit takes the same path as a
> phrase hit — the shared executor, approval `.withheld`, the card for an outward-facing tool,
> the audit record; a read-only keyword hit auto-runs with no distinct audit marker (D1). G5
> was re-anchored twice, deliberately: `bc2ce1fd…` → `d46fd928…` → `a0dae00b…` (the second
> when the keyword exclusion widened to the coding-agent provider); the dictation digests are
> unchanged.
>
> [resolved 2026-10-08 by `converse-intent-wiring`: the leg is wired — see the annotation
> below; the "not wired into the shipped converse path" sentence above is history.]

> *Annotated (`converse-intent-wiring`, 2026-10-08): the intent row reaches the shipped
> converse path.* `AppBootstrap.configure` now passes `intentProvider`/`intentActionHandler`
> to `composeConverseWiring`, built by `AppBootstrap.composeConverseIntentClosures(root:)`
> (`ConverseWiring.swift`): two lazy `@Sendable` closures that hop to the main actor and read
> `root.intentWiring` **at call time** through the weak root box (the driver retains them; a
> strong root would cycle) — a released root or an empty slot answers `nil`, the driver's
> echo. The provider passes the resolution through as-is; the handler is
> `IntentWiring.performAction` behind one wrapper that returns any non-nil answer verbatim
> and turns a `nil` into the fixed line `AppBootstrap.confirmOnScreenReply` ("Confirm on
> screen.") **only while a confirmation card is showing** — `IntentWiring` is untouched. The
> default is unchanged (no phrase file / no enabled tool → the echo, byte-identical); the probe
> still wires nil closures, so PROBE-CONVERSE is unchanged. **Known composition gap:** the
> intent wiring `configure` composes takes a single provider, `AuditActionProvider`
> (`AppBootstrap.swift` ~749-755), while the card's confirm/decline closures route by provider
> id (~852-876); so a phrase naming `vocca.agent` is described by the audit provider ("does not
> serve the tool … Nothing will happen"), claimed read-only, auto-run and **failed** — no card,
> no child. Routing the intent executor by provider id is the recorded next unit. The
> audit provider's read-only claim for tools it does not serve is the same gap seen from the
> provider side. G5 was re-anchored once, deliberately: `a0dae00b…` → `bfeed81f…`; the
> dictation digests are unchanged.
>
> [resolved 2026-10-10 by `intent-provider-routing`: the intent leg routes by providerID and the
> audit provider serves only its own — see the annotation below; the "known composition gap"
> sentences above are history.]

> *Annotated (`intent-provider-routing`, 2026-10-10): the intent leg routes by providerID.*
> `root.intentWiring` is `AppBootstrap.routeIntentWiring(audit:agent:)` (`IntentWiring.swift`),
> a function returning an `IntentWiring<AuditActionProvider>` — no new type, so the root slot,
> the converse closures and the probes are untouched. Its `performAction` dispatches by exact
> `invocation.providerID`: `vocca.agent` → the agent intent wiring (the intent recipe over
> `CodingAgentProvider` and **`agentWiring.executor`**, stored in `root.agentIntentWiring` by the
> agent launch task and read **at call time** through a weak root); everything else — including
> `vocca.agent` before the agent side lands, and `dev.vocca.shell` — → the audit wiring.
> `resolve`, `executor` and `policy` are the audit wiring's; `spawnsSubprocess` is `false`. The
> router's executor is the audit one, so the agent card's click reaches the agent executor only
> through the card closures' pre-existing route by `card.providerID` (now pinned by a source
> scan). **The providerID guards:** `AuditActionProvider.describe`/`invoke` serve a tool only
> under `AuditActionProvider.providerID` (a foreign `audit.*` is the "does not serve … Nothing
> will happen." sentence and fails closed — still claimed read-only, so it auto-runs, fails and
> is audited, never a card); the intent leg's agent lookup needs the agent providerID **and** the
> agent id, which also confines the arm-time Accessibility cwd read to agent calls (non-agent
> voice actions used to resolve and attach a directory nobody read). **Trust boundary:** this is
> the first shipped path from speech to a child process — a spawn needs a hand-written phrase,
> an enabled agent row and a click on the card that shows the argv-derived sentence (the full
> utterance is the `<task>` argv, ≤4096 bytes, refused never truncated). N2 unchanged; an enabled
> agent's egress is never provable (D2). Not routed: shell (refused at phrase load) and MCP (not
> composed in the intent leg). The agent card's generation token can come from three independent
> counters (the two-mint observation extended; harmless — confirm reads the signal off the
> store). G5 was re-anchored once, deliberately: `bfeed81f…` → `8110b86e…`; the dictation
> digests are unchanged.

> *Annotated (`phrase-authoring-ui`, 2026-10-17): the phrase file gains its first in-app author
> and its first production save caller.* The `Intent` row's `intent-phrases.json` /
> `IntentPhraseStore` is now edited from the Actions tab: the **Phrases** section authors rows
> (a phrase + a validated `(providerID, toolID)` target; a `dev.vocca.shell` target refused in
> the editor **and** the store) and a `keywordFallback` toggle, through
> `SettingsBindings.loadPhrases`/`savePhrases`. `IntentPhraseStore.save` now enforces on the
> write what `load` had only filtered on the next read — a shell/duplicate/empty/over-length row
> throws `invalidRow(reason:)` and writes nothing (deterministic order shell → duplicate → empty
> → length), and `save(_:ifUnchangedFrom:)` refuses (`.fileChangedOnDisk`, writes nothing) when
> the committed file changed since the snapshot the section loaded. `load` is untouched; the
> encoded shape is byte-stable (`version`/`keywordFallback` carried through a round trip).
> `VoccaUI` names its own `ActionsPhraseRow`/`ActionsPhraseFile` and the root maps them
> (`AppBootstrap.phraseFile(from:)`, the `agentFile(from:)` precedent) — the intent seam lint is
> unmodified. Separately, the **audit tools** (`audit.count`, `audit.clear`) render as
> default-off **Audit tools** rows (`ActionWiring.listAuditTools`, radii from `describe`,
> toggle-only — no arm/preview; the **F-A** fix). No run affordance is added (the authoring
> surface authors and enables only; R8 stays mitigated, not retired). G5 was re-anchored once,
> deliberately: `88172139…` → `7cfdd821…`; the dictation digests are unchanged.

> *Annotated (`shell-provider`, 2026-09-22) — the shell row above and the widened transport
> lint.* **The roadmap's highest blast radius ships:** a shell command can delete, modify or
> egress anything the user can — the first provider whose radius is unboundedly destructive
> — mitigated by the proven spine rather than a new mechanism: the gate's structural refusal
> by attempting the call (asserted at the gate level with the engine provably never
> reached), the argv-derived sentence, dry-run, and every decision recorded.
>
> **The sentence is argv-derived, by founder decision.** `describe` renders the concrete
> sentence from the command's argv — `Run the shell command '<id>': <argv, values
> substituted in place, quoted-sanitised>; <key = value pairs, sorted>. <clause>` — and
> `describe`/`invoke` share one render, so the sentence a human approves is the argv that
> runs: a planted argv appears verbatim and a clause cannot hide a different argv.
>
> **The engine** (`ShellExecutor`) executes a **fixed argv** via `Process` — never
> `/bin/sh -c`, so the child is not hidden behind a shell of our own making — under the 30 s
> ceiling over an injected `MonotonicClock` with a counted wait, reap via
> terminate→poll→SIGKILL→poll (never `waitUntilExit`, the recorded deadlock), bounded 4 KB
> output capture, and failures as returned values, never throws.
>
> **The registry** (`ShellCommandRegistry`) persists `shell-commands.json` — definitions
> only, shape-only (never enablement, never argument values), tolerant decode with one loud
> log, caps that refuse rather than clamp (64 commands / 64 KB), and **`readOnly` absent →
> destructive by default** (the MCP "absent means unsafe" precedent, tightened by the
> F1-lesson test: Swift's `JSONDecoder` refuses `1` for `Bool`, so a corrupt file is refused
> whole).
>
> **The transport widening and D2.** The prohibition lint's permitted set grew from exactly
> one file to exactly two (`StdioMCPTransport` + `ShellExecutor`), and the D2 answer
> narrows in writing: a shell child is even less observable than an MCP child — the same
> blind hop with a shell in front of it, and the restricted child purges
> `DYLD_INSERT_LIBRARIES` — so the claim is **the default configuration cannot create a
> shell child**. The probe proves the default cannot spawn, never that an enabled command
> cannot egress; the surface copy says where the claim stops — *"Vocca cannot see inside a
> program it starts on your behalf."*
>
> **Arm-surface-only.** The shell leg renders the registry's commands as the existing tool
> rows (enablement folded from the shared store, default off) — the arm surface is not
> generic (tool rows exist only from `discoverySucceeded`), so the section builds its own —
> and the intent seam has no `dev.vocca.shell` row (`intentShellRows=0`, asserted by the
> probe): the voice leg cannot resolve to a shell command this slice. The composed default
> has no registry and no enablement — nothing spawns (`PROBE-SHELL`:
> `commands=0 spawnsSubprocess=false`). G5 re-anchored once, deliberately: `ecfcdb4b…` →
> `e9aa45bb…`; the dictation digests unchanged.

> *Status (memory-order aspect, 2026-08-27): the strategy-memory row is real end to end.
> `InjectionStrategyStore` and both implementations shipped in `store-seam`; the ladder now
> consults them through `MemoryBackedInjectionStrategyOrder` (`VoccaInject/Ladder/`), which is
> the `InjectionStrategyOrder`, the `InjectionAllowlist` and the new `InjectionStrategyRecording`
> seam **as one instance** — `ShippingLadder.makeWithMemory` fills all three slots with it, so
> the order that offers the accessibility rung and the rung that accepts the application can
> never disagree. `LadderInjector` takes an optional recorder (nil is the C4 injector, byte for
> byte) and its persist is detached: the snapshot is applied in memory before `inject` returns,
> and the disk write is chained off the latency path. What remains unbuilt is the Apps tab and
> the matrix (see §9).*

> *Annotated (`context-provider`, 2026-09-18) — the Context row above is real end to end. The
> composed wiring is additive in `VoccaBootstrap` (`ContextWiring.swift`, the `ConverseWiring`
> precedent): the consent-gated per-turn resolution (the `ContextConsentGate` declines before
> any AX call — never-read is structural), the indicator fold (`contextChanged` → the
> per-fold non-dismissable `eye` badge; never lights on Secure Input — a reducer row), the
> kill-switch routing (one action: reads stop, the in-flight snapshot is discarded — nothing
> persists — the badge clears in the same fold), and the grant-gated BYOK payload leg
> (`GrantedContextSource`, the AND-gate owning the ≤4 KB bound). `PROBE-CONTEXT` drives the
> composed default inside the zero-network interposer (first `NullContext`, then the shipped
> composition). The G5 pin was deliberately re-anchored twice for `AppBootstrap.swift`
> (`bootstrap-wiring` cef7978, `wiring-close` a51ba4f — the record, `docs/STATUS.md`); the
> dictation files stay byte-for-byte. The real app/selection resolution is the SMOKE leg
> (steps 139-143), executed by nothing in CI.*

```swift
protocol ASREngine: Sendable {
    var identity: EngineIdentity { get }
    var supportsStreaming: Bool { get }

    func prepare() async throws               // warm-start hook (C7)
    func transcribe(_ buffer: AudioBuffer) async throws -> Transcript
    // additive P6/M2 context channel; default ignores context and delegates above
    func transcribe(_ buffer: AudioBuffer, context: DictationContext) async throws -> Transcript

    /// Streaming engines yield partials then exactly one isFinal. Batch
    /// engines get a default impl that yields one final — callers never branch.
    func stream(_ chunks: AsyncStream<AudioBuffer>) -> AsyncThrowingStream<Transcript, Error>
}

protocol CleanupProvider: Sendable {
    var identity: ProviderIdentity { get }
    var requiresNetwork: Bool { get }         // true ⇒ egress badge, enforced in UI
    func clean(_ transcript: Transcript, context: CleanupContext) async throws -> String
}

protocol TextInjector: Sendable {
    func inject(_ text: String, into target: TargetContext) async -> InjectionResult
}

protocol SpeechSynthesizer: Sendable {
    var identity: VoiceIdentity { get }
    func speak(_ text: String) -> AsyncThrowingStream<AudioChunk, Error>
    func cancel() async                        // must halt ≤50 ms — barge-in depends on it
}
```

**`requiresNetwork` is load-bearing.** The widget reads it directly to decide whether the egress badge shows. A provider cannot make a network call without declaring it, because the CI interposer (§14) fails the build if a provider with `requiresNetwork == false` opens a socket.

> **Amended (`own-speech-model` M2, 2026-12-29).** The additive context channel in the
> `ASREngine` snippet above is `DictationContext` (`VoccaCore/DictationContext.swift`, a
> Foundation-free bounded/ranked phrase list with dictionary/project/harness-skill/correction
> provenance). The protocol requirement has a default implementation that ignores the context
> and delegates to `transcribe(_:)`, so every existing engine and test is byte-identical when no
> context is present. `DictationContextBuilder` is pure (consent denied → empty; caps at 64
> entries / 80 chars; deduplicates by normalized phrase; excludes hidden/path/secret-like
> candidates); `ProjectVocabularyReader` (`VoccaContext/Skills/`) reads project/working-directory
> names through the metadata-only `HarnessSkillFileSystem` seam (never file contents, `.git`
> root walk, secret/build-directory filtering). No engine consumes context yet and no
> composition-root wiring exists; M3 trains against the canonical format and M4 wires the
> opt-in model engine that consumes it.

---

## 6. The dictation path and its latency budget

The P2 gate is p50 ≤ 400 ms, p95 ≤ 800 ms from key-up to text-on-screen. That budget is allocated, not hoped for:

```
⌥Space DOWN
   │
   ├─ [ ? ms]   AudioCapture.begin() — engine started ON DEMAND, not kept warm.
   │             Cost is deliberately unquantified here: measure it, see below.
   ├─           widget → .recording, live waveform
   ├─           speculative ASR consumes the buffer as it fills  ◄── C7
   │
⌥Space UP ═══════════════ latency clock starts here ═══════════════
   │
   ├─ [ ≤30 ms] capture close + final buffer assembly
   ├─ [≤250 ms] ASREngine finalizes  (most work already done speculatively)
   ├─ [ ≤10 ms] CleanupProvider — rules path; budget-capped, degrades to raw
   ├─ [≤100 ms] TextInjector ladder — rung chosen from strategy memory (C8)
   │
   └─ text on screen                          p50 target ≤400 ms
```

**Why speculative ASR is the whole trick.** Without it, a 10-second utterance pays full ASR cost after key-up and p50 lands near a second. With it, only the tail is unprocessed at key-up, and Parakeet's RTF (~0.042 on M4) makes that tail cheap. Everything else in the budget is small by comparison — which is also why cleanup gets 10 ms and not 200: at P1 the default is rules, and if an LLM is opted into, the user has knowingly bought latency.

**Why the audio engine is *not* kept warm — privacy beats the milliseconds.** An earlier version of this document assumed a permanently-running `AVAudioEngine`, on the reasoning that a warm engine makes `begin()` nearly free. The SDK forecloses it: `AVAudioEngine.h:465-466` states that "if the engine has at any point previously had its inputNode enabled and permission to record was granted, then any time the engine is running, the mic-in-use indicator will appear." A warm engine therefore means macOS's **orange microphone dot is lit permanently, whether or not we are recording** — which for a tool whose entire pitch is "your audio never leaves your Mac" is the single most damaging signal we could emit. It would say, continuously and in the OS's own voice, the opposite of the promise. So the engine starts on `⌥Space` down and stops on release; when Vocca is idle, the dot is dark, because nothing is listening.

Three mitigations make the on-demand start cheap without running the engine:

1. **`prepare()` after every stop**, so allocation and graph setup are already done when `start()` is called.
2. **Allocate the engine, sink node, converter and ring buffer once, for the app's lifetime.** A press does `start()`/`stop()` and nothing else — never a graph rebuild, which is the genuinely expensive operation.
3. **Measure the start cost; do not assume it.** This span is inside the pre-key-up window and so outside the p50 clock, but it delays the waveform — the "it heard me" signal — and `PRODUCT_SPEC.md` promises that within one frame. Treat it as a first-class number with its own acceptance threshold rather than a rounding error.

The same header notes that an app switching between output-only and input-output configurations may want **two engine instances**, one per configuration. Worth remembering at C9, when TTS playback arrives and the naive move is to reuse the capture engine.

**Resolved at C10 (`turn-taking-barge-in`, 2026-09-15).** The playback path ships a **separate `AVAudioEngine`** — `SystemPlaybackOutput`, the real output behind the `PlaybackOutputSeam` in `VoccaAudio/Playback/SystemPlayback.swift` — exactly the two-instances shape the header warns about; the naive reuse of the capture engine was not taken. The voice loop's capture is a third graph instance (`ContinuousAudioSource`/`StreamingCapture` over its own `AudioCaptureGraph`), which keeps one realtime producer per ring and the SPSC warrant intact.

Note that this is separate from, and does not contradict, the **model** warm-start in C7 (`ASREngine.prepare()`, `ROADMAP.md`'s warm-start metric). A resident CoreML model holds no audio device and lights nothing; keeping the ASR engine warm is free of this problem entirely. It is specifically the *audio* engine that must go cold.

Every stage emits a span into a **local-only** `LatencyRecorder`. Never transmitted, inspectable in settings, and the CI benchmark asserts against it so a regression names its own culprit.

**Harness skill invocation (`harness-skill-invocation`, 2026-12-28).** The optional
`DictationPipeline.skillInvocation` closure runs on the final cleaned text (after cleanup, before
live-text reconciliation or the injection ladder); the shipped `AppBootstrap` passes the local
`HarnessSkillResolver` for dictation only. The resolver refuses Secure Input and missing focus
first, walks the focused application's libproc process subtree for a supported harness CLI, reads
the harness process's working directory (falling back to the focused app's), and scans project
skill directories up to the nearest `.git` root by name only. Matching is pure and deterministic
(`HarnessSkillRewriter`); a miss returns the original text unchanged. Nothing here touches the
network, spawns a child, or reads skill bodies; the layout puts the FileManager seam in
`VoccaContext/Skills/HarnessSkillFileSystem.swift` and the libproc reads in
`VoccaContext/Skills/HarnessProcessRead.swift`, with decisions above both.

**The C7 remainder, as shipped (2026-08-25, `warm-start-streaming`).** The warm-start hook is
pinned and gated: launch runs `prepareIfNeeded()` exactly once (never on the session path),
`EngineTiming`'s `.firstAfterLaunch`-vs-`.warmTranscribe` samples feed a pure
`WarmStartRatio` evaluator against the 1.2 bound (`WarmStartTargets`, in exactly one file),
and the benchmark gate carries the verdict as a row — the closed four-span session record is
unchanged. The widget-only streaming *mechanism* ships behind a new Core seam
(`PartialTranscriptSink`): `DictationPipeline.routeStreaming` consumes `stream(_:)`
unconditionally (the seam's batch default is the degradation — no caller branches on
`supportsStreaming`), partials reach the widget store only, and the zero-injection-before-
final guard is a permanent test. **What is not shipped and must not be implied:** no real
engine streams yet (both `supportsStreaming == false`), the speculative pre-key-up feed is
deferred, and open question 2 below stands exactly as written — the widget guard and the
record are the claims, never a latency number CI did not produce.

---

## 7. Threading and concurrency

```
┌─ Realtime audio thread ─────────────────────────────────────┐
│  AVAudioSinkNode receiver block — NOT installTap (see below)│
│  No allocation, no locks, no logging, no Swift runtime      │
│  calls that can allocate. Writes into a lock-free ring      │
│  buffer and nothing else.                                   │
└──────────────────────┬──────────────────────────────────────┘
                       │ drain
┌─ AudioActor ─────────▼──────────────────────────────────────┐
│  Owns the ring buffer, session lifecycle, watchdog.         │
└──────────────────────┬──────────────────────────────────────┘
                       │
┌─ SessionMachine (VoccaCore), owned by whoever owns the tap ─┐
│  The orchestrator. Owns SessionMode, drives the pipeline,   │
│  owns TranscriptCustody. Single source of truth for state.  │
│  SessionMode is the explicit `SessionModeMachine` since     │
│  `dual-mode` (2026-09-16) — chord-keyed at session start,   │
│  no implicit switching, the injection path reachable only   │
│  from the dictate state (§5)                                │
└───┬──────────┬──────────┬──────────┬────────────────────────┘
    │          │          │          │
 ASRActor  TextActor  InjectActor  SpeechActor
    │          │          │          │
┌───▼──────────▼──────────▼──────────▼────────────────────────┐
│  @MainActor — SwiftUI only. Renders state. Never computes,  │
│  never blocks, never touches AX.                            │
└─────────────────────────────────────────────────────────────┘
```

**Three rules that are not negotiable:**

1. **AX calls never run on the main thread.** `AXUIElementCopyAttributeValue` against an unresponsive app blocks for the full AX timeout, and on the main thread that is a frozen UI — a documented, commonly-hit macOS trap. `InjectActor` owns every AX call, with an explicit per-call timeout below the system default.
2. **The realtime audio thread does nothing but write samples.** Any allocation or lock there produces glitches that sound like a broken product.
3. **`SessionMachine` is the only place session state lives.** The widget renders a projection of it. No component infers session state from its own local flags — that's how you get stuck-recording bugs that only reproduce on someone else's machine.

   `SessionMachine` (`VoccaCore`, C1) is **synchronous and not `Sendable`** — not the actor this
   section originally sketched. A `CGEvent` tap callback is a synchronous C function that must
   return *this event's* disposition, swallow or pass through, before it returns; `await` cannot
   appear on that path, because by the time an actor hop resolved, the event would already have
   reached the focused application. So isolation belongs to whoever owns the tap, not to the
   machine itself: `hotkey-source` constructs it on `@MainActor`, runs the tap on the main run
   loop, and uses `MainActor.assumeIsolated` inside the callback. Everything the machine *returns*
   (`SessionEffect`, `SessionOutcome`) is `Sendable` and crosses freely to the actor that
   transcribes. One consequence is not optional: the machine must be **constructed** in the
   isolation domain that owns it — passing an already-built instance into an actor's `init` from
   outside is a `sending` diagnostic, not a warning, because the machine still carries no
   concurrency safety of its own once it exists.

**The capture primitive is `AVAudioSinkNode`, not `installTap`.** This document previously said "AVAudioEngine tap", which cannot satisfy rule 2 above — the rule and the mechanism were in direct contradiction, and the mechanism was the wrong one. Two reasons, both from the headers:

- **`installTap` is not documented as realtime.** `AVAudioNode.h:30` says only "CAUTION: This callback may be invoked on a thread other than the main thread" — a warning about thread-safety, not a realtime guarantee. `AVAudioSinkNode.h:64` is the API that actually states its block "will be called on the realtime thread." If we are going to write realtime-discipline code, it needs to run on the thread that has those constraints, not on one that merely might.
- **`installTap` has a 100 ms floor.** `AVAudioNode.h:86` gives its `bufferSize` as "Supported range is [100, 400] ms". A 100 ms minimum buffer is **25% of P2's entire 400 ms p50 budget**, spent before a single sample reaches us and bought nothing. That is not a cost we can optimize away later; it is structural to the API.

`AVAudioSinkNode.h:38` also notes the node "does not support format conversion", so the connection must use the input node's own output format — hardware will hand us 44.1/48 kHz, or 16 kHz over Bluetooth HFP. Conversion to the canonical 16 kHz mono Float32 of `AudioBuffer` (§4) happens on the **consumer** side, off the realtime thread, because `AVAudioConverter` allocates.

**One consequence shapes the seam.** `AVAudioSinkNode.h:48` records that the sink node is **unsupported in manual rendering mode** — the offline mode that would otherwise let CI drive audio through the real graph with no hardware. There is therefore no offline equivalent of the realtime path, which is why the `AudioCaptureSource` seam must sit **above** the node rather than wrap it. A seam drawn below the node would be untestable headlessly, permanently. See `docs/SMOKE_CHECKLIST.md` for what this costs us in CI coverage and what has to be checked by hand instead.

---

## 8. Audio session lifecycle and the watchdog

```
  idle ──key-down──► recording ──key-up──► transcribing ──► delivering ──► idle
                         │                                       │
                         └──watchdog / cancel──► aborting ────────┘
```

**The watchdog exists because key-up is not guaranteed.** The hotkey can be stolen by another app, the system can sleep, the app can lose focus mid-press, `CGEvent` taps get disabled by the system under load. A capture session that outlives its key-up is a hot mic the user didn't ask for — an unacceptable failure in a privacy-first tool.

So: every session carries a hard ceiling (default 120 s, configurable), *and* a key-state poll that verifies the physical key is still down. Either tripping ends the session **and still runs the pipeline on what was captured** — an unexpectedly-ended session yields its transcript to custody rather than discarding it. I1 has no exceptions.

`CGEvent` tap health is monitored and re-armed on `tapDisabledByTimeout` / `tapDisabledByUserInput`, which macOS issues without warning.

**Re-arming is only half of it, and the other half is the one that matters.** *(Amended 2026-08-05, `hotkey-source` phase 3.)* A disabled tap receives nothing at all, so the key-up that would have ended an in-flight session is never coming — which means every recovery must **end the session first**, before it does anything that could fail. That is unconditional across every route into `TapHealthPolicy`: the two disable notifications, `NSWorkspace.didWakeNotification` (taps die silently across sleep/wake), `com.apple.accessibility.api`, arming, and a deliberate teardown — and a health poll, which ends on every answer except "the tap is delivering and is not blocked", because it runs once a second for as long as Vocca does. That one exception is the reason the rule is worth having: a poll that ended unconditionally would end every session within a second of its start. A re-created tap always ends any in-flight session, because a tap that died may have dropped the key-up.

The two disable reasons **recover identically and are reported distinctly**: `tapDisabledByTimeout` means our own callback was too slow, and `tapDisabledByUserInput` means it was not. Only the diagnosis differs, which is why the policy returns where the tap stands and reports what happened through a separate channel — the seam itself cannot carry the distinction, since `RawKeyEvent.Kind.tapDisabled` is one kind for both.

---

## 9. The injection ladder

The single most failure-prone subsystem, and the reason its design is defensive rather than elegant.

**The premise:** `AXUIElementSetAttributeValue` on `kAXSelectedTextAttribute` **returns `.success` while inserting nothing** in a large class of apps (Electron, custom text views, browser-based editors). An AX-primary design therefore has a *silent* data-loss mode. So AX is used only where we've verified it works, and only with read-back confirmation.

```swift
func inject(_ text: String, into target: TargetContext) async -> InjectionResult {
    var attempted: [InjectionRung] = []

    // Rung 0 — refuse honestly rather than fail mysteriously.
    if target.isSecureInput {
        return failsafe(text, attempted: [], reason: .secureInput)
    }

    for rung in strategyStore.orderedLadder(for: target.bundleID) {
        attempted.append(rung)
        if let result = await attempt(rung, text, target, attempted) {
            strategyStore.recordSuccess(rung, for: target.bundleID)
            return result
        }
        strategyStore.recordFailure(rung, for: target.bundleID)
    }
    return failsafe(text, attempted: attempted, reason: .exhausted)   // I1
}
```

| Rung | Mechanism | Guard |
|------|-----------|-------|
| 1 `accessibility` | Set `kAXSelectedTextAttribute` | **Allowlist-gated + read-back verified.** Success without verification counts as failure. |
| 2 `clipboardPaste` | Save → set → synth ⌘V → settle → restore | The workhorse. Clipboard protocol below. |
| 3 `keystrokeSynthesis` | `CGEvent` unicode keystrokes | Slow; for fields that refuse paste. Chunked, rate-limited. |
| 4 `widgetFailsafe` | Text held in widget, ⌘C copies | **Always succeeds.** The floor under I1. |

**Clipboard protocol** — the fiddly part, because clipboard managers (Raycast, Alfred, Paste, Maccy) race us for pasteboard ownership:

```
1. snapshot NSPasteboard (all types, not just .string) + changeCount
2. write text, note new changeCount
3. synthesize ⌘V
4. settle delay (~80 ms, adaptive per app from strategy memory)
5. restore snapshot — but ONLY if changeCount is still ours.
   If a manager took ownership, we do NOT clobber it; we log and move on.
   Stomping the user's clipboard manager is worse than leaving our text there.
```

**Strategy memory (C8)** persists the winning rung per bundle ID, seeds known-hostile apps at first run, demotes on failure, and re-probes on a decay schedule so an app update that fixes AX is eventually noticed rather than permanently written off.

*Status (memory-order aspect, 2026-08-27): the ladder learns. The pure vocabulary shipped in `core-memory` (`VoccaCore/StrategyMemory/`), the store in `store-seam`, and this aspect joined them to the ladder: the memory-backed order and allowlist, the seeded hostile set (`SeededHostileApps` — Chrome, which is how Google Docs actually reports itself, and Slack), the recording hook in `LadderInjector.inject`, and the composition root's `AppBootstrap.assembleShippingLadder` (store → loaded snapshot → memory → ladder, pinned in that order). Promotion works because the projection answers both questions: a non-allowlisted app that delivers by clipboard is marked a candidate, re-probed once after the window, and promoted only by a **read-back-verified** AX win — a failed probe is re-demoted with a fresh window. The Apps tab (`VoccaUI/Apps/`) is the fifth Settings tab: the health column, the absolute per-app override, and the reset that clears learning while preserving pins — a pure reducer, with writes going through the memory so a pin applies to the next dictation and reads going to the store, since the memory's launch-minted seeds are seed rather than learning. `Scripts/injection-matrix.sh` + `SMOKE_CHECKLIST.md` §12 are the ≥95% measurement surface (22 rows, per-release tracked table). **No part of this has run against a real application**: the accessibility and clipboard rungs are executed by nothing in CI, the Apps page has never been rendered, and **the matrix has never been run** — so what is proven headlessly is the learning, not the typing, and the ≥95% figure does not yet exist.*

---

## 10. `TranscriptCustody` — how I1 is actually enforced

An invariant that lives only in prose gets violated. This one has an owner.

```swift
actor TranscriptCustody {
    /// Takes ownership the instant ASR produces text. Returns a token that
    /// MUST be resolved. A token deinit'd unresolved is a fatal error in
    /// debug and a recovery-journal write in release.
    func take(_ text: String, session: SessionID) -> CustodyToken
    func resolve(_ token: CustodyToken, delivered: InjectionResult)
    func surrender(_ token: CustodyToken)   // → widget failsafe, still delivered
}
```

- Custody begins at ASR completion, **before** cleanup. Cleanup failure therefore cannot lose text; the raw string is already held.
- Every transcript is journaled to disk (`~/Library/Application Support/Vocca/recovery/`) until resolved, so a crash mid-injection is recoverable on next launch. Journal entries are deleted on resolve, and the directory is bounded and purged on a retention policy — a privacy tool must not accumulate a shadow archive of everything you ever said.
- The unresolved-token check is a test assertion, not just a runtime one: the fault-injection harness (§14) forces every rung to fail and asserts custody always resolves.

> **Amended (`failsafe-surface`, 2026-08-09).** The recovery half of custody shipped:
> `VoccaInject/Journal/` implements the journaling bullet above, behind the core's
> `TranscriptHolder` seam — the ladder hands a `HeldTranscript` to `hold`, which is **durable
> before it returns** (PRD R6: the write is part of the failsafe hand-off, not after it, so a
> crash between ladder exhaustion and the journal write cannot lose a transcript — asserted by
> test, not documented). The decisions live in `RecoveryJournal` — bounded eviction (oldest
> first, at a capacity the composition root sets), purge-on-resolve, load-on-launch — over an
> injected `JournalStore` seam, and `FileSystemJournalStore` is the one file in `VoccaInject`
> permitted to name `FileManager` (the journal seam's entry in the H7 per-seam table; the
> family is scoped to the module because `VoccaASR` already names `FileManager` in three files).
> Each write is an atomic temp-write-then-rename, and the journal is exercised headlessly over
> fakes *and* against a real temp directory — `FileManager` works in CI, so this adapter is
> tested, not merely linted. The `TranscriptCustody` actor above remains the future ownership
> shape; the journal is its recovery half's first implementation.

---

## 11. Cleanup pipeline

```
Transcript ──► [custody taken] ──► RulesCleanup ──► optional LLM ──► String
                     │                   │               │
                     │              always runs     opt-in only
                     │              (<10 ms)        provider-declared budget,
                     │                              caller-enforced
                     │
                     └── on ANY failure or timeout at any stage:
                         the raw transcript proceeds to injection (I5)
```

The budget lives in `CleanupContext` and is **provider-declared**: each provider declares its own
`budget` (`CleanupProvider.budget`, 10 ms for rules, 5 s for an LLM rung), the caller
(`SessionActor`) races the *declared* number with `Task` cancellation rather than trusting the
provider, and expiry is not an error the user sees — it's a silent degrade to raw text, counted
in local metrics. At P1 the default is rules, and if an LLM is opted into, the user has knowingly
bought latency (`prd.md` M1).

`RulesCleanup` is a pure function over `(String, [ReplacementRule]) -> String`: filler removal, sentence segmentation and terminal punctuation, capitalization, spoken-punctuation commands, number/unit normalization, then user dictionary rules in declared order. Pure means table-driven tests, and table-driven tests mean the rule set can grow safely.

The user dictionary is plain JSON in Application Support — hand-editable and version-controllable, because the people who need a custom dictionary most (developers, clinicians, lawyers) are exactly the people who will want to sync it.

*Annotated (`dual-mode`, 2026-09-16): `CleanupContext.mode` is **consumed at last** — the
`CleanupResolver` gained `resolve(mode: SessionMode)` (the no-arg `resolve()` is
`resolve(mode: .dictation)`, same decision table, same degrade, same cache), and the converse
path calls `resolve(mode: .conversing)`. The per-mode selection persists in `cleanup-config.json`
under the `converseProvider` key (`CleanupConfigDraft.converseProvider`, default `.rules`; an
existing file without the key decodes to converse `.rules` — no migration), with the Cleanup
tab's converse picker as the one control. The timeout-yields-raw policy is unchanged.*

---

## 12. Voice loop (P3) — full duplex and barge-in

```
        ┌──────────────── continuous capture ────────────────┐
        │                                                    │
  mic ──┼──► SileroVAD ──► speech? ──► ParakeetEOU ──► turn? ─┼──► ASR ──► agent
        │        │                                           │
        │        └── speech detected DURING playback ────────┼──► BARGE-IN
        │                                                    │
  spk ◄─┴──── SpeechSynthesizer ◄── duckable output ──────────┘
                     ▲
                     └── cancel() must halt ≤50 ms
```

**Barge-in signal path**, budgeted to the 200 ms gate: VAD fires (~30 ms frame) → `TurnTakingLoop` receives interrupt → `synthesizer.cancel()` (≤50 ms) → output ducked and stopped → interrupted reply discarded → capture already running, so the interrupting words are **already in the buffer**. That last point is why capture is continuous rather than started on interrupt: starting capture at interrupt time loses the first syllables, which is precisely what makes barge-in feel broken. *Annotated (`turn-taking-barge-in`, 2026-09-15): the machine in that sentence is the shipped `TurnTakingLoop` — synchronous and owner-isolated in the `SessionMachine` shape (§7), never an actor; the diagram's older "`SessionActor` receives interrupt" sketch was rejected with it.*

**Echo rejection** is not optional and must be verified on speakers, not headphones — headphones make the problem vanish and speakers are how people actually use it. Approach: known-output reference cancellation, plus a hard gate that discards capture whose energy correlates with the synthesizer's own output within the playback window.

**Turn detection scoring** weights false cutoffs **5× worse** than late commits. Being interrupted mid-sentence is the failure users won't forgive; waiting an extra 200 ms is one they never notice.

**Hold-to-talk remains available forever** as the escape hatch. When endpointing misjudges, the user must always have a mode where their finger is the ground truth.

That is unchanged by the 2026-08-25 amendment making **toggle the shipped default** (`ROADMAP.md`, `PRODUCT_SPEC.md`): "available forever" is a statement about the mode existing, not about it being the default. Both configurations of the machine are constructed and owned at every launch; `DictationLoopRoot.defaultMode` decides only which one the tap's events reach, and `setActiveMode(_:)` moves that route. The escape hatch this paragraph is about is therefore still there, and the endpointing argument it rests on is untouched — it concerns P3's VAD, which P0 does not run in either mode.

*Annotated (`dual-mode`, 2026-09-16) — the loop is now WIRED, additively, in `VoccaBootstrap` (`ConverseWiring.swift`, `composeConverseWiring`): the C10 recipe executes — a capture-stream driver (`ConverseLoopDriver`) over `StreamingCapture` (or `RefusingContinuousCapture` when the graph refuses), the loop composed with the fallback `EnergyVAD`/`SilenceThresholdDetector` pair and the shipped reply stand-in `EchoReplyGenerator`, utterance → ASR (`engineIfReady`) → cleanup (`resolve(mode: .conversing)`) → reply → render → playback (`SystemPlayback` with `reportPlayback*`), the barge-in path applied, and `onStateChange` folded through `WidgetProjection.project(turnState:)` into the widget store (the only source of the CONVERSING state). The mode machine (`SessionModeMachine`, §5) owns the chord routing: a converse-chord press starts/stops the driver, system triggers end every session, and the dictate wiring is byte-for-byte today's — the machine's dictate rows forward to it unchanged. The `PROBE-CONVERSE` leg drives the converse default work inside the zero-network interposer; the realtime conversation is the SMOKE leg (steps 134-138), executed by nothing in CI.*

*Annotated (`reply-text-rendering`, 2026-10-03) — the driver gained the **reply sink** (`ConverseLoopDriver.converseReplySink`, additive, default no-op): the reply text at `.speakReply` before the render starts (the ask's question and the action handler's reply through the same one point), `nil` on listening/idle and on barge-in, and no clear on a render failure; `AppBootstrap` folds it into the widget store's `presentReply(_:)`, and the CONVERSING surface renders the bounded reply text (`WidgetTiming.maxReplyCharacters`) in a bubble beneath the pill — addition-only, the five cues untouched.*

---

## 13. Models, storage, and permissions

**Storage layout** — nothing ships in the app bundle except code, so the download stays small:

```
~/Library/Application Support/Vocca/
  models/<tier-storage-id>/<ver>/   # downloaded, checksum-verified, resumable
  config.json                       # settings
  cleanup-config.json               # cleanup provider selection — the Cleanup tab writes it,
                                    #   and it stays hand-editable (llm-cleanup, settings-live-controls)
  conversation.json                 # the bounded recent-turns window — the last 50 CONVERSING
                                    #   turns (utterance, reply, interrupted), 2000-character
                                    #   caps, oldest-first eviction, Forget deletes the file.
                                    #   A bounded, purgeable window — never the banned history
                                    #   browser (turn-history, 2026-10-11)
  dictionary.json                   # user replacement rules — hand-editable
  strategies.json                   # per-app injection memory
  recovery/                         # transcript journal (bounded, purged)
  usage.json                        # local-only daily-use ledger — never sent: one row per
                                    #   calendar day, bounded at 30, holding outcome counts,
                                    #   rung tallies and latency histogram buckets. Shape only —
                                    #   no transcript text, no wall-clock times, no per-session
                                    #   rows (daily-use-ledger, 2026-09-07)
```

**`usage.json`, not `metrics.sqlite`** (amended 2026-09-07). This slot reserved SQLite before
anything was built. JSON is what shipped: thirty day-rows sit well under 10 KB, every other store
in the tree is versioned JSON behind a one-file `FileManager` seam, and SQLite would have added a
dependency and a migration surface to a file that is a tally. The file carries the histogram's
bucket bounds alongside its counts, because counts are meaningless without the bounds that
produced them — a build whose bounds differ loads an empty history loudly rather than re-reading
old buckets as different latencies.

**Keyed by tier, not by engine** (`settings-live-controls`, 2026-08-29). An engine's tiers are
different artifacts of different sizes under different names, so two tiers sharing a directory key
share a directory *and a verified marker* — which is what the two Whisper manifests did, making one
tier's download satisfy the other's presence check. `EngineTier.storageID` is the directory key;
`EngineCandidate.id` remains the **attribution** key a transcript is signed with, correctly shared
across an engine's tiers.

**Not on disk:** the engine selection, its tier, and the activation mode live in `UserDefaults`
behind the `SettingsStore` seam — a scalar-settings decision that needs a synchronous read at
launch, following `CompletionFlagStore`'s precedent rather than the JSON-file idiom. They are the
second and only other entry in the UserDefaults seam table.

The BYOK cleanup rung's key lives **not here but in the login Keychain**, as
`dev.vocca.Vocca.byok-key` (app-only access, `byok-provider`): the key is never readable from the
config file, a log, or a crash surface — the file names the endpoint and the model, never the
secret.

**The onboarding completion flag is `UserDefaults`, behind a one-file seam.** `CompletionFlagStore`
(`VoccaUI/Onboarding/`) is the repository's first UserDefaults-naming file (the seam table's
reviewed amendment), key `onboarding.complete`. The read is synchronous because `main()` decides
whether to show the onboarding window on it (window-server rule: `main()` shows, `configure` never
constructs a window); only TRY IT success writes it (R4, reducer-pinned).

**Permissions matrix.** Each is requested *at the moment it's first needed*, with copy explaining what we do and don't do — never in a first-run wall of dialogs:

| Permission | Needed for | Requested at | If denied |
|-----------|------------|--------------|-----------|
| Microphone | All capture | The onboarding flow's PERMISSIONS step (`requestAccess` on the row's appear — one at a time, never a wall) | Hard block, with a direct link to the settings pane |
| **Accessibility** | **Global hotkey tap** + AX injection + context | **First launch** — the pane button is its prompt (no request API exists) | **Hard block — no hotkey, no product** |
| Automation (per-app) | Some AX targets | Per app, on demand | That app drops to clipboard rung |

> **Amended (`first-run-permissions`, 2026-08-27).** The matrix's prompts are now presented by the
> five-step onboarding window (`VoccaUI/Onboarding/`), one at a time, never a wall: the Microphone
> row calls `MicrophoneAuthorization.requestAccess` as it appears — `MicrophoneAuthorization` is
> the third AVFoundation-naming file in `VoccaAudio` (the expected-set lint's reviewed amendment)
> — and the Accessibility row's pane button is its prompt, per the note below. The reads feeding
> the live ✓/✗ are `MicrophoneAuthorization.authorizationStatus()` and
> `AXSource.isProcessTrusted()`. `SystemSettingsPane` (the two frozen pane URLs, lifted from
> `AppBootstrap`) and `AppRelaunch` (terminate + relaunch — executed by nothing in CI, the
> tap-adapter precedent) are the AppKit glue files in `VoccaUI`. The onboarding window is the
> **second focus-taking window**, following the `SettingsWindow` activation-policy dance exactly
> (`.regular` on show, `.accessory` on close). TRY IT's transcript lands through a dedicated
> delivery sink (`OnboardingDeliverySink`) — the composed pipeline with only the delivery end
> swapped, a one-decision composition (`injectorComposition(completionFlag:)`: the ladder once
> `onboarding.complete`, the onboarding sink until then). The real-machine rows are
> `SMOKE_CHECKLIST.md` steps 81–86.

**The hotkey needs Accessibility, not Input Monitoring.** This table previously assigned Input Monitoring to the global hotkey tap. That is wrong, and it is wrong in the direction that would have shipped a broken product. `CGEvent.h:274-279`: event taps "may only receive key up and down events if access for assistive devices is enabled … If the tap is not permitted to monitor these events when the tap is created, then the appropriate bits in the mask are cleared. If that results in an empty mask, then NULL is returned."

Input Monitoring covers a **listen-only** tap. Vocca cannot use one: `⌥Space` must be **swallowed**, because if it passes through, macOS inserts U+00A0 NO-BREAK SPACE into the very field the user is dictating into — a bug that corrupts the output of every single dictation. Swallowing requires an active tap (`kCGEventTapOptionDefault`), and an active keyboard tap requires **Accessibility**. Accessibility supersedes Input Monitoring, so the grant that makes injection work is the same grant that makes the hotkey work.

Two operational consequences:

- **`CGEvent.tapCreate` returning `nil` *is* the permission check.** There is no separate API that reports the grant, and no entitlement or `NS*UsageDescription` key exists for Accessibility — the system dialog's text is fixed and we cannot add a word to it. Our onboarding copy is therefore the *only* explanation the user will ever read for the scariest permission macOS asks for.
- **After a grant, the tap must be destroyed and re-created.** Its event mask was cleared at creation time, when we had no permission; `CGEventTapEnable` re-enables a tap but cannot restore a mask that was emptied. Re-arming the old tap yields a live tap that receives nothing — a silent failure. Observe `com.apple.accessibility.api` and rebuild.

**The silver lining is that the incremental cost is zero.** C4's injection ladder needs Accessibility regardless, so moving the hotkey onto the same grant removes an entire permission from onboarding rather than adding one. The correction makes first run shorter, not longer.

**Entitlements:** the app is **not sandboxed** (AX injection into arbitrary apps is incompatible with the sandbox), is Developer ID signed, hardened-runtime enabled, and notarized. It carries `com.apple.security.device.audio-input`, which — as §2 notes — is a hardened-runtime capability and is required even outside the sandbox. Signing and notarization are wired up in **week 1** — the combination of non-sandboxed + Accessibility + an active keyboard event tap draws review scrutiny, and that is not a discovery to make at ship time.

---

## 14. Testing architecture

Every seam has a fake; every capability's acceptance from `CAPABILITY_ROADMAP.md` is a test that exists before its code.

| Harness | What it does | Gates |
|---------|--------------|-------|
| **Fixture suite** | Canonical audio → expected transcript, run **parameterized over every `ASREngine`** | C2, C3 |
| **Offline assertion** | Fixture suite re-run with the network interface down | C2 |
| **Fault injection** | Forces each injection rung to fail — including AX's *silent* success-with-no-insert — in every combination | C4 |
| **App matrix driver** | `Scripts/injection-matrix.sh` — 22 rows across 20+ real apps, semi-automated per release; its `--self-check` is the only CI-runnable half | C4, C8 |
| **Network interposer** | Asserts **zero outbound connections** on the default path | C6 — **permanent release blocker** |
| **Benchmark harness** | Replays fixtures, asserts p50/p95, fails CI on regression | C7 |
| **Conversational set** | Labelled turn boundaries; scores endpointing with 5× false-cutoff weight. **Shipped (`turn-taking-barge-in`, 2026-09-15):** the `TurnCommitmentScorer` + scripted corpus + harness run in CI (passing corpus 1.0000 with zero false cutoffs; the planted-false-cutoff corpus genuinely fails at 0.0000; the late-commit corpus 0.2500); the founder-recorded set is SMOKE 131, recorded never gated | C10 |
| **Mode-machine acceptance** | **Shipped (`dual-mode`, 2026-09-16):** the prohibition — no `TextInjector` call is ever made from the converse path, enforced by type/assertion and asserted in CI (`ModeProhibitionTests` + the seam-lint scan) — and the mode-transition reset (full state reset with no carryover of buffer, transcript, or target, `ModeResetTests`); `PROBE-CONVERSE` drives the converse default work inside the zero-network interposer. The realtime conversation is the SMOKE leg (134-138), founder-run, recorded never gated | C11 |
| **Context acceptance** | **Shipped (`context-provider`, 2026-09-18):** the never-read test (the consent gate declines before any AX call, ordering asserted with recording fakes + a planted-violation control), the never-in-payload test (against the one payload-building site, `BYOKCleanupProvider.clean`), the scripted-corpus resolution harness (`ContextResolutionScorer` — the 22-row corpus clears ≥95%, the planted 2-miss corpus fails loudly at 0.909), and `PROBE-CONTEXT` driving the composed default inside the zero-network interposer — all in CI. The real app/selection resolution is the SMOKE leg (139-143), founder-run, recorded never gated | C12 |
| **Custody audit** | Asserts no `CustodyToken` is ever deinit'd unresolved | I1, all phases |

The load-bearing tests are the failure-path ones. Any competent implementation passes the happy path; what distinguishes this product is that the ladder's fourth rung always catches, and only fault injection proves it.

---

## 15. Deliberately not in this architecture

- **No cross-platform abstraction layer.** macOS-only is locked; a speculative platform seam would cost us the ANE path and buy nothing. Revisit only after the macOS experience is genuinely good.
- **No plugin runtime or scripting engine.** Extension happens through the Swift seams and (P4) MCP. A second extension mechanism is a second security surface.
- **No cloud anything in the OSS core.** BYOK is the user bringing *their* endpoint. The hosted tier is a later, separate, opt-in layer that slots into three existing seams and removes nothing.
- **No per-user telemetry.** Metrics are local, inspectable, and never transmitted. P5's "weekly active installs" is opt-in and aggregate-only.
- **No dependency on a single model checkpoint.** Two ASR engines and two synthesizers ship from the start, precisely so a model going stale is a settings change and not a crisis.

---

## 16. Open questions

Flagged honestly rather than papered over. None blocks C1.

1. **Kokoro in Swift.** ~~Whether we bind Kokoro through a C/C++ shim, an ONNX/CoreML conversion, or a bundled MLX path is unresolved.~~ **IMPLEMENTED 2026-09-14 (`kokoro-binding`).** CoreML/ANE via a Swift port — Jud/kokoro-coreml (Apache-2.0, pre-converted ~99 MB model) — shipped as `KokoroEngine` in `VoccaSpeech`, provisioned through the existing C2 store with the path injected from the composition root; one voice (af_heart) initially. The VoccaBridge C-shim reservation is overtaken by the ecosystem (no maintained Swift-Kokoro-on-onnxruntime path; the whisper precedent shows a C-ABI bridge needs no module boundary of its own). The vetting gate passed 2026-09-14 with three recorded corrections: the phonemizer is the port's **bundled English G2P + BART fallback**, not Misaki; both dependencies declare `swift-tools-version: 6.2` (CI moved Xcode 16 → 26); the artifact is the single `models-2026-03-23` tarball with `vocab_index.json` absent (the port's bundled-tokenizer fallback covers it).
>
> **Amended (`kokoro-binding`, 2026-09-14) — the decision is IMPLEMENTED, not just resolved, and
> the corrections are recorded.** Question 1 now closes with shipped code, not a ratified pick:
> `KokoroEngine` conforms to `SpeechSynthesizer` in the one seam file
> `VoccaSpeech/Kokoro/KokoroEngine.swift`, the second real implementation alongside
> `SystemSynthesizer` (the two-implementation doctrine is satisfied). The port's init is
> deferred (init pure-local; the port engine constructs lazily on first speak — file IO +
> warmup thread are a model-load prepare fact), one `synthesize(text:voice:speed:)` per
> `SentenceChunker` sentence, cancel finishes the stream without waiting for the in-flight
> call (generation-tagged; the ≤50 ms contract survives the port's ~100 ms/chunk shape). The
> DI decision is implemented exactly as recorded: `VoccaBootstrap` downloads the pinned
> `models-2026-03-23` tarball via the store, extracts idempotently (trio marker), and injects
> the path — `configure` never provisions (probe contract). Three record corrections stand:
> phonemization is the port's bundled English G2P + BART fallback (not Misaki); both
> dependencies declare `swift-tools-version: 6.2` so CI runs Xcode 26; the artifact ships
> without `vocab_index.json` — the port's bundled tokenizer covers it. First warm TTFA
> measured 232.5 ms (SMOKE 130, recorded never gated; P3 budget ≤300 ms, `ROADMAP.md:209`).
> Details in `docs/STATUS.md`.
2. **Speculative-ASR correctness under revision.** Parakeet's streaming output can revise earlier tokens. The final-on-key-up result must be identical to a batch transcription of the same buffer, or the latency win is bought with accuracy. Needs measurement in C7, not assumption.
3. **AX allowlist bootstrap.** Whether the initial allowlist is hand-curated, community-contributed, or learned entirely from strategy memory. Leaning hand-curated for the top ~10 apps, then learned.
4. **Echo rejection on speakers** may need more than reference cancellation on some hardware. Budget real time for this in C10; it's the kind of problem that looks solved in a quiet room and isn't.
5. **Recovery-journal retention.** Bounded and purged — but the exact window is a genuine privacy-versus-recoverability tradeoff that deserves a deliberate decision, not a default.

> **Amended (`speculative-feed`, 2026-08-31) — the ring's consumer is handed over, deliberately
> and pinned.** The SPSC warrant's "at most one consumer" claim (`AudioRingBuffer.swift`, claim 1)
> now covers a consumer role that moves at the session boundary: `SpeculativeFeed` owns the
> consumer side during `.recording` (draining on its 50 ms tick) and `MicrophoneSource.endCapture`
> takes it back for the remainder drain. Both are main-actor, so the handover is serialized by
> the actor and the happens-before edge is the machine's synchronous `.ended` transition; the
> conversion stays contiguous because it is one `AudioFormatConverter` instance, chunked by the
> feed and finished by `endCapture`. The alternative — a second feed-owned buffer written by the
> interleaver — was rejected in the plan because it adds a second realtime-path writer, which the
> warrant breaks on. This is a contract change to `MicrophoneSource`'s drain, pinned by test and
> recorded in `docs/STATUS.md`; question 2 above stands exactly as written — no latency number
> is claimed from the feed, and the gate's span contract stays post-key-up (resolved in the
> benchmark-gate decision, `docs/STATUS.md`).
