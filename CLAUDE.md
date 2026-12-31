# Vocca: Project Context for Claude Code

This file orients a coding agent working in this repository. Read it first.

> **Status (2026-12-27).** The skeleton exists; **the product does not.**
> **`live-partials` (M1–M4) and `byok-cloud-stt` (M1–M4) landed 2026-12-27; follow-through
> 2026-12-28:** live provisional words **stream directly into the focused input field while
> recording** (synthesized keystrokes/backspaces, revised in place, final cleaned text replaces
> them, Escape/toggle-off clears) with **no bubble** (compact floating pill unchanged); Speech
> toggle default on; when the Nemotron Streaming model is installed, Parakeet v3 uses it as a
> fast preview engine while Parakeet batch supplies the final; Parakeet v3's sliding
> window is tuned (4 s chunk / 3 s left / 1 s right; measured 0.011 WER, 5.4 s first partial vs
> 14.1 s default) and **Nemotron Streaming** (560 ms) ships as an opt-in CoreML/ANE engine; the
> real M1 fixture run is recorded in `docs/planning/live-partials/streaming-engine-evaluation/verdict.md`
> — **both candidates failed D8, default stays Parakeet v3**; opt-in **Cloud transcription
> (BYOK)** supports seven curated streaming providers — Deepgram Nova-3 (default), AssemblyAI
> STT-3.7 Realtime, OpenAI gpt-live-transcribe, Google Gemini Transcribe Live 1, ElevenLabs
> Scribe v3 Live, Soniox STT RT v6, xAI Grok Voice Transcribe 2.0 — with per-provider Keychain
> keys, persistent cloud egress badge, handshake
> 401/403 detection, local fallback only before audio is sent with a visible notice, auth-vs-
> generic failure notices, and a third URLSession-naming transport file (`ARCHITECTURE.md` I2).
> **Spoken harness skills** (`harness-skill-invocation`, 2026-12-28) detect Claude Code, Codex, or
> OpenCode processes under the focused terminal/editor, read project-local and personal
> `.claude/skills`/`.agents/skills`/`.opencode/skills` (+ commands) from directory/file names and
> frontmatter only (never bodies), scan every candidate session when a terminal hosts several,
> and rewrite an explicit spoken mention in the final cleaned dictation to that harness's `/`,
> `$`, or `@` invocation with the remaining words as arguments; local, deterministic, fail-open,
> no network, Secure Input refused, dictation only. Matching tolerates ASR slips (Jaro-Winkler +
> phonetic suffix; “vocal report” → `vocca-report`, “Run the next scale…” → `/vocca-next`) and
> reads frontmatter-only trigger aliases/empty `arguments:`; unique suffix aliases from
> hyphenated ids; trailing punctuation trimmed. **Conversation UI simplified (2026-12-28):** the
> ⌥⇧Space voice loop and actions stay, the tray mode-switch rows are gone, and history/Forget live
> in Settings → General (seven tabs). **P6 own-speech-model** M0–M6 shipped 2026-12-29 (M3 SFT smoke gate, M4 dev-preview experimental tier, M5 default-off local correction capture, M6 negative proto-GRPO smoke; Parakeet default). Follow-on 2026-12-30: clean LibriSpeech SFT (2-condition + 2× no-context) promoted to the opt-in experimental tier and hosted at `haqaliz/vocca-qwen3-asr-contextual-0.6b` (held-out 300-clip WER 0.0208→0.0192, contextual 0.0206→0.0190; seed context regression recorded; no real/consented user data yet); frozen self-contained MLX bridge replaces the local Python venv sidecar. Owned technical-corpus plan + recording kit + consent-gated bundle importer added 2026-12-30 (`docs/planning/own-speech-model/data/`); 2026-12-31 founder recording imported privately (287 clips/21.7 min) and local MPS smokes reached 0.0299/0.0279 WER on an internal founder holdout but regressed LibriSpeech (0.0193→0.0250 founder-only; 0.0206 mixed) — not promoted, no GPU rental; fresh `holdout_15min.txt` ready. Test floor: **3443**. Follow-on 2026-12-29: M5 records the delivered cleaned final text, and `Tools/ModelTraining/import_correction_corpus.py` imports exported correction JSONL into private bench/SFT corpora (consent-required). Known limits: no real provider-key smoke, no built-bundle smoke (172–174),
> notarization unrun. Real Nemotron tier verified through the shipped manifest/repository
> (real download+verify+prepare+batch/stream on fixtures) and as Parakeet's fast preview
> engine (15 word-level partials, first partial ~1.2 s, Parakeet batch final WER 0.0).
> Floating windows (pill, confirmation, failsafe, onboarding) are frameless; only Settings has a
> window frame. Details in `docs/STATUS.md`. **No gate passes.**
>
> **Status history (pre-2026-12-27):**
> A Swift 6 package with **twelve library modules** — `VoccaCore`, `VoccaAudio`, `VoccaHotkey`,
> `VoccaASR`, `VoccaText`, `VoccaInject`, `VoccaSpeech`, `VoccaContext`, `VoccaActions`,
> `VoccaUI`, `VoccaUsage`, `VoccaBootstrap` — plus `VoccaNetworkProbe`, the executable that
> drives the composition inside the zero-network interposer.
> **C9 is complete** — `VoccaSpeech` is no longer a placeholder and both TTS implementations are real.
>
> **Four follow-ons shipped 2026-10-21 (issues #64–#67; PRs #80–#83), each full-suite green:**
> `reply-copy-affordance` (a one-click **Copy** in the reply bubble, writing through
> `ShippingPasteboard` without the never-key panel taking focus — `WidgetHostingView` accepts the
> first mouse; retires N1); `intent-probe-isolation` (`AppBootstrap.configure` gains a defaulted
> `intentPhraseDirectory`; the probe reads an empty temp directory and `PROBE-INTENT-DEFAULT`
> reports `store.location=temporary`); `intent-ask-display-names` (the enablement catalog's
> `ToolReference` carries a spoken display name — known presets by name, other ids in words;
> both intent wirings pass a defaulted `displayName` seam); `action-card-session-guard` (every
> `.stopped` session effect dismisses an armed confirmation card). **No gate passes** (twenty-sixth
> through twenty-ninth units ahead of the uncleared gates); zero network; dictation digests
> unchanged. Test floor: **3314**.
>
> **`phrase-authoring-ui` (P4, C13, shipped 2026-10-17):** **the action wedge becomes
> authorable** — an Actions-tab **Phrases** section (add/edit/remove/validate) is the first
> production caller of `IntentPhraseStore.save`, `keywordFallback` gains a UI toggle, and the
> audit tools render as default-off enablement rows (the **F-A** fix). Three aspects:
> `phrase-store-validation` (`save` refuses shell/duplicate/empty/long — mirroring load — via one
> `invalidRow(reason:)`; a `fileURL` accessor; `save(_:ifUnchangedFrom:)`, a read-before-write
> guard that refuses (`.fileChangedOnDisk`, writes nothing) when the file changed since the
> snapshot); `audit-enablement` (`ActionWiring.listAuditTools` returns `audit.count`/`audit.clear`
> with radii from `describe`; the **Audit tools** section, default off, **toggle-only** — no
> arm/preview, `audit.clear` is destructive — D2 copy + an explicit `audit.clear` warning);
> `phrase-authoring` (the Phrases section + editor, a validated free-text `providerID`/`toolID`
> target with `dev.vocca.shell` refused, a `keywordFallback` toggle, UI-local
> `ActionsPhraseRow`/`ActionsPhraseFile` + `AppBootstrap.phraseFile(from:)` mapping — the intent
> seam lint unmodified — and `SettingsBindings.loadPhrases`/`savePhrases`). **Limits:** the target
> is a free-text pair, not a composed picker (MCP discovery is disproportionate — a recorded
> follow-on); read-on-open (the conflict guard covers a hand-edit landed between open and save
> only); a stale target is inert, not flagged; `keywordFallback` seeds stay code-level; **no rate
> exists** and the real surface is unverified (SMOKE 170). G5 re-anchored once, deliberately
> (`88172139…` → `7cfdd821…`, seven pin sites; dictation digests `1baeb2de…`/`ce70ca10…`
> unchanged). **No gate passes** (twenty-fifth unit ahead of the uncleared gates) — this makes
> the P4→P5 gate's external-users leg *attemptable*, never clear; zero network, no audio path
> touched; the composed default still reads `agents=0 spawnsSubprocess=false` and the audit tools
> ship off; R8 mitigated in structure, not retired; the surface adds **no run affordance** (N2
> stands). Test floor: **3306**.
>
> **`agent-home-detection` (P4, C13 follow-on to `agent-presets`, shipped 2026-10-12):**
> **home-installed CLIs are detected** — the Actions-tab Coding-agents check resolves the CLIs a
> developer actually has, not only the absolute trio. `AgentCLIDetection.detect` gained an additive
> `homeDirectory: String? = nil` (`nil`/empty → byte-identical to before; one trailing `/`
> stripped); a new pinned constant `homeRelativeCandidatePaths` (`[".local/bin", ".opencode/bin",
> ".bun/bin", ".cargo/bin", ".nix-profile/bin", ".volta/bin", "bin"]`, every entry **relative** —
> no leading `/`, no `~`) is expanded against the home the composition root injects
> (`NSHomeDirectory()` at `AppBootstrap.swift` ~:2300). Resolution order, name-major, first wins:
> absolute `candidatePaths` → home-expanded dirs (only when a home is present) → the PATH's
> absolute components. The resolver stays **Foundation-free**, names no `FileManager` (string
> joining only; its own file-lint test re-asserts it, no lint row needed). The founder's real case
> (`~/.opencode/bin/opencode`) now detects. **Demand-pulled** — the founder hit it live; lifts the
> `agent-presets`/`active-project-detection` "tilde paths pending a home accessor" deferral.
> **Limits:** the home-relative list is a pinned, reviewed-edit guess (extending it is a one-line
> edit); the login-shell PATH is deliberately NOT read (needs a spawn — forbidden by the transport
> lint — or fragile rc parsing); "detected" still means only "the binary exists at that path", never
> that it runs; the row's executable path is absolute and user-editable; the real surface is
> unverified (SMOKE only). G5 re-anchored once, deliberately (`d2b8452e…` → `88172139…`, seven pin
> sites; dictation digests `1baeb2de…`/`ce70ca10…` unchanged). **No gate passes** (twenty-fourth
> unit ahead of the uncleared gates); no rate exists; zero network, no spawn; the dictation path is
> digest-untouched. SMOKE 169 written, recorded, never gated. Test floor: **3266**.
>
> **`mcp-intent-routing` (P4, C13, shipped 2026-10-12):** **the MCP action arm is real and
> voice-reachable** — a phrase naming an enabled `dev.vocca.mcp.<serverID>` tool reaches the
> sentence-bound card (the server discovered per server through a stdio **factory**,
> `MCPStdioTransportFactory` inside the already-permitted `StdioMCPTransport.swift`, so the D2
> pin stays green and the transport-permit lint stays two files), and **only a click on Confirm
> runs it once**, audited. `root.intentWiring` is `AppBootstrap.routeIntentWiring(audit:agent:mcp:)`
> (`IntentWiring.swift`): a `dev.vocca.mcp.*` call → the matching server's `MCPServerWiring` (read
> lazily from `root.mcpWiring`), `vocca.agent` → the agent wiring, everything else → the audit
> wiring. Guards: `MCPProvider` serves a tool only under its own providerID (a foreign call fails
> closed, zero `tools/call` frames); `CompositeIntentResolver` gained `excludedProviderIDPrefixes`
> (default empty) and the composed default passes the MCP prefix, so the keyword fallback never
> selects an MCP tool. The per-server providerID is `dev.vocca.mcp.<serverID>` (suffix =
> `MCPServerConfiguration.id`), so enablement rows never collide; discovery is lazy and cached
> (at most one launch per server per process, failing closed). **Limits:** MCP phrases are
> hand-edited JSON and enablement is the Actions tab (opt-in, default off); a voice MCP call
> carries **no arguments** (`$N` deferred); shell and MCP are both excluded from the composite
> fallback; an enabled MCP child's egress is never provable (D2 — the default cannot spawn, zero
> servers); N2 stands (click-only, no spoken confirm, no session guard); R8 mitigated in
> structure, not retired; the real surface and a real MCP server run are unverified (SMOKE only).
> G5 re-anchored once, deliberately (`820ffdb2…` → `d2b8452e…`, seven pin sites; dictation
> digests unchanged). **No gate passes** (twenty-third unit ahead of the uncleared gates); no
> rate exists; the default is unchanged (`servers=0 spawnsSubprocess=false`, echo). SMOKE 168
> written, recorded, never gated. Test floor: **3259**.
>
> **`turn-history` (P3, shipped 2026-10-11):** the bounded recent-turns window is real —
> `VoccaConversation` (the package's 13th library module, the `ConversationRecording` seam's
> adapter in `VoccaCore/Conversation/`): `conversation.json`, 50 turns / 2000 characters,
> oldest-first eviction, clear deletes the file; the converse driver records at the reply-commit
> point, barge-in marks the interrupted turn; the eighth Settings tab ("Conversation", newest
> first, the confirmed Forget) and the menu bar's one-action "Forget conversation" row; the F1
> fix pinned — `onMenuBarConditionsChanged` now forwards `isContextReading` (the C12 kill row
> could not render at runtime before). G5 re-anchored once, deliberately (`8110b86e…` →
> `820ffdb2…`, seven pin sites; dictation digests unchanged). **No gate passes** (twenty-second
> unit ahead of the uncleared gates); no rate exists; the real surface unverified (SMOKE 167
> written, recorded, never gated). Test floor: **3235**.
>
> **`intent-provider-routing` (C13, shipped 2026-10-10):** **the intent leg routes by
> providerID** — a phrase naming an enabled `vocca.agent` row reaches the agent's
> outward-facing card (the argv-derived sentence, the full utterance as `<task>`, the row's
> directory or else the focused app's) and **only a click on Confirm runs it**. `root.intentWiring` is
> `AppBootstrap.routeIntentWiring(audit:agent:)` (`IntentWiring.swift`): `vocca.agent` → the
> agent intent wiring (over `agentWiring.executor`, read lazily from `root.agentIntentWiring`,
> stored by the agent launch task), every other providerID → the audit wiring. Guards:
> `AuditActionProvider` serves a tool only under its own providerID (a foreign `audit.clear`
> deletes nothing); the intent leg's agent lookup needs `providerID` AND `toolID` (so non-agent
> voice actions no longer read the focused app's cwd). The card's Confirm/Decline already
> routed by providerID — now pinned. **Limits:** shell and MCP are **not** voice-routed; an
> agent phrase spoken before the agent launch task lands gets the audit side's audited
> "Something went wrong."; N2 unchanged (click-only, no spoken confirm, no session guard); an
> enabled agent's egress is never provable (D2); the real agent run and the card layout are
> unverified; `CodingAgentProvider` does not check providerID (safe: only `vocca.agent` reaches its executor). **The first shipped speech → child path** — R8 mitigated in structure, **not
> retired**. G5 re-anchored once, deliberately (`bfeed81f…` → `8110b86e…`, seven pin sites;
> dictation digests unchanged). **No gate passes** (twenty-first unit ahead of the uncleared
> gates); no rate exists; the default is unchanged (`agents=0 spawnsSubprocess=false`, echo).
> SMOKE 158/162/166 runnable — recorded, never gated. Test floor: **3161**.
>
> **`converse-intent-wiring` (C13, shipped 2026-10-08):** **the shipped voice leg is wired.**
> `configure` passes `intentProvider`/`intentActionHandler` — built by
> `AppBootstrap.composeConverseIntentClosures(root:)` (`ConverseWiring.swift`), lazy closures
> reading `root.intentWiring` per turn through the weak rootBox — to `composeConverseWiring`.
> In the real app a phrase on an enabled tool reaches the shared executor: read-only runs,
> audited, "Done."; outward-facing shows the card and the reply is the fixed line **"Confirm on
> screen."** (spoken only for a `nil` while a card is showing — never in place of an ack or the
> failure copy); no phrase file / no enabled tool → the echo, byte-identical (asserted through
> the real driver). **Known limits:** an agent phrase failed closed on the audit provider and
> `AuditActionProvider` ignored `providerID` **[resolved 2026-10-10 by intent-provider-routing:
> the intent leg routes by providerID; see that unit]**. The line can name a
> card that belongs to another action (click-only, the card's sentence honest); no spoken
> confirm, no session guard (a card outlives the session); the card + bubble layout is
> unverified; phrases and audit enablement are hand-edits (founder-only). R8 in a real voice
> path for the first time — mitigated in structure, not retired. **G5 re-anchored once,
> deliberately** (`a0dae00bf6…` → `bfeed81f8c…`, seven pin sites; dictation digests
> `1baeb2de…`/`ce70ca10…` unchanged); PROBE-CONVERSE unchanged. **No gate passes** (twentieth
> unit ahead of the uncleared gates); no success rate exists; the composed default still reads
> `agents=0 spawnsSubprocess=false`. SMOKE 154-156/165 runnable now, 158/162 known-failing
> [resolved 2026-10-10 by intent-provider-routing: runnable], SMOKE 166 (the real-app voice round trip) **written and runnable** — recorded, never gated.
> Test floor: **3137**.
>
> **`composite-intent-resolver` (C13 slice 13, shipped 2026-10-04):** the
> phrase-then-keyword composite ships **opt-in** — `CompositeIntentResolver`
> (`VoccaCore/Intent/`: phrase first, `KeywordIntentResolver` on the phrase leg's `.none`, the
> **shell and coding-agent** providers removed from the fallback's catalog **and** discarded
> from its result — a deliberate choice; a phrase row may still name an agent) behind the
> **`keywordFallback`** switch, an additive field of `intent-phrases.json` (absent → off, the
> F1 no-coercion rule, read per turn; **hand-edited — no settings UI**, the named deferral).
> `AppBootstrap.composeIntentResolver(file:)`: off → the bare `PhraseIntentResolver`, so **the
> shipped default is unchanged** (PROBE-INTENT-DEFAULT as before; the new
> PROBE-INTENT-COMPOSITE + its `-UNFILTERED` counterfactual drive the switch-on chain).
> The voice leg was unwired when this shipped (resolved by `converse-intent-wiring`, above). F-C fixed (`jsonEscaped` emits
> `\u00XX`). Recorded, not fixed: D1 (a read-only keyword hit carries no distinct audit
> marker), the spoken ask names raw `provider/tool` IDs, the fallback's `.ask` is guarded by
> the catalog filter alone, provider-ID matching is case-sensitive (a hand-edited
> `DEV.VOCCA.SHELL` row fails as an unknown tool at the executor; no child can result), and
> PROBE-INTENT-DEFAULT reads the real phrase file — switching it on on a dev machine turns
> that line red (the fix, a directory seam in `configure`, re-anchors G5 again). **G5
> re-anchored twice, deliberately** (`bc2ce1fdf2…` → `d46fd9284f…` → `a0dae00bf6…`, the
> second for the agent exclusion; seven pin sites; dictation digests `1baeb2de…`/`ce70ca10…`
> unchanged). **No gate passes** (nineteenth unit ahead of the uncleared gates); no
> resolution rate exists; the composed default still reads `agents=0
> spawnsSubprocess=false`. SMOKE 165 is **written and runnable** — recorded, never gated.
> Test floor: **3117**.
>
> **`reply-text-rendering` (C13 slice, shipped 2026-10-03):** the CONVERSING surface stops
> being audio-only — **the spoken reply renders verbatim in a bubble beneath the pill**. The
> carrier: `ConverseLoopDriver.converseReplySink` (additive, `@Sendable (String?) -> Void`,
> default no-op; the text at `.speakReply` before audio — the ask's question and the action
> handler's reply through the same one point; `nil` on listening/idle and on barge-in; **no
> clear on a render failure** — the text stays, the `ReplyClearSuppressionBox` withholds
> exactly that transition). The state: `WidgetReducerState.replyText`, the **eighth**
> `WidgetAction` case `.replyPresented(String?)`, the cap
> `WidgetTiming.maxReplyCharacters = 2000` (truncation in the reducer's one place; the view
> scrolls, 48-160 pt), and the amended invariant — **"the phase plus the bounded reply
> text"**. The view: `WidgetCopy`'s `shouldShowReplyBubble`/`replyBubbleLabel`, the pill plus
> the conditional bubble (card chrome, selectable, the measured 420 pt max width); the five
> cues and the never-a-target render untouched. The wiring: `AppBootstrap` folds the sink
> into `presentReply(_:)` through the weak rootBox on the main actor. **The reply seam's last
> piece ships** — the real spoken answer to an agent run; **the remaining C13 machinery is
> now** [since shipped: the composite resolver by `composite-intent-resolver`, the voice leg
> by `converse-intent-wiring`] the phrase-then-keyword composite resolver, the audit-tools arm section, the
> intent-seam shell leg and the §8 trust deferrals (`$N` parameter slots too); the
> turn-history deliverable stays a separate unclaimed P3 item. **G5 re-anchored once,
> deliberately** (`4e50ab8dde…` → `bc2ce1fdf2…`, six pin sites + the new invariant suite +
> the floor script comment; dictation digests `1baeb2de…`/`ce70ca10…` unchanged). **No gate
> passes** (eighteenth unit ahead of the uncleared gates); the composed default still reads
> `agents=0 spawnsSubprocess=false`. SMOKE 164 is **written and runnable** — recorded, never
> gated. Test floor: **3083**.
>
> **`agent-auth-baseline` (C13 follow-on, shipped 2026-10-03):** the N2 scrub refined
> deliberately — **both agent auth modes work** (the key row AND the CLI's own
> subscription login). `ShellExecutor.Configuration.baselineEnvironment` (default
> `[:]` — byte-identical when not wired, a real run with no baseline still shows the
> caller's `PATH`/`HOME` absent); the merge rule `baseline ∪ configured`, **configured
> wins even when explicitly empty** (`"HOME": ""` beats a real baseline HOME — the
> intent edge, pinned); the **N2 rewrite** — the old "never the caller's environment"
> scrub wording retired for "never beyond the declared baseline and the row's own
> entries". Both providers (`CodingAgentProvider`/`ShellProvider`) gained the additive
> `baselineEnvironment` init parameter (default `[:]`); the **shell consequence
> named** — shell rows declare no environment of their own, so a wired baseline is the
> whole of what a shell child receives. `AppBootstrap` wires **`["HOME":
> NSHomeDirectory()]` at exactly two sites** (the shell and agent provider
> constructions; the `load` factories take no baseline, so each provider is
> constructed through the init — the real engine, the shipped clock and sleeper; the
> composition root may name Foundation, VoccaActions never computes home).
> `KnownAgentPresets.authHint` — **eight pinned hints**
> (claude/codex/gemini/opencode/aider/cursor/q/crush: the key spelling and/or the
> subscription login the CLI's own docs name), rendered under the editor's Environment
> field; the **D2 line** on the surface — "the baseline hands the agent your home
> directory; configure only agents you trust". The probe keeps the default `[:]`
> baseline (recorded in the drive headers — the seeded child `/bin/echo` needs no
> HOME; the day it reads HOME, the drive wires a temp HOME explicitly, default facts
> unchanged). **G5 re-anchored once, deliberately** (`641b6445…` → `4e50ab8dde…`,
> computed with `shasum -a 256` on 2026-10-03, never edited-to-match; **five pin
> sites** — `TurnTakingComposedAcceptanceTests`, `AgentPresetsInvariantTests`,
> `SpokenTaskInvariantTests`, `ActiveProjectInvariantTests`, `WiringBaselineTests`;
> dictation digests `1baeb2de…`/`ce70ca10…` unchanged). **No gate passes** (seventeenth
> unit ahead of the uncleared gates); the composed default still reads `agents=0
> spawnsSubprocess=false`; the lints untouched (a Configuration field, init
> parameters, catalog copy — a field is not a file). SMOKE 163 is **written and
> runnable** — recorded, never gated. Test floor: **3052**.
>
> **`spoken-task-seeding` (C13 slice 12, shipped 2026-10-01):** the N1 retirement —
> **phrases arm rows AND the full spoken utterance fills the argv's `<task>` slot**:
> one row, any task, per conversation [not in the shipped app — see converse-intent-wiring: an agent phrase fails closed, nothing spawns; needs the provider-routing follow-up] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it]. `ActionInvocation.taskText` (additive, default
> nil, Foundation-free, **never `arguments`** — the gap-1 pin intact);
> `CodingAgentSentences.substitutedArguments` — **every** placeholder occurrence
> replaced (the adjacent-pair pin; `omittingEmptySubsequences: false` is the
> load-bearing half) — plus `argumentsContainPlaceholder` (public — one rule judged in
> one place); the three loud refusals `agent.taskHasNowhereToGo`/`agent.taskTextMissing`/
> `agent.taskTextTooLarge` (describe at `outwardFacing`, invoke `.failed`, engine count
> 0; the `maximumArgumentsUTF8Bytes` bound — 4096 — refused, never truncated); the
> driver's `intentActionHandler` widened to `(ActionInvocation, String) async -> String?`
> (the labeled spelling is not expressible in Swift function types — recorded deviation;
> the default `{ _, _ in nil }`; the call site passes the cleaned utterance); the
> intent-leg enrichment with **the full utterance** — the audit records exactly what was
> said; the **pre-card refusal** (a placeholder row without an utterance → declined,
> recorded, never a card); `WidgetConfirmationSignal.taskText` (additive); the
> surface-arm refusal copy — "Arm refused: the arguments still contain <task>. A
> placeholder row cannot run from the tab — its task is filled by your spoken words in
> conversation." — the editor's `<task>`-Save refusal stays, the file may carry
> placeholder rows hand-edited. **N1 retired:** the "phrases arm rows, never task text"
> phrasing of `coding-agent-handoff`/`agent-presets` is gone, replaced by the retirement
> above — the voice leg is the only path that fills a placeholder row [not in the shipped app — see converse-intent-wiring: an agent phrase fails closed, nothing spawns; needs the provider-routing follow-up] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it]. G5 **not**
> re-anchored — `AppBootstrap` never shifted, the digest stays `641b6445…` (dictation
> digests unchanged). **No gate passes** (sixteenth unit ahead of the uncleared gates);
> the composed default still reads `agents=0 spawnsSubprocess=false`; lints untouched (a
> field is not a file). SMOKE 162 is **written and runnable** — recorded, never gated.
> Test floor: **3023**.
>
> **`active-project-detection` (C13 slice 11 + the C12 metadata extension, shipped
> 2026-10-01):** the "voice → my current project" promise stops being hand-operated —
> the focused app's working directory becomes the agent row's project at arm time.
> `WorkingDirectoryRead` (`VoccaContext/Accessibility/`, its own seam file over an
> injected libproc closure — the `AgentCLIDetection` shape): `resolve(pid:libprocRead:)`
> + `libprocCwd` (one `proc_pidinfo(PROC_PIDVNODEPATHINFO)` call; the C string is
> `pvi_cdir.vip_path`, never `vi_cwd`; every failure → `nil`); `AccessibilityContext`
> gains the `focusedProcessIdentifier` witness and `workingDirectory()` with the
> additive defaulted `workingDirectoryRead` parameter (Secure Input refused first). The
> metadata lane is **D1**: no consent, never in `ContextSnapshot`, never in the BYOK
> payload. The carrier: `ActionInvocation.resolvedDirectory` +
> `WidgetConfirmationSignal.resolvedDirectory` (additive), the nil-tolerant sentence (no
> directory → no `in` clause), and the provider's
> `invocation.resolvedDirectory ?? agent.projectDirectory` rule in both halves —
> describe's clause and invoke's `currentDirectoryURL`, the child starts where the
> sentence says. `composeCodingAgentWiring`/`composeIntentWiring` gained the arm-time
> `activeProjectDirectory` closure (nil-shaped default): an empty row resolves **exactly
> once** at arm (D2 — explicit wins, never for a row that names its own directory), the
> card carries it, confirm/decline rebuild from `signal.resolvedDirectory` — one
> resolution, four identical renders; **the voice leg ships (S2)** [not in the shipped app — the shipped intent wiring runs over the audit provider, so an agent phrase is not voice-reachable until the intent executor routes by provider id; see converse-intent-wiring] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it]; the editor caption
> "leave empty to detect the focused app's project". G5 re-anchored once, deliberately
> (`c7d6767c…` → `641b6445…`, dictation digests unchanged; three pin sites carry the
> literal). **No gate passes** (fifteenth unit ahead of the uncleared gates); the
> composed default still reads `agents=0 spawnsSubprocess=false`. SMOKE 161 is
> **written and runnable** — recorded, never gated. Test floor: **2991**.
>
> **`agent-presets` (C13 slice 10, shipped 2026-10-01):** the authoring surface — **a row
> is now authored in-app, never by hand** — the first slice that makes the agent arm
> reachable without touching a file. `KnownAgentPresets` ships **eight pinned presets**
> (claude/codex/gemini/opencode/aider/cursor/q/crush with their non-interactive argv
> templates and the **`taskPlaceholder`** constant — a string the editor pre-fills and
> the user may edit, **never substituted** (N1 stays deferred); the eighth, crush,
> reviewed in during planning); `AgentCLIDetection` resolves **Detected / not detected**
> facts on section open (Q3) over the injected `ActionConfigFileSystem.fileExists` seam —
> no new FileManager-naming file — against the **MVP candidate paths**
> (`/opt/homebrew/bin`, `/usr/local/bin`, `/usr/local/sbin`; the `~` directories are kept
> out — the seam has no home accessor, recorded) **and the app's own PATH** (absolute
> components only; the PATH leg shipped), the honest fact on the surface: "detected" =
> the binary exists at that path, never that it runs; the **row editor** (Q2: a preset
> pick pre-fills every field), validation before save with the **duplicate-id refusal**
> and the **`<task>`-placeholder Save refusal** (loud, at Save, never at confirm),
> **edit/remove shipped** (S1) with the enablement cascade, the in-memory remembered
> project directory (S2; persistence deferred), and the module-boundary deviation
> recorded: `VoccaUI` cannot name `VoccaActions` types, so `AppBootstrap.agentFile(from:)`
> maps the tab's `ActionsAgentFile` at the root (the `ActionsConfigDraft` precedent). G5
> re-anchored once, deliberately (`092d8ba6…` → `c7d6767c…`, dictation digests unchanged).
> **No gate passes** (fourteenth unit ahead of the uncleared gates); the composed default
> still reads `agents=0 spawnsSubprocess=false` (PROBE-CODING-AGENT post-condition
> unchanged), the lints untouched (transport two files, FileManager eight seams). SMOKE
> 160 is **written and runnable** — recorded, never gated. Test floor: **2956**.
>
> **`coding-agent-handoff` (C13 slice 9, shipped 2026-10-01):** the P4 table's last row —
> voice → a one-shot coding-agent run [not in the shipped app — see converse-intent-wiring: an agent phrase fails closed, nothing spawns; needs the provider-routing follow-up] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it] with the active project as context, composed onto the
> proven spine. `CodingAgentRegistry` persists **`coding-agents.json`** (definitions only,
> tolerant, caps refuse never clamp, **no `readOnly`** — an agent is never read-only,
> `outwardFacing` for every row by construction; `timeoutSeconds` default 30 / cap 600;
> the **`environment`** field — key material lives in the file, what reaches the child is
> exactly what the file says); the agent child is the **reviewed `ShellExecutor`** — no new
> engine, so **the transport-permit lint stays at exactly two files** (correcting the PRD's
> R8 phrasing); `CodingAgentProvider` (`vocca.agent`, the fifth real `ActionProvider`)
> with the **argv-derived sentence** (describe and invoke share one render), the
> **arguments-refusal pin** (an agent row declares no parameters — `{{utterance}}`/`$N`
> deferred with their blocker — so any supplied arguments are refused,
> `agent.unexpectedArguments`), and the **gap-3 stale-row reconcile** (per-call registry
> read, never pruned); the additive `composeCodingAgentWiring` (the Actions-tab **Coding
> agents** section with the D2 copy — "an enabled agent's egress is never provable" —
> policy floor `.none`, in-flight refusal, the sentence-bound card with the mismatch
> re-prompt, `spawnsSubprocess=false` declared for the composed default) and the root
> slots; **voice-reachable** [not in the shipped app — see converse-intent-wiring: an agent phrase fails closed, nothing spawns; needs the provider-routing follow-up] [resolved 2026-10-10 by intent-provider-routing: the intent leg routes by providerID — a phrase naming an enabled agent row reaches the agent's card, and only Confirm runs it] — a phrase row naming `vocca.agent` resolves once the
> tool is enabled (the store refuses only `dev.vocca.shell`; phrases arm rows, never task
> text). `PROBE-CODING-AGENT` runs inside the zero-network interposer (`agents=0
> spawnsSubprocess=false seeded=1 card=yes invoked=1 decisions=refused,confirmed,dryRun
> ordinals=1-3 binding=matched`). **The "session" word is retired:** one-shot runs ship;
> interactive sessions are deferred with the blocker named (persistent-child/PTY machinery
> is unbuilt and does not fit the one-shot tool-call shape). G5 re-anchored once,
> deliberately (`eba72eaf…` → `092d8ba6…`, dictation digests unchanged). **No gate passes**
> (thirteenth unit ahead of the uncleared gates); the mayEgress question resolved as "copy
> is enough" (no declared egress field — the D2 copy carries the limit); R8 mitigated not
> retired; no agent-success rate exists until a real run. SMOKE 157-159 are **written and
> runnable** — recorded, never gated. Test floor: **2916**.
>
> **`phrase-intent-resolver` (C13 slice 8, shipped 2026-09-25):** the intent layer's S1 —
> **`PhraseIntentResolver`**, the second *real* `IntentResolver` (exact match under one public
> normalization, catalog-gated, no arguments, **never asks** — brittleness fails to nothing,
> never to a wrong tool), over **`intent-phrases.json`** (`IntentPhraseStore`: shape-only,
> tolerant, caps refuse never clamp, the F1 no-coercion rule, and **a `dev.vocca.shell` row is
> refused at load**). `composeIntentWiring` gained a per-turn `resolverProvider` (read each
> turn, never at composition; an edit needs no relaunch). **The N1 flip, made deliberately:**
> the composed default is now a `PhraseIntentResolver` over the user's file, so **the shipped
> configuration can voice-act** [corrected 2026-10-04: the leg is not wired into the shipped converse path — see composite-intent-resolver] [resolved 2026-10-08 by converse-intent-wiring: the leg is wired; phrase rows over the audit tools act by voice, a phrase naming a coding agent does not yet] after a two-step opt-in (a phrase **and** an enabled tool); with
> no file it resolves nothing, as Null did. The safety rows hold over a phrase hit — a
> destructive call refused by attempting it, a shell phrase `.none` even with the command
> enabled, the §8 floor enumerated in `EscapeValveTests`. `PROBE-INTENT-DEFAULT` reads
> `resolver=PhraseIntentResolver … intentShellRows=0`; `PROBE-INTENT-PHRASE` (`phrases=1
> resolved=1 card=yes invoked=1 shellRefused=1`) runs inside the zero-network interposer. G5
> re-anchored once, deliberately (`e9aa45bb…` → `eba72eaf…`, dictation digests unchanged). The
> D3-shaped caveat is retired — **two real classifiers, not composed together**. Findings: the
> audit tools have **no Actions-tab row** (enablement is a hand-edit — F-A), SMOKE 148's gesture
> was corrected for it (F-B), and `KeywordIntentResolver.jsonEscaped` emits invalid JSON for
> control characters (F-C, recorded not fixed). **No gate passes** (twelfth unit ahead of the
> uncleared gates); R8 mitigated not retired; no resolution rate exists. SMOKE 154-156 are
> **written and runnable** — recorded, never gated. Test floor: **2859**.
>
> **`shell-provider` (C13 slice 7, shipped 2026-09-22):** the roadmap's highest blast
> radius — the first provider whose radius is unboundedly destructive — composed onto the
> proven spine, with the D2 answer narrowing again in writing. `ShellCommandRegistry`
> persists **`shell-commands.json`** (shape-only, tolerant decode, caps refuse never clamp,
> **`readOnly` absent → destructive by default**, the F1-lesson test: Swift's `JSONDecoder`
> refuses `1` for `Bool`); `ShellExecutor` runs the **fixed argv** (never `/bin/sh -c`) over
> an injected clock with a counted wait, terminate→poll→SIGKILL→poll reaping, never
> `waitUntilExit` (the recorded deadlock), the no-orphan acceptance asserted `ESRCH` on a
> real child; `ShellProvider` (`dev.vocca.shell`) with the **argv-derived sentence**
> (founder decision — a planted argv appears verbatim, a clause cannot hide it; describe
> and invoke share one render so sentence and argv cannot drift), the C13 acceptance at the
> gate level — a destructive invocation without approval is refused **by attempting the
> call**, the engine provably never reached. The shell arm leg renders the registry's
> commands as the existing tool rows (enablement from the shared store, default off, the D2
> copy on the surface), with the step-1 finding recorded: **the arm surface is not generic**
> — tool rows exist only from `discoverySucceeded`, so the section builds its own. The
> transport-permit lint widened from exactly one file to exactly two, and **the claim
> narrows in writing — the default configuration cannot create a shell child** (a shell
> child is even less observable than an MCP child; an *enabled* command's egress is never
> provable). `PROBE-SHELL` drives the composed default (`commands=0 spawnsSubprocess=false`)
> inside the zero-network interposer with its guard-the-guard pair; PROBE-INTENT-DEFAULT
> gained `intentShellRows=0` — shell is **arm-surface-only**, the voice leg cannot resolve
> to a shell command this slice. G5 re-anchored once, deliberately (`ecfcdb4b…` →
> `e9aa45bb…`, dictation digests unchanged). **No gate passes** (eleventh unit ahead of the
> uncleared gates); R8 amplified and mitigated, not retired — N2 stated (an approval asserts
> a human said yes, cannot verify it); the classifier's accuracy unmeasured (unchanged).
> SMOKE 151-153 are **written and runnable** — recorded, never gated, executed by nothing in
> CI. Test floor: **2825**.
> **`intent-layer` (C13 slice 6, shipped 2026-09-22):** the voice leg of the action surface —
> the piece that joins the converse pipeline to the action machinery, with the §8 escape-valve
> decision made and pinned. The seam is **`VoccaCore/Intent/`** (Foundation-free, no new
> module): `IntentResolution` (`.toolCall`/`.ask`/`.none`), the synchronous `IntentResolver`
> over a caller-supplied catalog (the enablement, never-read at the intent level — R3/M7),
> `ToolReference`, **`KeywordIntentResolver`** (token-scored over a seeded synonym table, the
> not-confident threshold 0.75 → the spoken ask names the resolver's own top ≤3 candidates,
> nothing executes), and **`NullIntentResolver`** — the composed default, the D2-analogue
> unwired posture. The `ConverseLoopDriver` is widened to fourteen parameters (compile pin
> widened deliberately): the `intentProvider`/`intentActionHandler` lazy closures wire the
> intent step between clean and the reply — `.ask` spoken only, bounded re-ask = 2 then echo,
> `.toolCall` through the **shared** executor with `approval: .withheld` → the existing card
> re-rendered after the record with a fresh generation token → confirm/decline closures; the
> card-up guard, every decision recorded, `auditRecorded == false` answers with the failure
> copy never a success ack, acks derived from the decision (provisional copy). **The §8 floor
> ships pinned**: `EscapeValveTests` names `BlastRadius.requiresConfirmation` — an outward-
> facing tool always confirms under every approval/policy/mode shape; time-boxed and decaying
> per-tool trust are decided-and-deferred with their blockers (persisted trust state, changed
> approval semantics, M4a). `PROBE-INTENT` (voice round trip: `resolved=1 card=yes invoked=1
> decisions=refused,confirmed binding=matched`) and `PROBE-INTENT-DEFAULT`
> (`resolver=NullIntentResolver resolves=1 intentResolved=0 spawnsSubprocess=false`) drive the
> composed wiring inside the zero-network interposer with their guard-the-guard pair; the G5
> pin re-anchored once, deliberately (`aa12c723…` → `ecfcdb4b…`, dictation digests unchanged).
> **No gate passes** (tenth unit ahead of the uncleared gates under the recorded posture); R8
> mitigated, not retired — the N2 limit stated (an approval asserts a human said yes, cannot
> verify it), the classifier's accuracy unmeasurable in CI (SMOKE 150 records utterance counts,
> never a rate), the D3-shaped seam claim stated honestly (keyword + null default: one real
> classifier plus a default; S1 `PhraseIntentResolver` is the retirement path), the seeds are
> code-level (a retune is a reviewed edit until S1), the two-mint observation recorded
> (harmless — pairwise comparisons within a mint, the sentence binding is the backstop), the
> D2 sequencing recorded (the G5 re-anchor landed in the probe REFACTOR commit; the GREEN phase
> ran with the one anticipated pin failure). SMOKE 148-150 are **written and runnable** —
> recorded, never gated, executed by nothing in CI. Test floor: **2761**.
> **`action-surface-wiring` (C13 slice 5, shipped 2026-09-21):** the Actions surface — the
> first human-in-the-loop safety surface — is real and composed. The sentence binding
> (`ActionGate.submit`'s additive `approvedSentence`): a grant is refused by attempting the
> call if the sentence differs from what the card showed (`gate.approvedSentenceMismatch`).
> `ActionConfigStore` persists **`action-config.json`** (servers + enablement rows,
> byte-pinned, tolerant decode, absent is off, no arguments ever). `ActionExecutor` is the
> one caller of the gate in the shipped configuration, recording **every** decision
> (`autoRanReadOnly`/`confirmed`/`refused`/`dryRun`) with `auditRecorded` honesty. The
> widget confirmation card is a reducer row (generation-tokened, survives every adoption
> and timer, no "don't ask again" state anywhere — M4a); the Actions tab
> (`SettingsTab.actions`, enablement default off) carries the D2 copy exact-in-spirit —
> *"Configuring a server is trust extended to its author, not a guarantee we can make."*
> The `AppBootstrap` composition (`ActionWiring.swift`, additive, probe-safe) supplies the
> policy floor **`.none`, recorded as a decision** (F1/F2 already confirm absent claims; a
> stricter floor breaks M3), the in-flight arm refusal, the re-render-after-record card
> (measured on the real `AuditActionProvider` — a card one entry behind the record would
> mismatch forever), the mismatch re-prompt, and discovery answered by a bounded
> `discovery.unwired` refusal — no transport is wired, so the default configuration cannot
> create a child and no surface action can either. `PROBE-ACTION-SURFACE` drives the
> composed default (`servers=0`, `spawnsSubprocess=false`) inside the zero-network
> interposer; the G5 pin was deliberately re-anchored once (`464b0d5a…` → `aa12c723…`,
> dictation digests unchanged). **No gate passes** (ninth unit ahead of the uncleared
> gates); N2's limit is stated on the surface's own record — the binding narrows what an
> approval can be replayed against, the seeing is asserted by the UI layer; R8 mitigated,
> not retired; the rendered card is executed by nothing in CI. SMOKE 144-147 are **written
> and runnable** — recorded, never gated. Test floor: **2710**.
>
> **`stdio-transport` (C13 slice 4, shipped 2026-09-21):** `StdioMCPTransport` ships as the
> second `MCPTransport` implementation — **guardrail 7 met for that seam** — and with it **the
> answer to D2**, which the transport lint had demanded since slice 1. The answer is a *narrowed
> claim*, not a better mechanism: the child is **not observable** and no mitigation makes an
> arbitrary child observable, so — following the BYOK precedent of being *unreachable* rather
> than *excepted* — **no server is configured out of the box and the default configuration
> cannot create a child**. `spawnsSubprocess` is a declared value (the analogue of
> `requiresNetwork`). **The promise narrowed in writing:** the default configuration makes zero
> network calls **and spawns no child process**, and `README.md` now states the limit for users —
> Vocca's check watches its own process and **cannot see inside a program Vocca starts on your
> behalf**, so configuring an MCP server is trust extended to that server's author. The lint's
> permitted set went from empty to **exactly one** file, and its leg (b) stopped being vacuous
> for the first time. Four of seven acceptances concern a hostile child: typed failure on
> mid-exchange exit, a bounded injected-clock timeout with a wait-count so a spin loop cannot
> pass, a bounded flood, and **no orphan** — asserted `kill(pid, 0) == -1 && errno == ESRCH`,
> ESRCH specifically because a **zombie answers `kill(pid, 0)` successfully**. Two defects the
> acceptances found: `Process.waitUntilExit()` **deadlocks** here and hung the suite, and the
> frame cap missed a complete oversize frame. **No gate passes** (eighth unit ahead of the
> uncleared gates); nothing is wired, so nothing spawns in a shipped configuration; G5 not
> re-anchored; no SMOKE rows. Test floor: **2629**.
>
> **`mcp-protocol` (C13 slice 3, shipped 2026-09-20):** the MCP protocol layer ships with **no
> transport that touches the OS** — the Q3 decision, and the same shape as slice 1. `MCPTransport`
> (send/receive frames, never a pipe: no file descriptors, no PIDs, no endpoints),
> `InMemoryMCPTransport`, JSON-RPC framing with bounded id correlation, `MCPSession`, and
> `MCPProvider` behind the (now async) `ActionProvider`. **Nothing spawns, connects or dials**;
> `PROBE-MCP` drives the protocol layer inside the interposer. `ActionInvocation` gained
> `arguments` (JSON text, bounded 4096 bytes, refused rather than truncated — truncated arguments
> are a different action); `VoccaCore` cannot parse JSON, so the type **admits it cannot validate
> its own contents** rather than implying a guarantee. Two fail-safe defaults are pinned: a tool
> with **no `readOnlyHint` is not read-only** (absent means unsafe), and a session that failed
> `initialize` is unusable. **F1 — a safety-gate bypass by parser detail:** `JSONSerialization`
> collapses booleans and numbers into `NSNumber` and `as? Bool` accepts `1`, so
> `"readOnlyHint": 1` would have read as *claiming* read-only — the fail-safe defeated by a type
> confusion beneath a check that looked correct; `CFBooleanGetTypeID()` undoes it in one place.
> **F2 — a fail-open default, exposed by the lying-server test's own counterfactual:**
> `ActionGate.submit`'s `policy` defaulted to `.none`, the only one of its four defaults that
> *granted* rather than withheld, leaving slice 1's escalate-only rule inert unless a caller
> remembered a floor. The default is removed; 42 call sites now say `.none` explicitly, behaviour
> byte-identical. `mode: .live` was examined and left — the test is not "has a default" but
> **"does the default grant anything the caller did not ask for"**. A claim also got sharpened:
> **the raw argument blob is never persisted; the approved sentence is** — what reaches disk is
> what a human was shown, not what a server supplied. **No gate passes** (seventh unit ahead of
> the uncleared gates); **`MCPTransport` has one implementation, so guardrail 7 is unmet for that
> seam**; **D2 is unchanged** — `PROBE-MCP` proves nothing about a future stdio transport; nothing
> is wired, G5 not re-anchored, no SMOKE rows. Test floor: **2617**.
>
> **`local-data-provider` (C13 slice 2, shipped 2026-09-19):** the second real `ActionProvider`
> ships and **guardrail 7 is met** — but the finding is worth more than the provider. Attempting
> it revealed the shipped seam **could not accommodate it**: `describe`/`invoke` were synchronous,
> the audit store is an **actor**, and a `nonisolated` synchronous witness cannot await an actor.
> C12's `AccessibilityContext` satisfies a synchronous witness only because AX is a synchronous C
> API; for file I/O, MCP over stdio or a subprocess it will not be. **Guardrail 7 found this on
> its first real exercise — which is exactly what "a seam with one implementation is an assertion"
> is for** — and at the cheapest moment: two call sites, no wiring, no surface. So the seam is now
> `describe(_:) async -> ActionSummary` / `invoke(_:confirmation:) async -> ActionOutcome`;
> **`async`, never `async throws`**, so failure stays a returned value and an omitted `catch`
> still cannot drop an audit record (now pinned by unapplied references, so adding `throws` breaks
> the file). Both operations are async for C13's own reason, not MCP's: the confirmation must say
> *"Permanently delete 12 entries from the action audit log. This cannot be undone."*, and that
> count requires a read. **`AuditActionProvider`** (`VoccaActions/Providers/`) is an actor over the
> real store — `audit.count` read-only, `audit.clear` destructive — and is genuinely real: real
> temp directories, counts read from disk, `clear()` removing real files, dry-run asserted by
> comparing raw file **bytes**. **Clearing the audit log is itself auditable, and the record is
> written *after* the clear**, so the log is never empty afterwards; a counterfactual test pins the
> wrong ordering. Two honest limits recorded about the lints: Family A grows **five rows per real
> provider** (the seam's signatures force it), and the lint **under-reports** — leading-dot
> literals mean `AuditActionProvider` uses blast radii while naming none, so *"no row, therefore no
> use" is unsound for every text-scan lint in this repository*. **No gate passes** (sixth unit
> ahead of the uncleared gates); R8 is still mitigated in structure, never measured — nothing is
> wired, so nothing executes in a shipped configuration; **D2 stands untouched** (no transport was
> added). G5 not re-anchored. No SMOKE rows. Test floor: **2561**.
>
> **`action-safety-spine` (C13 slice 1, shipped 2026-09-19):** the safety spine of Actions/MCP
> ships as **machinery only** — the gate exists before anything can execute, which is the whole
> point. `VoccaCore/Actions/` holds the `ActionProvider` seam with its **`describe`/`invoke`
> split** (a pure `describe` renders the concrete sentence; only `invoke` acts — without the
> split, "dry-run never touches the provider" and "the confirmation states concretely what will
> happen" cannot both hold), the Foundation-free vocabulary, `BlastRadius`,
> `ActionConfirmation` (`public struct`, **`internal` init**) and `ActionGate`; `VoccaActions/`
> holds the append-only audit store (one file per event, ordinal names, monotonic `Duration`
> instants, a byte-level pin whose one deliberate divergence is that **`summary` may carry
> text**). **Nothing executes** — `NullActionProvider` exposes zero tools, and the gate is the
> only site that may mint a confirmation (a lint spanning `Sources/` **and** `Tests/` confines
> construction to `ActionGate.swift`, so a forging test fails even though it would compile). The
> load-bearing acceptance holds: a destructive invocation without a token is refused **by
> attempting the call**, not by observing that no prompt appeared. Two trust boundaries are
> recorded rather than implied — **the blast radius is the provider's own claim**, so local
> policy may only *escalate* it, never de-escalate (a lying provider can only cause the user to
> be asked more often than necessary); and **`ActionApproval.granted` asserts a human approved
> and cannot verify it** (N2). **Deviation D2, measured not assumed:** the zero-network
> interposer counts loopback as NETWORK on purpose, so an MCP server on `127.0.0.1` is a
> violation and stdio is the only permitted transport — but a restricted child ignores
> `DYLD_INSERT_LIBRARIES` *and purges it from the environment it passes on*, so
> `/usr/bin/env node server.js`, any shell wrapper and any Apple platform binary are **blind**.
> The failure mode is a **green test while a child egresses**; the transport prohibition lint
> makes reaching for a transport a reviewed edit, and `PROBE-ACTIONS` proves only that the audit
> store reaches no network name. **No gate passes; guardrail 7 is unmet (D3 — `MCPProvider` and
> `ShellProvider` both PENDING, and `NullActionProvider` is a shipped default rather than a
> second implementation); R8 is mitigated in structure, never measured — nothing executes, so
> there is nothing to count.** The G5 pin was **not** re-anchored: this slice wires nothing into
> the composition root and all three digests are unchanged. No SMOKE rows (steps stop at 143) —
> deliberate, since nothing executes. Test floor: **2551**.
>
> **`context-provider` (C12, shipped 2026-09-18):** the context half of the wedge is real —
> the seam with two local implementations, the per-app consent gate, the visible indicator and
> the one-action kill switch, the BYOK exclusion grant. The `ContextProvider` seam in
> `VoccaCore/Context/` (`ContextSnapshot`, `NullContext` — the shipped default, reads nothing)
> and the new **`VoccaContext`** module: `AccessibilityContext` behind its own per-seam AX and
> Secure Input permit files (Secure Input refused first, failures resolve to the empty snapshot,
> never a throw; recorded deviation D1 — the seam is synchronous/non-throwing, so the adapter is
> an actor with a `nonisolated` witness) and `PersistentConsentStore` (`context-consent.json`,
> bundle IDs only, capped 512, the byte-level pin). `ContextConsentGate` is the never-read
> decision — an unconsented app is **declined before any AX call** (not read-then-discard, never
> read). `ContextGrantGate` is the AND-gate (per-app consent **and** the global off-by-default
> BYOK grant, never either alone) owning the ≤4 KB bound; the gated payload field is declared
> last so the absent-grant body is byte-identical to today's. The widget carries the persistent
> `eye` badge (never lights on Secure Input — a reducer row), the menu bar the one-action
> **"Stop reading context"** kill row, the Apps tab the per-app **"Allow context"** consent
> (default off, never a blanket allow), General the Context section, Cleanup the
> **"Include app context in cloud cleanup"** toggle. The additive `AppBootstrap` composition
> (`ContextWiring.swift`) is driven by `PROBE-CONTEXT` inside the zero-network interposer; the
> G5 pin was deliberately re-anchored twice (`6d98acf4…0448` → `9895f45a…` → `464b0d5a…`, never
> an edit-to-match; the dictation files' digests unchanged). SMOKE 139-143 are **written and
> runnable** — the first real resolution run, the consent/never-read audit, the indicator, the
> one-action kill switch, the BYOK never-in-payload audit — recorded, never gated, executed by
> nothing in CI; **no context-accuracy percentage exists until the founder runs SMOKE 139 on a
> machine with an Accessibility grant**. The two privacy acceptances (never-read,
> never-in-payload) are structural — asserted in CI and observed on the real surface by SMOKE
> 140/143. **No gate passes; this is the fourth unit built ahead of the uncleared P2/P3 gates
> under the recorded posture**; context is never persisted beyond the turn and never egresses —
> the seam has no hosted counterpart by design; zero network. Test floor: **2475**.
>
> **`dual-mode` (C11, shipped 2026-09-16):** the CONVERSING surface is real — the mode
> machine, the wired loop, the honest reply stand-in. The `SessionModeMachine` with the closed
> 7-row transition table and the epoch-minted `ModeSession` reset carrier (the acceptance
> asserts **no `TextInjector` call is ever made from the converse path** — type/assertion, not
> discipline — and the mode-transition test asserts full state reset with no carryover of
> buffer, transcript, or target); the `ReplyGenerator` seam with `EchoReplyGenerator` (the
> shipped default — your words back byte-for-byte) and `AcknowledgmentReplyGenerator` ("Vocca
> is listening."); the additive converse composition in `VoccaBootstrap` (`ConverseWiring.swift`,
> `ConverseLoopDriver` + `ConverseTurnFailure`) driven by `PROBE-CONVERSE` inside the
> zero-network interposer; the CONVERSING widget state with its five cues (notched pill,
> distinct hue, `◈` labels, lower tick, never a target name); the per-mode cleanup selection
> consumed at last (`resolve(mode: .conversing)`); the persisted converse chord `⌥⇧Space` with
> the two-chord rebind surface, the collision refusal and the in-flight refusal; and the
> routing close that made the machine the chords' owner (chord press → `machine.observe` →
> driver start/stop, the stop chord leg, system-trigger stops, the menu toggle, the projection
> feed). SMOKE 134-138 are **written and runnable** — the full spoken exchange (≥5 turns, ≥1
> barge-in, keyboard untouched), mode clarity (0 mis-injections), the chord rebind, the
> menu-bar toggle, the never-injects check — recorded, never gated, executed by nothing in CI.
> The G5 pin was deliberately re-anchored four times (additive converse wiring in
> `AppBootstrap` each time — final digest `6d98acf4…0448`, never an edit-to-match); the
> dictation files' digests are unchanged and the PRODUCT_SPEC five-cue prose drift was
> corrected (O7). **No gate passes; the P3 gate's conversational leg stays formally unmet until
> C13's real agent** (the shipped reply generator is an honest stand-in); the dictation path is
> byte-for-byte untouched (the pin proves it); zero network. Test floor: **2350**.
>
> **`turn-taking-barge-in` (C10, shipped 2026-09-15):** the P3 voice loop ships as **machinery,
> not surface**. The seams and implementations are real: `VoiceActivityDetector` — `SileroVAD`
> over FluidAudio's `VadManager` (C2-store-provisioned, path-injected, the offline pin recorded,
> the "Beta Status" doc comment a recorded risk note) plus the pure `EnergyVAD` fallback;
> `TurnDetector` — `SilenceThresholdDetector` shipped, `ParakeetEOU` **PENDING — Branch B** (the
> EOU exists in the pinned SDK 0.15.7 only as the ASR-integrated `StreamingEouAsrManager`, never
> a standalone scored call); `ContinuousAudioSource` + `StreamingCapture` (the loop's continuous
> capture, one conformance, ownership refused at a second start); `PlaybackEngine` +
> `SystemPlayback` (`VoccaAudio/Playback/`'s first file, the offline manual-rendering tests
> green); and the `TurnTakingLoop` coordinator with the `EchoGate` and the 5×-weighted
> `TurnCommitmentScorer` (scripted corpus in CI: passing 1.0000, planted 0.0000 — the gate that
> cannot fail proves nothing — late-commit 0.2500). The composed **headless** halt measures
> **70 ms** at the contract thresholds over the injected clock — labeled headless, never a real
> claim. The real VAD's classify cost measured **0.2 ms** on the founder's machine 2026-09-15
> (`VAD-CLASSIFY-LATENCY 0.2ms … recorded-never-gated`). SMOKE 131-133 are **written and
> runnable** — the real conversational set (≥95%, 5× weight), the ≤200 ms real-playback halt
> (`TURN-HALT <ms>ms recorded-never-gated`), echo rejection on speakers (0 instances,
> `ECHO-LOOPBACK <device> recorded-never-gated`) — recorded, never gated, executed by nothing in
> CI (the env-gated suite skips visibly). The dictation path is byte-for-byte untouched
> (digest-pinned), and the zero-network invariant stays green over `PROBE-TURN`. **No gate
> passes; no user-visible surface ships in this unit** (the CONVERSING surface is C11's). Test
> floor: **2160**.
>
> **`kokoro-voice-output` + `kokoro-binding` (C9, shipped 2026-09-12 → 2026-09-14):** the
> `SpeechSynthesizer` seam is real (`VoccaCore/Speech/`: `AudioChunk`, `VoiceIdentity`, the
> protocol with cancellation as a first-class operation — the ≤50 ms halt contract C10's
> barge-in depends on — and the `SentenceChunker` with its shipped shallow abbreviation rule),
> and **both implementations are real**. The **system renderer**
> (`VoccaSpeech/System/SystemSynthesizer.swift`, AVSpeechSynthesizer `write(toBufferCallback:)`,
> one utterance per sentence chunk, cancel via a generation-tagged flag queue — `stopSpeaking`
> kills the re-invoke, found and fixed test-first on real speech) measured **~178.8 ms**
> time-to-first-audio on the founder's machine (SMOKE 129 — recorded, never gated). The
> **Kokoro engine** (`VoccaSpeech/Kokoro/KokoroEngine.swift`) is the runtime decision
> **implemented** — Jud/kokoro-coreml (Apache-2.0) CoreML/ANE, provisioned through the C2
> store with the path injected from the composition root, one voice (af_heart), with the
> vetting gate's three corrections recorded: the phonemizer is the port's bundled English G2P
> + BART fallback (not Misaki), both dependencies declare `swift-tools-version: 6.2` (CI moved
> Xcode 16 → 26), and the artifact is the single `models-2026-03-23` tarball with
> `vocab_index.json` absent (the port's bundled-tokenizer fallback covers it); the VoccaBridge
> C-shim reservation is recorded as overtaken by the ecosystem. **Kokoro TTFA measured
> 232.5 ms warm** (SMOKE 130 — recorded, never gated, under the P3 ≤300 ms budget). The
> parameterized suite runs over a stub in CI and over both real renderers env-gated; the
> zero-network probe drives both modules. **No gate passes; no user-visible surface ships in
> this unit** (playback/ducking is C10's, the converse surface is C11's). Test floor: **1978**.
>
> **`daily-use-ledger` (2026-09-07):** the P0 gate's observable legs are now recorded rather than
> remembered — and one of them was **not computable at all** until this unit. `SessionOutcomeClass`
> `.failed` covered six sites of which only one meant a transcript was lost, so the gate's
> zero-loss leg (`ROADMAP.md:96`) was unmeasurable *in principle*; `.lost` now separates them at
> exactly one site. Shipped: `SessionKind` (onboarding separable from real work — its injector
> never holds, so a refused TRY IT is a lost transcript), `CalendarDay` with hand-written
> proleptic-Gregorian arithmetic, `DayAggregate`'s fold, `UsageWindow` (30 days; a streak counts
> only days a transcript existed), a bounded latency histogram whose bounds straddle the P2 targets
> so "is p95 ≤ 800 ms?" answers exactly, the new **`VoccaUsage`** adapter module persisting
> `~/Library/Application Support/Vocca/usage.json` atomically and shape-only, the wiring (ledger
> sink, folds held until the launch load, writes debounced at 60 s and **never inside a
> dictation**), and a sixth Settings tab, **Usage**. Test floor: **1930**.
> **No gate passes.** This instruments the P0 gate; it does not meet it — seven consecutive days
> have not accumulated, no streak number exists, and no real session has been folded on this
> machine. The gate's matrix leg is untouched, and the tab's rung tallies are counts, never an
> injection-success rate. Two postures were deliberately revised and recorded, not drifted: the
> ledger no longer "never leaves the process" (it persists, clearable, with a byte-level pin that
> no transcript text or wall-clock time can reach the file), and `ARCHITECTURE.md` now names
> `usage.json` where it had reserved `metrics.sqlite`. See `docs/STATUS.md`.
>
> **`unmeasured-numbers-sweep` (2026-09-04):** the sweep's numbers are recorded, never gated —
> SMOKE 102 verified both whisper tiers against the shipped manifests (bytes from
> `ggerganov/whisper.cpp`, Hugging Face — the provenance gap is closed); whisper's first real
> WER runs — **both tiers (turbo + q5_0), all six fixtures WER 0.0000** (the seeded tables
> cleared with margin — no re-baseline; the tolerances stand); the streamed cycle verified on
> real audio (10 partials; streamed final == batch text-for-text); short-audio measured
> (0.2/0.5/1 s transcribe through both paths — no refusal-and-throw); the O(n²) cost row
> recorded (7.82×/8.09×, never gated); the latency composite recorded both variants (batch
> total p50 113 / p95 358; streaming 115/365, **over the 60 s fixture** — the suite has no
> 10-second clip — suppression not-suppressed, cleanup `notPresent`), with the margin row in
> `tolerances_20260825.md` **pending founder ratification**; whisper's Core ML encoder observed
> absent from the shipped manifest (Metal/CPU — affects latency, not accuracy). The engine-picker
> copy decision is **surfaced, not signed** — the taglines stay the spec's own words. Test floor:
> 1758. **Still unmeasured: the rest of the matrix, F2 (corpus not recorded — founder session
> pending), the external-users leg, the release/notarization, and every gate.** See
> `docs/STATUS.md` for the honesty block.
>
> **`release-distribution` (2026-09-03):** the first installable release exists —
> `v0.2.0`, a real-bundle DMG with the symlink gate executed, the cask published to
> `haqaliz/homebrew-vocca` and `brew install` proven on the founder's machine (spctl
> `rejected` — the recorded pre-notarization baseline). The notarization half of
> `docs/planning/notarization/runbook.md` is recorded **blocked — not purchased** (no
> Apple Developer Program); the quarantine `xattr` line is still required everywhere.
>
> **Built and wired end to end:** C1 (audio capture + global hotkey), C2 (local ASR —
> Parakeet TDT 0.6B v3 via FluidAudio, the repo's first external dependency), C3 (second
> ASR engine), C4 (the injection ladder and its failsafe surface), P0 (the dictation
> loop), C5 (deterministic cleanup), C6 (LLM cleanup), and the C7 remainder
> (`speculative-asr`, merged 2026-09-01) — the speculative pre-key-up feed, the real
> `supportsStreaming == true` adapters (Parakeet sliding-window, whisper batch-by-construction),
> the open-question-2 equivalence measurement (recorded, never gated), and re-warm-after-idle.
> `AppBootstrap.configure` composes tap → session machine → `MicrophoneSource` → engine →
> ladder → failsafe → widget, driven end to end by the zero-network probe.
>
> **The matrix feature is closed by founder decision (2026-09-12).** Its last code shipped
> test-first: the **gated frontmost-app fallback** (`electron-target-resolution`, PR #33) —
> Chromium/Electron apps (VSCode, Teams, Discord, ChatGPT, Obsidian) resolve a target now
> instead of refusing at rung 0 with `.noFocusedField`, because the fallback supplies the
> frontmost app's bundle ID when AX answers nil, gated on `.regular` policy + a seeded
> no-field set (`["com.apple.finder"]`); the ladder decision and `TargetContext` are
> byte-for-byte untouched, so a genuine no-field state still refuses. Floor 1936 → 1949.
> **The feature is closed, not finished** — the live proof (5 Electron matrix rows on v0.3.1
> + the desktop-refusal check) was waived by founder decision; FMS stays not computable, no
> gate passes, and no injection-success percentage may be quoted. Open threads named in the
> record: step 92, GoogleDocs, the 3 permanent skips (17/20 ceiling), the P2 external-users
> leg. See `docs/STATUS.md` for the honesty block.
>
> **`injection-matrix-record` (2026-09-03):** the matrix's evidence chain is real — the app
> emits `session opened` + `delivery` info lines (shape-only, no transcript text) from the
> ladder's delivery seam, and `Scripts/injection-matrix.sh` writes its promised per-row JSONL
> run log — and the first tracked row is recorded with **file-based** evidence: Notes ran,
> the accessibility rung was demoted with a fresh re-probe window (`strategies.json`), the
> row failed byte-compare. The matrix run is **incomplete** (1 of 20 deliverable rows run —
> the Notes control row on v0.2.1: `bytes_matched: true` after the byte-compare defect fix,
> rung miss as the demotion-honored outcome; FMS **not computable**); the unit concluded
> early by founder decision — the remaining 16 rows + step 92 are unexecuted and resumable;
> `--verify-bundle-ids` 19 confirmed / 0 mismatched; the unified-log evidence chain is now
> **proven live** (`session opened` + `delivery rung=clipboardPaste` captured for the control
> row) — the file chain stays load-bearing. The byte-compare normalization defect was fixed
> test-first (self-check pin, CI-driven). A pre-existing re-warm test flake was fixed deterministically
> (an entry counter on `DictationEngineResolver`, behavior-invisible). **Still unmeasured: the
> rest of the matrix and every gate.**
> See `docs/STATUS.md` for the honesty block.
>
> **Measured for the first time (`p2-gate-measurement`, 2026-09-01):** Parakeet's real WER
> passes all six provisional fixtures offline; the first real streaming final is
> non-empty and attributed; the latency benchmark (both variants) runs at asr p50
> 79–102 ms / p95 354 ms, warm-start at 0.348× (within the 1.2× bound), re-warm at
> 82–85 ms; the equivalence verdict is **NO-GO** (recorded — the latency-win claim is
> blocked, the feed ships); the manifest digests verify against provisioned bytes; the
> first real dictations delivered (founder-reported) with the loop's invariants holding.
> **Still unmeasured: the rest of the matrix and every gate.** See
> `docs/STATUS.md` for the honesty block.
>
> **`settings` (2026-09-01):** the settings window is sidebar-based (Deck-style
> `NavigationSplitView` in a `WindowGroup`-shaped window, sidebar-toggle swept out), and
> General has **Keep in menu bar**
> — with it on, ⌘Q / Dock quit is refused and the app stays in the tray (closes Settings,
> drops the Dock icon), while the tray menu's Quit and onboarding Restart always quit
> (`AppQuitPolicy`, `settings.keepInTray`). Test floor: 1758.
>
> **`App/` + `Vocca.xcodeproj`** build a signed, unsandboxed, hardened-runtime `Vocca.app`
> with the microphone entitlement, `LSUIElement`, and the frozen bundle id `dev.vocca.Vocca`.
> **`Tests/HarnessTests/`: 3442 tests**, including the zero-network invariant (a `dyld`
> interposer over **eight** libSystem entry points — `connect`, `connectx`, `sendto`,
> `sendmsg`, three resolvers and `socket`; `connect` alone would let a URLSession request
> through unseen, and **loopback counts as NETWORK on purpose**), module-boundary and per-seam
> lint, and the built-bundle and entitlement contracts. CI runs three jobs; every `swift test` goes through
> `Scripts/test-with-floor.sh`, because `swift test` exits 0 when it discovers nothing.
>
> **The load-bearing caveat:** the `CGEvent` tap adapter is written and is executed by
> nothing — `tapCreate` returns `nil` without an Accessibility grant, so not one line of
> `CGEventTapSource.swift` runs in CI, now or ever. Every decision it would have made was
> moved above the seam and tested there.
>
> **Full history — what landed when, and what each change did and did not do — is in
> [`docs/STATUS.md`](docs/STATUS.md).** Read it before you assume anything about a past
> decision. Keep it, this file, `VISION.md` and `docs/ROADMAP.md` in sync: describe the
> state of the tree this file ships in, write a capability up in the commit that lands it,
> and append new entries to `docs/STATUS.md` — not to this file.
---

## What this project is

**Vocca** is an **open-source, macOS, local-first voice tool**. Press a hotkey and talk, and
polished text types itself into *any* app (dictation, Wispr-style). Talk to it and it talks
back through **local Kokoro TTS** and can *act* (a smarter, open take on SKI's voice loop).
It runs on your machine; your audio never has to leave it.

**The name.** *Vocca* — from *voce / vocal*: the voice. Short, and unmistakably what it is.

**Positioning in one line:** the private, local, open-source alternative to Wispr Flow —
with an agent voice-loop that's a step smarter than SKI.

---

## Scope, locked with the founder (do not exceed without asking)

- **macOS only, for now.** No Windows/Linux until the macOS experience is genuinely good.
- **Local Kokoro TTS now** (the SKI approach). Keep TTS pluggable, but Kokoro is the default.
- **Fully open-source core.** The local experience is free and complete.
- **Premium cloud tier is LATER, not now.** The eventual business is a hosted tier running
  *our own trained models* (Wispr-style) — an **open-core** upsell. Design seams for it, but
  do **not** build cloud in the OSS core, and never cripple the local core to sell the tier.

---

## The wedge (read before proposing any feature)

Wispr Flow is closed, cloud, and subscription — so it structurally can't be private/local/
open. OSS dictation tools exist (Whispering, VoiceInk, Handy), but almost none combine
**great dictation + a smart agent voice-loop that can also act + fully local + extensible.**
That combination is the open lane.

**"Smarter than SKI" concretely means:** streaming ASR + real endpointing (not just
push-to-talk), barge-in / interruption, context-awareness (active app + selection), a
**dual mode** (dictate *into a field* vs converse/act), and **actions** (voice → run
commands / drive MCP tools / coding agents). A voice front-end that *does things*, not just
transcribes.

---

## Key strategic constraints (do not violate)

1. **Local-first, private by default.** In the OSS core, audio and text stay on-device. The
   later cloud tier is opt-in and separate.
2. **Everything pluggable (ASR / TTS / LLM).** Kokoro TTS now, but behind an interface, so a
   better local model — or the future hosted model — slots in without a rewrite.
3. **Dictation-first.** Nail "type anywhere, AI-cleaned" as the daily-use hook *before* the
   assistant/agent layer. That's what earns the stars.
4. **Open-core, honestly.** Monetize later via hosted trained models, never by degrading the
   free local experience.
5. **Latency and injection reliability are first-class.** They are the two make-or-break UX
   battles (streaming ASR feel; flawless text insertion across arbitrary apps). Treat them as
   core engineering, not polish-later.
6. **Gets better as local models improve.** A stronger local ASR/TTS/LLM should make Vocca
   better for free — the value is the integration, UX, and the action layer.

---

## The core surface (the product)

1. **Capture** — global hotkey / push-to-talk (streaming + endpointing later).
2. **Local ASR** — speech → text on-device (candidates: Parakeet-MLX, whisper.cpp,
   faster-whisper, MLX-whisper, Moonshine — pick on latency/accuracy in planning).
3. **AI cleanup** — local/BYOK LLM: filler removal, punctuation, tone, custom dictionary.
4. **System-wide injection** — insert the text into the focused field of any app (macOS
   Accessibility API + paste / keystroke synthesis).
5. **Voice-agent loop** — spoken replies via **Kokoro TTS**, turn-taking, later barge-in
   (the "smarter than SKI" layer).
6. **Context + actions (later)** — active-app/selection awareness; voice → MCP tools /
   commands / coding agents.

---

## Tech direction (LOCKED — see `docs/technical/ARCHITECTURE.md`)

Decided in the planning session after a research pass on current local macOS ASR/TTS.
`docs/technical/ARCHITECTURE.md` is authoritative; this is the summary.

- **Widget/UI:** **native SwiftUI**, small always-on-top widget that never takes focus.
- **Core:** **single Swift 6 process**, strict concurrency, no IPC on the latency path.
  (Tauri was rejected: it buys cross-platform we deferred and costs us the ANE path.)
- **ASR:** **Parakeet TDT 0.6B v3 via FluidAudio** (CoreML/ANE) as default, **whisper.cpp
  large-v3-turbo shipped as a real second engine** behind `ASREngine` — not promised later.
- **VAD/endpointing:** Silero VAD + **Parakeet EOU 120M** for turn detection. **Deferred to
  P3** — P0 has no endpointing at all. **Toggle is the default** since 2026-08-25 (⌥Space to
  start, ⌥Space to stop), bounded by the 120 s ceiling, the tap-disabled stop and the system
  triggers rather than by a finger; **hold-to-talk ships alongside it** as the mode where the
  user's finger is the endpointer, and remains an accessibility requirement rather than a
  preference (`PRODUCT_SPEC.md`). The two swapped roles after the hold gesture's short-press
  failure showed up on the first real dictation; neither was removed, and both machines are
  constructed at every launch.
- **TTS:** **Kokoro-82M** (Apache-2.0) behind `SpeechSynthesizer`, with macOS
  `AVSpeechSynthesizer` as the shipped second implementation.
- **Cleanup:** deterministic rules by default (~0 MB, <5 ms, no network); Ollama and BYOK
  both opt-in, BYOK permanently badged at point of use.
- **Injection:** clipboard-paste primary, AX allowlist-gated and read-back-verified,
  keystroke synthesis, then the **widget failsafe** — because AX silently reports success
  while inserting nothing in many apps.
- **Actions:** MCP for the action/agent layer, gated on confirmation + a local audit log.
- **License:** **Apache-2.0** (patent grant matters for system-level input injection).

**Two invariants govern everything:** a transcript is never lost, and the default
configuration makes zero network calls **and spawns no child process** (asserted by a CI test
that is a permanent release
blocker).

---

## Founder profile

Solo / small-team. **Full-stack developer + ML engineer.** The edge here is integration,
UX, and the local-first/action layer — plus the option to train the hosted models later.
No dependency on proprietary data or credentials today.

---

## Quick facts for grounding (do not fabricate beyond these)

- **Wispr Flow** = closed, cloud, subscription dictation that types polished text system-wide;
  its moat is latency + reliability + polish. Vocca's edge is **open + local + private +
  extensible**, which Wispr can't offer.
- **SKI (heyski.io)** = a local floating widget running a voice loop with an agent, speaking
  replies via **local Kokoro TTS**. Vocca is a smarter, more capable superset.
- **OSS dictation already exists** (Whispering, VoiceInk, Handy) — so differentiate on the
  **smart agent loop + actions + fully local + extensible**, not on dictation alone.
- Local ASR/TTS on Apple Silicon is good enough today to run the whole thing offline.

If you need a statistic that isn't here, do not invent one; say it's unverified.

---

## Non-goals / guardrails (restated so the project doesn't drift)

- **No Windows/Linux yet.** macOS-only until it's genuinely good.
- **No cloud in the OSS core.** The hosted trained-model tier is a later, opt-in, separate
  layer — designed-for, not built now.
- **Never cripple the local core** to sell the premium tier.
- **No audio/text egress by default** — private on-device is the promise.
- **Don't over-scope the assistant before dictation is excellent.**

---

## Docs structure

```
README.md                              # Repo front door ✅
VISION.md                              # Narrative thesis, moat, non-goals ✅
CLAUDE.md                              # This file
docs/
  ROADMAP.md                           # P0–P5 phases: milestones, metrics, exit gates ✅
  SMOKE_CHECKLIST.md                   # What CI structurally cannot cover + manual release steps ✅
  technical/CAPABILITY_ROADMAP.md      # C1–C14 independently-shippable build backlog ✅
  technical/ARCHITECTURE.md            # AUTHORITATIVE: types, seams, threading, failures ✅
  product/PRODUCT_SPEC.md              # Widget states, interaction, onboarding, settings ✅
  planning/                            # Per-unit-of-work PRDs, aspect specs and tech plans ✅
    <unit>/prd.md                      #   e.g. audio-capture-hotkey/prd.md
    <unit>/<aspect>/spec.md            #   e.g. audio-capture-hotkey/project-skeleton/spec.md
```

**Which doc wins when they disagree:** `ROADMAP.md` on *sequencing and gates*;
`ARCHITECTURE.md` on *technical design*; `PRODUCT_SPEC.md` on *user-visible behavior*;
`SMOKE_CHECKLIST.md` on *what a green CI badge does and does not mean*; `VISION.md` and this file
on *scope and strategy*. `docs/planning/` is per-unit-of-work and is scoped to the unit it names —
it never overrides the four above.

**The immediate next artifact is code**, continuing at C1 in `CAPABILITY_ROADMAP.md` — the skeleton
above is C1's scaffolding, not C1. Every capability there names its acceptance as a test to write
*before* the implementation.

## Two things a coding agent should know before touching anything

1. **Read the capability's entry in `CAPABILITY_ROADMAP.md` first.** It names the seam, the
   acceptance test, and the dependencies. Building a capability without its seam is how the
   pluggable claim quietly becomes false.
2. **Do not advance phases early.** Gates are there because the most likely failure mode for
   this project is polishing dictation forever and never shipping the wedge — and the second
   most likely is shipping the agent layer on top of dictation that isn't good enough yet.
