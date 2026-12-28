// Copyright 2026 The Vocca Authors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import AppKit
import Darwin
import Foundation
import VoccaASR
import VoccaAudio
import VoccaBootstrap
import VoccaHotkey
import VoccaInject
import VoccaSpeech
import VoccaText
import VoccaUI

/// Test fixture for `ZeroNetworkTests`. It exists as a separate executable because the network
/// interposer is delivered with `DYLD_INSERT_LIBRARIES`, and the `xctest` host that runs the
/// suite is an Apple-signed hardened binary that strips that variable — so the code being
/// observed has to live in a process we launch ourselves.
///
/// This is deliberately *not* a package product: it ships nothing and is built only because the
/// test target depends on it.
@main
struct VoccaNetworkProbe {

    /// Default time to keep the process alive after the default-configuration path returns,
    /// before declaring the run complete.
    ///
    /// **This is the difference between the invariant catching real egress and missing it.**
    /// Almost nothing Vocca will do is synchronous — audio-engine start-up, ASR model loading and
    /// TTS warm-up all kick off work and return immediately. Without a settle window, a
    /// fire-and-forget `URLSession.shared.dataTask(...).resume()` in the default path exits with
    /// the probe before the connection is ever attempted, and the test reports a clean run.
    ///
    /// 0.75s is comfortably more than an order of magnitude above the ~10–20 ms a loopback
    /// `connectx` takes to appear, with headroom for a cold first use of the URL loading system,
    /// while keeping local iteration fast.
    ///
    /// It remains a **floor, not a proof of quiescence** — egress deferred past the window is
    /// still missed, and the honest fix for slow work is for the mode that starts it to await it
    /// explicitly. But the failure direction is a false *green*, which is the dangerous one, and
    /// a loaded CI machine can push work that normally lands at 0.3s well past this. So the
    /// window is overridable via ``settleEnvironmentVariable`` and the harness raises it
    /// substantially on CI, where wall-clock cost matters far less than a missed connection.
    private static let defaultSettleWindow: TimeInterval = 0.75

    /// Overrides ``defaultSettleWindow``, in seconds. Set by the test harness.
    private static let settleEnvironmentVariable = "VOCCA_PROBE_SETTLE_SECONDS"

    /// The work the probe knows how to do.
    ///
    /// Modelled as an enum rather than matched as a string so that ``needsSettle`` is decided by
    /// an exhaustive `switch`. Adding a mode then fails to compile until someone states whether
    /// it needs a settle window — where a string comparison would have silently given a new mode
    /// none, which is the same fail-open shape the settle window was added to remove.
    private enum Mode: String {
        case defaultConfiguration = "default-configuration"
        case deliberateConnect = "deliberate-connection"
        case deliberateConnectx = "deliberate-connectx"
        case streamingCycle = "streaming-cycle"
        case cloudCycle = "cloud-cycle"

        /// Whether deferred egress is possible in this mode, and so whether the process must be
        /// held open after the work returns.
        var needsSettle: Bool {
            switch self {
            case .defaultConfiguration:
                // Arbitrary product code, nearly all of it asynchronous. This is the whole reason
                // the window exists.
                return true
            case .streamingCycle, .cloudCycle:
                // The same composed-root machinery as the default configuration: root
                // construction, the latency ledger, the widget store's folds — and the streaming
                // drive dispatches its partial folds to the main actor fire-and-forget. The drain
                // makes their observable effects land before the report is read, but the window
                // stays the bounded answer to "deferred egress is possible in this mode", exactly
                // as the default-configuration rationale says.
                return true
            case .deliberateConnect, .deliberateConnectx:
                // One synchronous connection, recorded before the call returns. A window here
                // buys nothing and only slows the suite down.
                return false
            }
        }
    }

    static func main() {
        let rawMode = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ""
        guard let mode = Mode(rawValue: rawMode) else {
            fputs("PROBE-UNKNOWN-MODE\t\(rawMode)\n", stderr)
            exit(64)
        }

        switch mode {
        case .defaultConfiguration:
            let modules = exerciseDefaultConfiguration()
            // Reported so the test can assert every module in the package was actually driven
            // through here, rather than trusting a comment to stay true.
            print("PROBE-MODULES\t\(modules.joined(separator: ","))")
        case .streamingCycle:
            let stream = exerciseStreamingCycle()
            print("PROBE-STREAM\t\(stream.report)")
        case .cloudCycle:
            let cloud = exerciseCloudCycle()
            print("PROBE-CLOUD\t\(cloud.report)")
        case .deliberateConnect:
            guard exerciseDeliberateConnect() else {
                fputs("PROBE-FAILED\t\(mode.rawValue)\terrno=\(errno)\n", stderr)
                exit(2)
            }
        case .deliberateConnectx:
            guard exerciseDeliberateConnectx() else {
                fputs("PROBE-FAILED\t\(mode.rawValue)\terrno=\(errno)\n", stderr)
                exit(2)
            }
        }

        if mode.needsSettle {
            settle(for: settleWindow())
        }

        // Asserted by both tests. Without checking it, a probe that did nothing at all — or a
        // stub that printed one line and exited 0 — is indistinguishable from a clean run.
        print("PROBE-OK\t\(mode.rawValue)")
        exit(0)
    }

    /// The shortest override that is accepted.
    ///
    /// Zero — "settle for no time at all" — is rejected along with negatives and garbage. It
    /// parses cleanly, so it would sail through a naive check while disabling the window
    /// entirely: a fail-open value in a knob whose entire purpose is to fail closed. The floor is
    /// an order of magnitude above the ~10–20 ms a loopback `connectx` takes to appear, so any
    /// accepted value still leaves the window doing its job.
    private static let minimumSettleWindow: TimeInterval = 0.25

    /// ``defaultSettleWindow``, unless the harness overrode it.
    ///
    /// A missing, unparseable, or too-short override is fatal rather than ignored. Quietly
    /// falling back to the default would mean a CI job that believed it was running a long window
    /// silently ran a short one — the exact false-green this override exists to prevent.
    private static func settleWindow() -> TimeInterval {
        guard let raw = ProcessInfo.processInfo.environment[settleEnvironmentVariable] else {
            return defaultSettleWindow
        }
        guard let seconds = TimeInterval(raw), seconds >= minimumSettleWindow else {
            fputs(
                "PROBE-BAD-SETTLE\t\(settleEnvironmentVariable)=\(raw)\tminimum=\(minimumSettleWindow)\n",
                stderr)
            exit(65)
        }
        return seconds
    }

    /// Keeps the process alive, and the main run loop pumping, for ``settleWindow``.
    ///
    /// The deadline loop — not the run loop — is what guarantees the duration:
    /// `RunLoop.run(mode:before:)` returns immediately when no input source is attached, so
    /// `runUntilDate:` alone cannot be relied on to wait.
    ///
    /// The keep-alive timer supplies that source, and is not decoration. Measured on this
    /// machine, the probe takes 0.76s wall with the timer attached and 1.61s without, because
    /// with no source the loop degenerates into a busy-spin that burns a core and never actually
    /// services anything. Running the loop rather than sleeping the thread is what lets work
    /// scheduled onto the main queue or onto a `CFRunLoop` source execute at all.
    private static func settle(for seconds: TimeInterval) {
        guard seconds > 0 else { return }
        let deadline = Date().addingTimeInterval(seconds)
        let keepAlive = Timer(timeInterval: 0.05, repeats: true) { _ in }
        RunLoop.current.add(keepAlive, forMode: .default)
        while Date() < deadline {
            _ = RunLoop.current.run(mode: .default, before: deadline)
        }
        keepAlive.invalidate()
    }

    // MARK: - The invariant path

    /// Exercises everything Vocca does in its default configuration, and returns the names of the
    /// modules it drove.
    ///
    /// **This function is the scope of the zero-network guarantee — keep it honest.** The
    /// assertion in `testDefaultConfigurationMakesZeroNetworkConnections` only covers code that
    /// actually runs here. Most of the modules have real work today and it is run:
    /// `VoccaBootstrap`'s start-up path, `VoccaCore`'s session lifecycle, `VoccaInject`'s ladder,
    /// `VoccaAudio`'s capture path, `VoccaASR`'s manifest loader, `VoccaText`'s cleanup stage
    /// through the composed dictation cycle, `VoccaUsage`'s launch-time load, fold and write
    /// cadence through the daily-use ledger drive, and — since system-synthesizer — `VoccaSpeech`'s
    /// default-configuration surface through the speech drive (construct, empty-speak, cancel).
    /// Two are still placeholders (`VoccaHotkey`'s flag translation and `VoccaUI`'s non-panel
    /// surface), so all this can do for them is link each one and force it to load. As their
    /// capabilities land, their default-configuration start-up work must be invoked from here too.
    ///
    /// That instruction is enforced rather than merely written down: the returned module list is
    /// checked against the package manifest and the `Sources/` listing, so adding any module
    /// without driving it from here fails the suite — whatever the module is called. The enforcement is at module granularity —
    /// it can tell that a module was reached, not that a module's *work* was exercised — so
    /// growing the body below as capabilities land is still a judgement call this test can
    /// prompt but cannot make.
    private static func exerciseDefaultConfiguration() -> [String] {
        // The app's real start-up path, and the module that does the most here. It is called for
        // that reason: `AppBootstrap.configure(_:)` is literally what runs when a user launches
        // Vocca, so egress introduced there — an update check, a crash reporter, a telemetry ping —
        // is caught by the invariant instead of shipping in the one file nothing was watching.
        //
        // `configure` and not `main`: `main` ends in `NSApplication.run()`, which never returns.
        // The seam stops short of the run loop precisely so this call can exist.
        //
        // `assumeIsolated` rather than a hop: `main()` is the process entry point and so is
        // already on the main thread, and a hop would return before the work ran, putting it
        // outside the observation window.
        //
        // The returned root is **held** for the rest of this function rather than discarded: it
        // is the app's real composition — the object graph a real launch keeps alive — and the
        // full-cycle drive composes *its own* root over probe fakes, so the two compositions live
        // side by side without a second `configure` call ever happening. `withExtendedLifetime`
        // is what expresses the holding; the drive below does not reach into the real root's
        // internals, because the real adapters (the microphone, the AX reads, the journal, the
        // window) are exactly the parts CI cannot execute.
        //
        // The observed policy is reported so the suite can require the *effect* of this call, not
        // its presence. Reporting `AppBootstrap` in the module list below is satisfied by the
        // metatype reference alone: deleting this block and keeping `AppBootstrap.self` left
        // ZeroNetworkTests 2/2 green, which made the one module here that has real work the one
        // module whose work nothing checked. Module granularity is enough for the eight
        // placeholders; for this one it was not.
        //
        // The composed root is **held** here rather than scoped to the policy read: the intent
        // drive below reads the composed root's intent slots (the `probe` aspect), and the
        // holding itself is the object graph a real launch keeps alive — the
        // `withExtendedLifetime` rationale, applied for the whole function now that the root
        // escapes the closure it used to live in.
        //
        // The composed root's phrase store reads a probe-owned empty directory, never the
        // founder's real `intent-phrases.json` (`intent-probe-isolation`, issue #65): the
        // default line's `resolver=` must not depend on whose machine ran the probe, and the
        // probe has no reason to read the user's phrase file. The directory lives for the whole
        // function — the root reads it lazily — and is removed on exit.
        let intentPhraseDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-probe-intent-default-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(
            at: intentPhraseDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: intentPhraseDirectory) }
        let composedRoot: DictationLoopRoot = MainActor.assumeIsolated {
            let application = NSApplication.shared
            return AppBootstrap.configure(
                application, intentPhraseDirectory: intentPhraseDirectory)
        }
        let observedPolicy: NSApplication.ActivationPolicy = MainActor.assumeIsolated {
            NSApplication.shared.activationPolicy()
        }
        print("PROBE-BOOTSTRAP\tactivationPolicy=\(name(of: observedPolicy))")

        // `VoccaCore`'s real work, run rather than referenced. It holds a session state machine, a
        // watchdog, a decision function and a clock seam now, and the coverage list below is at
        // module granularity by construction — it can say a module was *reached*, never that its
        // work ran. So one complete session is driven here, press to custody, and the observation
        // is reported for the suite to assert. See `SessionLifecycleDrive.swift`.
        //
        // Reported as an effect for the same reason `AppBootstrap`'s activation policy is:
        // `SessionState.self` used to sit in the list below and satisfied the coverage guard
        // whether or not a line of `VoccaCore` ever executed. The witness that replaces it is
        // minted *by* this call, so the entry cannot outlive the call it stands for.
        let session = exerciseSessionLifecycle()
        print("PROBE-SESSION\t\(session.report)")

        // `VoccaInject`'s real work, run rather than referenced. The module holds the injection
        // ladder now — a decision function, rung strategies, a strategy order and a failsafe
        // handoff — and the coverage list below is at module granularity by construction. So two
        // complete ladder runs are driven here through the real `LadderInjector` (one delivery,
        // one falls through to the failsafe), through probe-supplied rung and handoff fakes that
        // need no Accessibility grant, no pasteboard and no `CGEvent`. See `InjectionDrive.swift`.
        //
        // Reported as an effect for the same reason `SessionState`'s witness is:
        // `VoccaInjectPlaceholder.self` used to sit in the list below and satisfied the coverage
        // guard whether or not a line of `VoccaInject` ever executed. The witness that replaces it
        // is minted *by* this call, so the entry cannot outlive the call it stands for.
        let injection = exerciseInjectionLifecycle()
        print("PROBE-INJECTION\t\(injection.report)")

        // `VoccaAudio`'s and `VoccaASR`'s real work, run rather than referenced — the same shape
        // as the two drives above, one level up the composition. `VoccaAudioPlaceholder.self` and
        // `VoccaASRPlaceholder.self` used to sit in the list below and satisfied the coverage
        // guard whether or not a line of either module ever executed; the witnesses the cycle
        // drive mints are produced *by* its calls — the real `MicrophoneSource` it captured
        // through, and the shipped manifest it loaded — so the entries cannot outlive the calls
        // they stand for. See `DictationCycleDrive.swift`.
        let cycle = exerciseDictationCycle()
        print("PROBE-CYCLE\t\(cycle.report)")
        // The loop's own latency numbers, reported headlessly: the ledger's pure `describe()`
        // rendering of every finalized record, asserted by the zero-network suite (spec §5, W5).
        // The record count is already a structured field of the cycle report (`records=N`); this
        // line carries the detail — classes, spans, engine attribution, in mint order.
        print("PROBE-LATENCY\t\(cycle.latencyReport)")

        // `VoccaUsage`'s real work, run rather than referenced — the drive that discharges the debt
        // `usage-store` recorded against itself. The daily-use ledger now has a launch-time load, a
        // fold per finalized session and a write cadence, so all three are driven here through the
        // real `PersistentUsageStore`, the real `SystemCalendarDayProvider` and the real
        // `UsageRecorder`, over a **temporary directory** — never the location a real install keeps
        // its history. See `UsageLedgerDrive.swift`.
        //
        // Reported as an effect for the same reason the three drives above are:
        // `PersistentUsageStore.self` used to sit in the list below and satisfied the coverage
        // guard whether or not a line of `VoccaUsage` ever executed. The witness that replaces it
        // is minted *by* this call, so the entry cannot outlive the call it stands for.
        let usage = exerciseUsageLedger()
        print("PROBE-USAGE\t\(usage.report)")

        // `VoccaSpeech`'s real work, run rather than referenced — the same shape as the drives
        // above, for the module whose placeholder witness outlived its placeholder. The module
        // ships the system synthesizer now, and its default-configuration surface is
        // constructing it and speaking: the drive runs `speak("")` (the empty-text policy — an
        // empty render touches no renderer path) and `cancel()` (safe with nothing in flight).
        // See `SpeechDrive.swift`. The witness it mints is produced *by* the call, so the entry
        // cannot outlive it.
        let speech = exerciseSpeech()
        print("PROBE-SPEECH\t\(speech.report)")

        // `VoccaASR`'s VAD half, run rather than referenced — the same shape as the drives
        // above, for the adapter the module coverage list already covers by the cycle's witness.
        // The Silero VAD adapter's default-configuration surface is *constructing it over a
        // fresh, empty temporary directory and classifying an empty frame* — the pure init and
        // the seam's empty-frame short-circuit, with the report's `modelTouched` reading the
        // adapter's own recorded failure surface. No model bytes, no download path, no network
        // name reachable; `VadManager` is not even constructed. See `VoiceDetectionDrive.swift`.
        let voiceDetection = exerciseVoiceDetection()
        print("PROBE-VAD\t\(voiceDetection.report)")

        // `VoccaCore`'s turn-taking half, run rather than referenced — the same shape as the
        // drives above, for the loop the module's session witness already covers. The loop's
        // default work is **the fallback implementations only** (G6): `EnergyVAD` +
        // `SilenceThresholdDetector`, a probe stub synthesizer and a probe fake playback —
        // no model artifact, no SDK, no network name reachable. The drive mints a second
        // VoccaCore-derived witness (`type(of: loop)`), so the module set is unchanged while
        // the loop's coverage can no longer be satisfied by a metatype reference. See
        // `TurnLoopDrive.swift`.
        let turnLoop = exerciseTurnLoop()
        print("PROBE-TURN\t\(turnLoop.report)")

        // `VoccaBootstrap`'s converse half, run rather than referenced — the same shape as the
        // drives above, for the composition the dictation path's witness (below) used to cover
        // by metatype alone. The converse loop's default work is **the fallback implementations
        // only** (G7): `EnergyVAD` + `SilenceThresholdDetector`, the probe's ASR double, a
        // recording probe cleanup provider, the shipped minimal reply generator, a probe stub
        // synthesizer and a probe fake playback — no model artifact, no SDK, no network name
        // reachable. The drive mints the module's witness (`type(of: driver)`), so the
        // `VoccaBootstrap` coverage entry cannot outlive the call it stands for. See
        // `ConverseLoopDrive.swift`.
        let converse = exerciseConverseLoop()
        print("PROBE-CONVERSE\t\(converse.report)")

        // `VoccaContext`'s real work, run rather than referenced — the same shape as the drives
        // above, for the module that implements the `ContextProvider` seam
        // (`ARCHITECTURE.md:151`). Its default-configuration surface is the stub read for now:
        // the drive constructs the stub and performs the module's one read, which is also the
        // honest empty shape a real read answers in CI (no Accessibility grant → failure → the
        // empty snapshot). The witness it mints is produced *by* the call, so the entry cannot
        // outlive it. See `ContextDrive.swift`.
        let context = exerciseContext()
        print("PROBE-CONTEXT\t\(context.report)")

        // `VoccaActions`' real work, run rather than referenced — and, unlike every drive above,
        // the *only* thing that puts its module inside this invariant: the audit store is wired
        // into nothing except the composition this drive drives. Its default-configuration
        // surface is the **composed action recipe** (`wiring` aspect): the real
        // `AuditActionProvider` over a fresh temporary audit store, arm `audit.clear`, the
        // binding-mismatch re-prompt, confirm, the real clear running, the reconstruct, and the
        // composed default's facts (`servers=0`, `spawnsSubprocess=false`). No transport is
        // reachable — the module names only Foundation, OSLog and VoccaCore, which
        // `transport-prohibition` lints. See `ActionAuditDrive.swift`.
        let actionAudit = exerciseActionAudit()
        print("PROBE-ACTIONS\t\(actionAudit.report)")

        // `VoccaActions`' *other* real work — the MCP protocol layer — run rather than referenced.
        // The module coverage entry is satisfied by the audit drive above, which is precisely why
        // this one is needed: an entry says the module was reached, never that this half of it
        // ran, and the audit store's round trip says nothing about framing, negotiation,
        // discovery or annotation reading. A whole conversation is driven here over the shipped
        // `InMemoryMCPTransport` — initialize, tools/list, tools/call — which makes zero syscalls
        // by construction. It proves the protocol layer reaches no network name; it proves
        // NOTHING about a future stdio transport, which is D2 and invisible to this interposer.
        // See `MCPSessionDrive.swift`.
        let mcp = exerciseMCPSession()
        print("PROBE-MCP\t\(mcp.report)")

        // The intent voice path, run rather than referenced — the same shape as the drives
        // above, for the `intent-layer` composition the conversation wiring's closures used to
        // answer with `nil` alone. Five reports: the composed-recipe round trip over probe
        // doubles (PROBE-INTENT — the voice path's full trip through the gate, the card and the
        // audit reconstruct), the composed root's default facts (PROBE-INTENT-DEFAULT —
        // `intentResolved=0` as an effect of the composed `PhraseIntentResolver` with the
        // switch off, and the composed wiring's declared `spawnsSubprocess=false`), the seeded
        // phrase round trip (PROBE-INTENT-PHRASE), and the switch-on chain
        // (PROBE-INTENT-COMPOSITE) with its shell-filter-removed counterfactual
        // (PROBE-INTENT-COMPOSITE-UNFILTERED). Nothing spawns, connects or dials; the drive
        // composes its own roots over probe fakes for the round trips and reads the composed
        // root's slots for the default facts. See `IntentDrive.swift`.
        let intent = exerciseIntent(composedRoot: composedRoot)
        print("PROBE-INTENT\t\(intent.report)")
        print("PROBE-INTENT-DEFAULT\t\(intent.defaultReport)")
        print("PROBE-INTENT-PHRASE\t\(intent.phraseReport)")
        print("PROBE-INTENT-COMPOSITE\t\(intent.compositeReport)")
        print("PROBE-INTENT-COMPOSITE-UNFILTERED\t\(intent.compositeUnfilteredReport)")

        // The composed shell configuration, run rather than referenced — the same shape as
        // the drives above, for the slice whose provider **can** spawn: the composed
        // default's facts (`commands=0`, `spawnsSubprocess=false` — the D2 narrowed promise,
        // read off a wiring composed over an absent registry) and the seeded round trip over
        // a benign real `/bin/echo` command (arm → the argv-derived card sentence → confirm →
        // the real engine runs → the audit reconstructs, plus the dry-run row that never
        // invoked). This is the one drive in this function that starts a child — and the
        // child itself is invisible to the interposer (D2, recorded in the drive's own
        // documentation): the line proves the default cannot spawn, never that an enabled
        // command cannot egress. See `ShellDrive.swift`.
        let shell = exerciseShell()
        print("PROBE-SHELL\t\(shell.report)")

        // The composed coding-agent configuration, run rather than referenced — the same
        // shape as the shell drive above, for the `coding-agent-handoff` slice's second
        // route to a real child: the composed default's facts (`agents=0`,
        // `spawnsSubprocess=false` — the D2 narrowed promise, read off a wiring composed
        // over an absent registry) and the seeded round trip over a benign real `/bin/echo`
        // agent (arm → the outwardFacing card sentence → confirm → the real engine runs →
        // the audit reconstructs, plus the dry-run row that never invoked). This is the
        // second drive in this function that starts a child — and the child itself is
        // invisible to the interposer (D2, recorded in the drive's own documentation): the
        // line proves the default cannot spawn, never that an enabled agent cannot egress.
        // See `CodingAgentDrive.swift`.
        let codingAgent = exerciseCodingAgent()
        print("PROBE-CODING-AGENT\t\(codingAgent.report)")

        // `VoccaConversation`'s default-configuration surface, run rather than referenced — the
        // same shape as the drives above, for the module the `history-store` aspect adds. The
        // store is driven through a real load/record/reload/clear round trip over a temporary
        // directory — never the location a real install keeps its conversation — and the
        // report prints counts and booleans only, never the text. The witness it mints is
        // produced *by* the call, so the entry cannot outlive it. See `ConversationDrive.swift`.
        let conversation = exerciseConversation()
        print("PROBE-CONVERSATION\t\(conversation.report)")

        // The composed MCP configuration, run rather than referenced — the same shape as the
        // shell and coding-agent drives above, for the `mcp-intent-routing` slice's third wiring
        // whose provider could one day spawn: the composed default's facts (`servers=0`,
        // `spawnsSubprocess=false`, no launch, no provider — the D2 narrowed promise) and the
        // seeded round trip over an **in-memory** transport (a phrase resolved by the real
        // `PhraseIntentResolver` → the sentence-bound card → confirm → the tool called exactly
        // once on the wire → the audit reconstructs), plus the disabled-tool refusal and the
        // foreign-provider refusal. Unlike the shell and agent drives, this one starts **no child
        // at all** — the in-memory transport makes zero syscalls — so the line is a statement
        // about the composed MCP arm; a configured stdio server is exactly what the interposer
        // cannot see (D2, recorded in the drive's own documentation). See `MCPVoiceDrive.swift`.
        let mcpVoice = exerciseMCPVoice()
        print("PROBE-MCP-VOICE\t\(mcpVoice.report)")

        let placeholders: [Any.Type] = [
            session.moduleWitness,
            cycle.audioModuleWitness,
            VoccaHotkeyPlaceholder.self,
            cycle.asrModuleWitness,
            cycle.cleanupModuleWitness,
            injection.moduleWitness,
            usage.moduleWitness,
            speech.moduleWitness,
            turnLoop.moduleWitness,
            VoccaUIPlaceholder.self,
            converse.moduleWitness,
            context.moduleWitness,
            actionAudit.moduleWitness,
            mcp.moduleWitness,
            intent.moduleWitness,
            shell.moduleWitness,
            codingAgent.moduleWitness,
            conversation.moduleWitness,
            mcpVoice.moduleWitness,
        ]
        // `String(reflecting:)` on a metatype yields "ModuleName.TypeName", so each module name is
        // derived from the type itself rather than written out by hand. A module cannot be
        // reported as covered without a real type from it being referenced here.
        return placeholders.compactMap { placeholder in
            String(reflecting: placeholder).split(separator: ".").first.map(String.init)
        }
    }

    /// A stable spelling for an activation policy.
    ///
    /// Written out rather than derived from `String(describing:)` so the marker the test matches on
    /// is this package's own vocabulary and cannot change under it if Apple relabels the enum.
    private static func name(of policy: NSApplication.ActivationPolicy) -> String {
        switch policy {
        case .regular: return "regular"
        case .accessory: return "accessory"
        case .prohibited: return "prohibited"
        @unknown default: return "unknown"
        }
    }

    // MARK: - The positive-control paths

    /// Binds a `SOCK_STREAM` listener on `127.0.0.1` with a kernel-assigned port, then reaches it
    /// with `connect(2)`. Deterministic, DNS-free, and works offline — a positive control must
    /// never be able to fail because a network was unavailable.
    private static func exerciseDeliberateConnect() -> Bool {
        withLoopbackListener { destination in
            let clientFD = socket(AF_INET, SOCK_STREAM, 0)
            guard clientFD >= 0 else { return false }
            defer { close(clientFD) }
            return connect(clientFD, destination, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
        }
    }

    /// The same connection, made with `connectx(2)` instead.
    ///
    /// This mode exists because `connectx` — not `connect` — is the call `URLSession` and
    /// `Network.framework` actually reach the kernel through, which makes it the single most
    /// important hook in the interposer for real-world egress. Reaching it directly with a raw
    /// socket keeps the positive control DNS-free, offline-safe, and free of any CFNetwork
    /// linkage, so the coverage costs this package no networking surface.
    private static func exerciseDeliberateConnectx() -> Bool {
        withLoopbackListener { destination in
            let clientFD = socket(AF_INET, SOCK_STREAM, 0)
            guard clientFD >= 0 else { return false }
            defer { close(clientFD) }
            var endpoints = sa_endpoints_t()
            endpoints.sae_srcif = 0
            endpoints.sae_srcaddr = nil
            endpoints.sae_srcaddrlen = 0
            endpoints.sae_dstaddr = destination
            endpoints.sae_dstaddrlen = socklen_t(MemoryLayout<sockaddr_in>.size)
            return connectx(clientFD, &endpoints, 0, 0, nil, 0, nil, nil) == 0
        }
    }

    /// Stands up a loopback listener on a kernel-assigned port and hands `body` a pointer to its
    /// address, valid for the duration of the call.
    private static func withLoopbackListener(
        _ body: (UnsafePointer<sockaddr>) -> Bool
    ) -> Bool {
        let listenerFD = socket(AF_INET, SOCK_STREAM, 0)
        guard listenerFD >= 0 else { return false }
        defer { close(listenerFD) }

        var bindAddress = loopbackAddress(port: 0)
        let didBind = withUnsafePointer(to: &bindAddress) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(listenerFD, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        guard didBind, listen(listenerFD, 1) == 0 else { return false }

        var assigned = sockaddr_in()
        var assignedSize = socklen_t(MemoryLayout<sockaddr_in>.size)
        let didReadBack = withUnsafeMutablePointer(to: &assigned) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(listenerFD, $0, &assignedSize) == 0
            }
        }
        guard didReadBack else { return false }

        var destination = loopbackAddress(port: assigned.sin_port)
        return withUnsafePointer(to: &destination) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0) }
        }
    }

    /// `port` is in network byte order, matching `sockaddr_in.sin_port`.
    private static func loopbackAddress(port: in_port_t) -> sockaddr_in {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port
        address.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        return address
    }
}
