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

import CryptoKit
import Foundation
import XCTest

/// **The agent-auth-baseline invariant suite** (`agent-pins` spec acceptances 1-5): the
/// composed default's promises, the lint tables and the digests re-asserted — deliberately, as
/// tests — with the baseline environment (`ShellExecutor.Configuration.baselineEnvironment`),
/// the provider baseline parameters (`CodingAgentProvider`/`ShellProvider`), the wired HOME at
/// the composition root (`AppBootstrap`, `baselineEnvironment: ["HOME": NSHomeDirectory()]`)
/// and the auth hints (`KnownAgentPresets.authHint`) in the tree.
///
/// ## What each leg is
///
/// This aspect is the invariant half: it asserts the *non-change*. The suite ships **no new
/// probe drive** (the post-condition is unchanged) and **modifies nothing** — if a pin fails,
/// the aspect that moved the thing it pins fixes it, never this file.
///
/// - Acceptance 1 runs the **real probe** in `defaultConfiguration` mode under the interposer
///   (the `ZeroNetworkTests` drive shape) and asserts the `PROBE-CODING-AGENT` line is
///   verbatim-unchanged — `agents=0 spawnsSubprocess=false` and the whole seeded round trip
///   still reported exactly as `ZeroNetworkTests.expectedCodingAgentLifecycle` pins it. The
///   probe's drives keep the DEFAULT `[:]` baseline (the recorded posture): the composed
///   default's facts are about the configuration — zero agents, no spawn — and the seeded
///   round trips run `/bin/echo`, a child that needs no HOME, so the wired value changes
///   nothing the report observes.
/// - Acceptance 2 re-asserts the lint tables' **current state** — the transport permitted set
///   is still exactly the two reviewed entries, the FileManager seam table still names exactly
///   the eight seams, Family A's seven families and Family B's single minting file are
///   unchanged, and the `policy:` parameter still has no default with every one of its 96 call
///   sites supplying one. The scans themselves are the lint suites' own tests
///   (`ActionTransportProhibitionTests`, `InjectionSeamBoundaryTests`,
///   `ActionSeamBoundaryTests`), which run in this same full-suite run; this leg pins the state
///   they enforce so a change to either side fails here first, in review.
/// - Acceptance 3 recomputes the three G5 digests and asserts the dictation pair is unchanged
///   and `AppBootstrap.swift` holds the latest wiring REFACTOR's re-anchored literal
///   (`4e50ab8d…` → `bc2ce1fd…`, computed with `shasum -a 256`, never edited-to-match) — and
///   that **every existing pin site carries the same literal**: the `reply-text-rendering`
///   wiring unit changed the composition root, so this suite's across-the-sites leg reads the
///   literal back out of the five sibling pin sites, and a site that drifted to a different
///   value fails here rather than silently.
/// - Acceptance 4 is the **module-coverage cross-check** read again: the exercised-module set
///   (the probe's `PROBE-MODULES` line) must equal the set the cross-check derives from the
///   manifest and the `Sources/` listing — the same twelve library modules. The unit added no
///   module files: every change rode existing files (`ShellExecutor`,
///   `CodingAgentProvider`, `ShellProvider`, `AppBootstrap`, the Actions-tab files,
///   `KnownAgentPresets`), so the derived set is unchanged and this leg proves it.
/// - Acceptance 5 runs the zero-network default-configuration drive with the baseline wired
///   and asserts the interposer saw nothing: the wired value is a `Dictionary` merged into
///   the *environment of a child*, and the composed default never spawns that child — the
///   baseline is a value, not a call, so the default's zero-call promise is intact.
///
/// ## What is honest about a pins suite
///
/// The tree is expected to be green on every leg the day this lands: the composed default did
/// not move, the lints did not widen, the digests did not change. A green run here is the
/// result, not a failure to be manufactured — the value is that a *future* edit to any of the
/// pinned things now fails in review with a named leg.
final class AuthBaselineInvariantTests: XCTestCase {

    // MARK: - Acceptance 1: the PROBE-CODING-AGENT line is verbatim-unchanged

    /// The `ZeroNetworkTests.expectedCodingAgentLifecycle` literal, mirrored here because that
    /// constant is file-private. This mirror is the point, not a weakness: if the probe's line
    /// ever changes, the zero-network suite's own constant and this literal must both move in
    /// review — a change to one side alone fails here.
    private static let expectedCodingAgentLifecycle =
        "store=real store.location=temporary store.isDefaultLocation=false agents=0 "
        + "spawnsSubprocess=false seeded=1 card=yes invoked=1 "
        + "decisions=refused,confirmed,dryRun ordinals=1-3 binding=matched"

    /// The `ZeroNetworkTests.expectedMCPVoiceLifecycle` literal, mirrored for the reason the
    /// coding-agent mirror above gives: the composed default's MCP line must move in review on
    /// both sides together. The MCP routing is composed behind the root's `mcpWiring` slot and
    /// the round trip runs over an in-memory transport, so the default's facts are unchanged.
    private static let expectedMCPVoiceLifecycle =
        "store=real store.location=temporary store.isDefaultLocation=false servers=0 "
        + "spawnsSubprocess=false launched=0 providers=0 seeded=1 tools=2 card=yes invoked=1 "
        + "decisions=refused,confirmed ordinals=1-2 binding=matched disabledRefused=1 "
        + "foreignRefused=1"

    /// Raised when the probe's report cannot be parsed meaningfully, so that reading nothing is
    /// a failure rather than a pass.
    private enum ProbeReportError: Error, CustomStringConvertible {
        case lineNotParseable(String)
        case repeatedField(String)
        case missingField(String, present: [String])

        var description: String {
            switch self {
            case .lineNotParseable(let fragment):
                return "the report line is not a sequence of `key=value` fields: '\(fragment)'"
            case .repeatedField(let key):
                return "the report line names '\(key)' twice — one of the two would be dropped"
            case .missingField(let key, let present):
                return "the report line no longer reports '\(key)'. Present: "
                    + present.joined(separator: ", ")
            }
        }
    }

    /// Raised when a pin file's literal cannot be extracted, so that a failed extraction is a
    /// failure rather than an empty table read as compliance.
    private enum PinFileError: Error, CustomStringConvertible {
        case markerMissing(marker: String, file: String)
        case openingBracketMissing(marker: String, file: String)
        case unbalancedBrackets(marker: String, file: String)
        case appBootstrapDigestMissing(file: String)

        var description: String {
            switch self {
            case .markerMissing(let marker, let file):
                return "\(file) no longer declares '\(marker)' — the pin reads the literal "
                    + "this marker names; a renamed constant is a reviewed edit, never a "
                    + "silent rename"
            case .openingBracketMissing(let marker, let file):
                return "\(file) declares '\(marker)' without a bracket literal — the pin "
                    + "cannot read a table that is not spelled as one"
            case .unbalancedBrackets(let marker, let file):
                return "\(file)'s '\(marker)' literal does not balance within the file — a "
                    + "truncated table read as compliant is the one way this pin could lie"
            case .appBootstrapDigestMissing(let file):
                return "\(file) no longer pairs 'Sources/VoccaBootstrap/AppBootstrap.swift' "
                    + "with a 64-hex digest literal — the across-the-sites leg cannot read a "
                    + "site that stopped spelling its pin as a tuple"
            }
        }
    }

    /// **Acceptance 1 — the PROBE-CODING-AGENT line is verbatim-unchanged with the baseline
    /// in the tree.** Runs the real probe under the interposer (the
    /// `ZeroNetworkTests` drive shape — same three preconditions, same accessor), compares the
    /// whole line against the pinned literal, and reads the two composed-default facts back
    /// field by field: `agents=0` (an absent registry is the empty registry) and
    /// `spawnsSubprocess=false` (the D2 narrowed promise, declared for the configuration).
    ///
    /// The probe's drives keep the DEFAULT `[:]` baseline (the recorded posture): the composed
    /// default's facts are about the configuration — zero agents, no spawn — and the seeded
    /// round trips run `/bin/echo`, a child that needs no HOME, so a temp HOME would change
    /// nothing the report observes.
    func testTheProbeCodingAgentLineIsVerbatimUnchangedWithTheBaselineInTheTree() throws {
        let observation = try runProbe(mode: .defaultConfiguration)

        let payload = try XCTUnwrap(
            agentPayload(of: observation),
            """
            The probe did not report the PROBE-CODING-AGENT line at all. Either \
            VoccaNetworkProbe.exerciseCodingAgent() was deleted from the default-configuration \
            path — which puts the agent composition's round trip outside the zero-network \
            invariant — or the drive never ran. Do not fix this by deleting the assertion; the \
            line must stay, verbatim.
            \(observation.diagnosticSummary)
            """)
        XCTAssertEqual(
            payload, Self.expectedCodingAgentLifecycle,
            """
            The PROBE-CODING-AGENT line is no longer verbatim-unchanged.
              expected: \(Self.expectedCodingAgentLifecycle)
              observed: \(payload)
            The composed default's promises must not move with the baseline environment, the \
            provider parameters and the wired HOME in the tree — if the drive's report changed \
            deliberately, re-anchor this literal and ZeroNetworkTests' own constant in the \
            same reviewed edit, never edited-to-match.
            """)

        let fields = try parseFields(of: payload)
        func value(_ key: String) throws -> String {
            guard let found = fields[key] else {
                throw ProbeReportError.missingField(key, present: fields.keys.sorted())
            }
            return found
        }
        XCTAssertEqual(
            try value("agents"), "0",
            "the composed default still reads zero agents — an absent coding-agents.json is "
                + "the empty registry, and the D2 promise ('no child by default') is intact")
        XCTAssertEqual(
            try value("spawnsSubprocess"), "false",
            "the composed default still declares it spawns no child — the wiring's declared "
                + "fact, folded into the probe line, not commented")
    }

    /// **Acceptance 1b — the PROBE-MCP-VOICE line is verbatim-unchanged with the unit's files in
    /// the tree.** The composed MCP arm's own composed-default facts (`servers=0`,
    /// `spawnsSubprocess=false`, no launch) and its in-memory round trip, read off the real probe
    /// under the interposer (the `ZeroNetworkTests` drive shape — same preconditions, same
    /// accessor), compared whole against the pinned literal and read back field by field. The MCP
    /// routing is composed behind the root's `mcpWiring` slot and the round trip's transport is
    /// in-memory, so nothing here can reach the network or a child and the line must read exactly
    /// as it did.
    func testTheProbeMCPVoiceLineIsVerbatimUnchangedWithTheUnitInTheTree() throws {
        let observation = try runProbe(mode: .defaultConfiguration)

        let payload = try XCTUnwrap(
            mcpVoicePayload(of: observation),
            """
            The probe did not report the PROBE-MCP-VOICE line at all. Either \
            VoccaNetworkProbe.exerciseMCPVoice() was deleted from the default-configuration \
            path — which puts the MCP composition's round trip outside the zero-network \
            invariant — or the drive never ran. Do not fix this by deleting the assertion; the \
            line must stay, verbatim.
            \(observation.diagnosticSummary)
            """)
        XCTAssertEqual(
            payload, Self.expectedMCPVoiceLifecycle,
            """
            The PROBE-MCP-VOICE line is no longer verbatim-unchanged.
              expected: \(Self.expectedMCPVoiceLifecycle)
              observed: \(payload)
            The composed default's promises must not move with the MCP routing in the tree — if \
            the drive's report changed deliberately, re-anchor this literal and ZeroNetworkTests' \
            own constant in the same reviewed edit, never edited-to-match.
            """)

        let fields = try parseFields(of: payload)
        func value(_ key: String) throws -> String {
            guard let found = fields[key] else {
                throw ProbeReportError.missingField(key, present: fields.keys.sorted())
            }
            return found
        }
        XCTAssertEqual(
            try value("servers"), "0",
            "the composed default still reads zero configured servers — an absent "
                + "action-config.json is the empty config, and the D2 promise "
                + "('no child by default') is intact")
        XCTAssertEqual(
            try value("spawnsSubprocess"), "false",
            "the composed default still declares it spawns no child (the MCP routing adds none) — "
                + "the wiring's declared fact, folded into the probe line, not commented")
    }

    // MARK: - Acceptance 2: the lint immobilities

    /// **Acceptance 2a — the transport permitted set is still exactly the two reviewed
    /// entries.** The `ActionTransportProhibitionTests` table, read as the **current state of
    /// the pin file itself**: the set literal is extracted from the suite's source and must
    /// hold exactly the stdio transport and the shell executor, nothing else. The scan itself
    /// is that suite's own test; this leg pins the state it enforces — a third entry, a
    /// retyped path or a renamed constant is now a reviewed edit that fails here first.
    func testTheTransportPermittedSetStillNamesExactlyTheTwoReviewedEntries() throws {
        let source = try pinFileSource("ActionTransportProhibitionTests.swift")
        let body = try bracketBody(
            of: source, after: "filesPermittedToNameATransport",
            file: "ActionTransportProhibitionTests.swift")
        let entries = Set(quotedStrings(in: body))
        XCTAssertEqual(
            entries,
            [
                "VoccaActions/MCP/StdioMCPTransport.swift",
                "VoccaActions/Execution/ShellExecutor.swift",
            ],
            """
            the transport prohibition's permitted set must be exactly the two reviewed entries \
            — the stdio transport and the shell executor. The baseline is a value merged into \
            the environment of a child the default never spawns — it added no spawn, so nothing \
            for this lint to see; a third entry means a spawn moved somewhere this lint (and \
            this pin) must name in review, with the D2 answer the entry owes. Read off the pin \
            file's own literal: \(body).
            """)
    }

    /// **Acceptance 2b — the FileManager seam table still names exactly the ten seams.**
    /// The `InjectionSeamBoundaryTests` table, read as the current state of the pin file
    /// itself: the dictionary literal's keys must be exactly the ten shipped seams. The
    /// per-module scans are that suite's own tests; this leg pins the exact set — a tenth
    /// seam, a renamed seam or a row that moved without its seam fails here first.
    func testTheFileManagerSeamTableStillNamesExactlyTheTenSeams() throws {
        let source = try pinFileSource("InjectionSeamBoundaryTests.swift")
        let body = try bracketBody(
            of: source, after: "filesPermittedToNameFileManagerIdentifiersBySeam",
            file: "InjectionSeamBoundaryTests.swift")
        let keys = Set(dictionaryKeys(in: body))
        XCTAssertEqual(
            keys,
            [
                "journal", "dictionary", "config", "strategy", "usage", "consent", "actions",
                "action-config", "conversation", "skills",
            ],
            """
            the FileManager seam table must name exactly the ten shipped seams: journal, \
            dictionary, config, strategy, usage, consent, actions, action-config, conversation. \
            The `history-store` unit's ninth seam (conversation, VoccaConversation) is the \
            reviewed widening this pin expects; a tenth would be the next reviewed act, never a \
            silent addition. Read off the pin file's own literal: \(body).
            """)
    }

    /// **Acceptance 2c — Family A's seven families and Family B's single minting file are
    /// unchanged.** The `ActionSeamBoundaryTests` tables, read as the current state of the
    /// pin file itself: the families table's `name:` entries must be exactly the seven action
    /// families and the forgery guard's permitted set must hold exactly the one gate file
    /// under `Sources/` (never a `Tests/` file). The scans are that suite's own tests; this
    /// leg pins the state.
    func testTheActionFamiliesAndForgeryGuardAreUnchanged() throws {
        let seamSource = try pinFileSource("ActionSeamBoundaryTests.swift")

        let familiesBody = try bracketBody(
            of: seamSource, after: "families: [(name: String, permitted: Set<String>)]",
            file: "ActionSeamBoundaryTests.swift")
        let familyNames = Set(familyNameValues(in: familiesBody))
        XCTAssertEqual(
            familyNames,
            [
                "ActionProvider", "ActionInvocation", "ActionSummary", "ActionOutcome",
                "ActionConfirmation", "BlastRadius", "NullActionProvider",
            ],
            """
            Family A must confine exactly the seven action families. The agent-auth-baseline \
            files decide nothing new over the action vocabulary (the providers gained \
            constructor parameters, not files — both are rows the tables already name; the \
            executor gained a field on a configuration type the shell family already permits) \
            — a new family or a renamed one is a reviewed widening, never a silent addition. \
            Read off the pin file's own literal: \(familiesBody).
            """)

        let constructionBody = try bracketBody(
            of: seamSource, after: "filesPermittedToConstructAConfirmation",
            file: "ActionSeamBoundaryTests.swift")
        let mintingFiles = Set(quotedStrings(in: constructionBody))
        XCTAssertEqual(
            mintingFiles,
            ["Sources/VoccaCore/Actions/ActionGate.swift"],
            """
            Family B must still permit exactly the one confirmation-minting file: the gate. A \
            second minting site is a second place that decides an action may act, and the \
            structural refusal is only structural while there is a single door. Read off the \
            pin file's own literal: \(constructionBody).
            """)
    }

    /// **Acceptance 2d — the `policy:` parameter still has no default, and the 96 call sites
    /// that submit to the gate are unchanged: every one of them supplies the argument.** The
    /// `ActionSeamBoundaryTests` scan shape, read as the current state of the tree itself:
    /// the gate's declaration spells `policy: ActionRadiusPolicy` with no `=` default (the F2
    /// fail-open default stays removed), and every `ActionGate.submit(` call under
    /// `Sources/` and `Tests/` — counted, exactly 96 — still names `policy:` explicitly. The
    /// scan itself is that suite's own test; this leg pins the count so a call site added
    /// without the argument — or a silent removal of the argument at a site — fails here
    /// first, in review.
    func testThePolicyParameterStillHasNoDefaultAndTheCallSitesAreUnchanged() throws {
        let root = try PackageRootLocator.find(from: #filePath)
        let gate = try String(
            contentsOf: root.appendingPathComponent("Sources/VoccaCore/Actions/ActionGate.swift"),
            encoding: .utf8)
        let declaration = SwiftSourceScanner.stripComments(from: gate)
        XCTAssertTrue(
            declaration.contains("policy: ActionRadiusPolicy"),
            "the gate must still spell the policy parameter this way, or this pin watches "
                + "nothing")
        XCTAssertNil(
            declaration.range(
                of: "policy:\\s*ActionRadiusPolicy\\s*=", options: .regularExpression),
            """
            the policy parameter has regained a default — the one argument whose default \
            would GRANT rather than withhold. It was removed because a caller who forgot to \
            ask was not asking; pass `.none` explicitly where trusting the provider is what \
            you mean.
            """)

        var scannedCalls = 0
        var offenders: [String] = []
        for scanRoot in [root.appendingPathComponent("Sources"), root.appendingPathComponent("Tests")]
        {
            let files = SwiftSourceScanner.swiftFiles(under: scanRoot)
            guard !files.isEmpty else {
                throw ProbeReportError.lineNotParseable(
                    "no Swift files under \(scanRoot.path) — the call-site scan is vacuous")
            }
            for file in files {
                let relative = String(file.path.dropFirst(root.path.count + 1))
                let source = try String(contentsOf: file, encoding: .utf8)
                for call in Self.submitCalls(inSource: source) {
                    scannedCalls += 1
                    guard let call else {
                        offenders.append("\(relative): a call did not balance within the scan")
                        continue
                    }
                    guard !call.contains("policy:") else { continue }
                    offenders.append("\(relative): \(call.split(separator: "\n").first ?? "").")
                }
            }
        }

        XCTAssertGreaterThan(
            scannedCalls, 10,
            "vacuity guard: the scan must have found real call sites — a scan that found none "
                + "would report every call compliant forever")
        XCTAssertEqual(
            scannedCalls, 96,
            """
            the gate's call sites are no longer 96 — the count moved to \(scannedCalls). A \
            new submit site (or a removed one) is a reviewed edit; the agent-auth-baseline \
            changes added none (the providers are constructed, never submitted to, by the \
            baseline wiring). This pin and ActionSeamBoundaryTests' own scan must move \
            together in review.
            """)
        XCTAssertTrue(
            offenders.isEmpty,
            """
            these call sites submit to the gate without naming a local radius policy: \
            \(offenders.sorted()).
            Supply one. `.none` is a legitimate answer and means the provider's claim stands \
            unraised; what is not legitimate is arriving at it by omission.
            """)
    }

    // MARK: - Acceptance 3: the G5 digests

    /// **Acceptance 3 — the dictation digests are unchanged, `AppBootstrap.swift` holds the
    /// wiring REFACTOR's re-anchored literal, and every existing pin site carries the same
    /// literal.** SHA-256 (CryptoKit, the house pattern) of the three files, asserted against
    /// the same literals `TurnTakingComposedAcceptanceTests.testTheDictationPathIsByteForByteUntouched`,
    /// `AgentPresetsInvariantTests`, `SpokenTaskInvariantTests`, `ActiveProjectInvariantTests`
    /// and `WiringBaselineTests` pin — the pin read again, deliberately, with the converse
    /// reply sink wired in the tree. The two dictation files are byte-for-byte untouched; the
    /// composition root carries the re-anchor `4e50ab8d…` → `bc2ce1fd…` (computed with
    /// `shasum -a 256` on 2026-10-03 by the `reply-text-rendering` wiring REFACTOR, never
    /// edited-to-match), and the across-the-sites leg reads the AppBootstrap literal back out
    /// of all five pin sites — a site that drifted to a different value fails here rather than
    /// silently.
    ///
    /// Re-anchored once more, deliberately, on 2026-10-04 by `composite-intent-resolver`
    /// (`bc2ce1fd…` → `d46fd928…` → `a0dae00b…` — two re-anchors in one unit, the second
    /// when the keyword leg's exclusion widened to the coding-agent provider; each computed
    /// with `shasum -a 256` after the unit's last
    /// composition-root edit, never edited-to-match): the composition root composes the
    /// per-turn resolver provider over the `keywordFallback` switch. The two dictation
    /// digests are unchanged.
    ///
    /// Re-anchored once more, deliberately, on 2026-10-08 by `converse-intent-wiring`
    /// (`a0dae00b…` → `bfeed81f…` — one re-anchor, computed with `shasum -a 256` after the
    /// unit's only composition-root edit, never edited-to-match): `configure` passes the
    /// intent provider and action handler, built by `composeConverseIntentClosures`, to
    /// `composeConverseWiring`. The two dictation digests are unchanged.
    ///
    /// Re-anchored once more, deliberately, on 2026-10-10 by `intent-provider-routing`
    /// (`bfeed81f…` → `8110b86e…` — one re-anchor, computed with `shasum -a 256` after the
    /// unit's last composition-root edit, never edited-to-match): `configure` stores the
    /// router (`routeIntentWiring`) in `root.intentWiring`, the agent launch task stores the
    /// agent intent wiring, and the slot comments describe the shipped routing. The two
    /// dictation digests are unchanged.
    /// Re-anchored once more, deliberately, on 2026-10-11 by the `turn-history`
    /// `conversation-surface` REFACTOR (`8110b86e…` → `820ffdb2…` — one re-anchor, computed
    /// with `shasum -a 256` after the unit's single composition-root edit, never
    /// edited-to-match): the conversation surface wired at the root — the store, its
    /// `onChange` fold into the menu conditions, the driver's recorder, the two Settings
    /// bindings, the menu's forget row, and the call-site forward of both conditions
    /// (finding F1, the C12 kill row's restored rendering). The two dictation digests are
    /// unchanged.
    func testTheDictationDigestsAreUnchangedAndEveryPinSiteCarriesTheReanchoredLiteral() throws {
        let root = try PackageRootLocator.find(from: #filePath)
        let pinned: [(file: String, digest: String)] = [
            (
                "Sources/VoccaCore/SessionMachine.swift",
                "1baeb2de2c45149746468bfef49862a08279008d3d2f305be892122d5727537e"
            ),
            (
                "Sources/VoccaCore/DictationPipeline.swift",
                "1a39fd1b727c33c01975c08258d44cf6d18631eb773db074d4ebda4274998f24"
            ),
            (
                "Sources/VoccaBootstrap/AppBootstrap.swift",
                "717ca0bb6a50bb7aef81908cd9c07ee5f2c96640094e986b7126d90f31ce84b4"
            ),
        ]
        XCTAssertFalse(pinned.isEmpty, "vacuity guard: the pin must name the files it pins")
        for (file, expected) in pinned {
            let data = try Data(contentsOf: root.appendingPathComponent(file))
            let actual = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            XCTAssertEqual(
                actual, expected,
                """
                \(file) changed byte-for-byte since the barge-in-loop aspect pinned it. The \
                dictation path must stay untouched by the agent-auth-baseline unit; if the \
                change is a deliberate edit, recompute the digest and re-anchor the pin in \
                review — it must never be edited to match a moved tree.
                """)
        }

        // The across-the-sites leg: every existing pin site must carry the same AppBootstrap
        // literal this suite asserts — the composition root changed under the wiring REFACTOR,
        // and each site was re-anchored in that same reviewed edit. A site carrying a
        // different value means the re-anchor missed it.
        let appBootstrapDigest = pinned[2].digest
        for site in [
            "TurnTakingComposedAcceptanceTests.swift",
            "AgentPresetsInvariantTests.swift",
            "SpokenTaskInvariantTests.swift",
            "ActiveProjectInvariantTests.swift",
            "WiringBaselineTests.swift",
        ] {
            let extracted = try appBootstrapDigestLiteral(in: try pinFileSource(site), file: site)
            XCTAssertEqual(
                extracted, appBootstrapDigest,
                """
                \(site) pins a different AppBootstrap digest than the tree holds. All five \
                sites were re-anchored together by the wiring REFACTOR (\(appBootstrapDigest)); \
                a drifted site hides a drift in the composition root from half the pins. \
                Re-anchor it to the same reviewed literal — never edited-to-match.
                """)
        }
    }

    // MARK: - Acceptance 4: the module-coverage cross-check

    /// **Acceptance 4 — the module-coverage cross-check is green with the baseline in the
    /// tree: no new module files.** The cross-check
    /// (`ZeroNetworkTests.testDefaultConfigurationMakesZeroNetworkConnections`'s final
    /// assertion) derives the required set from the manifest and the `Sources/` listing —
    /// every module directory ∪ every drivable target, minus the non-drivable kinds, minus
    /// only the exclusions the manifest justifies (`VoccaNetworkProbe`,
    /// `CVoccaNetworkInterposer` — each re-asserted to exist and not to ship). This leg
    /// recomputes that set the same way, pins it to the thirteen library modules (the
    /// `history-store` aspect's `VoccaConversation` joined the set, driven by the probe's
    /// conversation drive, beside edits to files inside covered
    /// modules and `VoccaNetworkProbe` drives that were already in the excluded probe),
    /// and re-asserts the cross-check's own equality against what the probe actually reported
    /// driving.
    func testTheModuleCoverageCrossCheckStillCoversEveryModuleWithNoNewModuleFiles() throws {
        let observation = try runProbe(mode: .defaultConfiguration)
        let root = try PackageRootLocator.find(from: #filePath)
        let manifest = try PackageManifest.load(packageRoot: root)

        let candidates = try sourceDirectories().union(manifest.drivableTargetNames)
        let exclusions: Set<String> = ["VoccaNetworkProbe", "CVoccaNetworkInterposer"]
        for exclusion in exclusions.sorted() {
            XCTAssertNotNil(
                manifest.targets[exclusion],
                "coverage exclusion '\(exclusion)' is not a target in this package — a stale "
                    + "name here excludes nothing")
            XCTAssertFalse(
                manifest.shippingTargets.contains(exclusion),
                """
                coverage exclusion '\(exclusion)' is no longer justified: the manifest says it \
                is reachable from a product this package ships, so the probe must drive it. \
                Drive it from VoccaNetworkProbe.exerciseDefaultConfiguration() instead of \
                excluding it.
                """)
        }
        let required =
            candidates
            .subtracting(manifest.nonDrivableTargetNames)
            .subtracting(exclusions)
        XCTAssertFalse(
            required.isEmpty,
            "the required module set is empty — the cross-check would be asserting against "
                + "nothing")

        // The module set: the thirteen library modules. The `history-store` aspect's
        // `VoccaConversation` joined it, driven by the probe's conversation drive; the unit's
        // own edits all landed inside covered modules, so a *further* new module directory
        // under Sources/ would appear here — read off the tree.
        let shippedModules: Set<String> = [
            "VoccaCore", "VoccaAudio", "VoccaHotkey", "VoccaASR", "VoccaText",
            "VoccaInject", "VoccaSpeech", "VoccaContext", "VoccaActions", "VoccaUI",
            "VoccaUsage", "VoccaConversation", "VoccaBootstrap",
        ]
        XCTAssertEqual(
            shippedModules.count, 13,
            "the pinned module set must be exactly the thirteen library modules — the vacuity "
                + "guard that keeps this pin watching something")
        XCTAssertEqual(
            required, shippedModules,
            """
            The module set the cross-check derives is no longer the thirteen library modules. \
            Got \(required.sorted()). A module added to this package must be driven by the \
            probe's default-configuration path (a reviewed edit to VoccaNetworkProbe), never \
            excluded silently — and one removed must be removed here too.
            """)

        // The cross-check's own equality, re-asserted: what the probe reported driving is
        // exactly the required set — the cross-check test itself stays green.
        XCTAssertEqual(
            observation.reportedModules, required,
            """
            The probe's default-configuration path does not cover every module in this package.
              never driven by the probe: \(required.subtracting(observation.reportedModules).sorted())
              reported but not a module: \(observation.reportedModules.subtracting(required).sorted())
            A module the probe never reaches is a module the zero-network invariant says \
            nothing about.
            \(observation.diagnosticSummary)
            """)
    }

    // MARK: - Acceptance 5: the zero-network default configuration with the baseline wired

    /// **Acceptance 5 — the zero-network default-configuration test passes with the baseline
    /// wired.** The composed root now passes `baselineEnvironment: ["HOME": NSHomeDirectory()]`
    /// into both provider constructions — a `Dictionary` merged into the environment of a
    /// child, and the composed default never spawns that child (`agents=0`,
    /// `spawnsSubprocess=false`). A wired baseline is therefore a value, not a call: the
    /// interposer never sees a call from it. This leg drives the real probe under the
    /// interposer and asserts the same two zeroes the release blocker asserts, plus the
    /// composed root actually ran (the observed `.accessory` activation policy —
    /// `configure(_:)` was called, so the composition that carries the wired baseline is the
    /// one being watched).
    func testTheZeroNetworkDefaultConfigurationStillMakesZeroCallsWithTheBaselineWired()
        throws
    {
        let observation = try runProbe(mode: .defaultConfiguration)

        XCTAssertEqual(
            observation.networkConnectionCount, 0,
            """
            Vocca's default configuration must make zero network calls with the baseline \
            wired. The probe contacted:
            \(observation.networkConnectionDescriptions.joined(separator: "\n"))
            The baseline is a value in the environment of a child the default never spawns — \
            it is not a call. Fix the code. Do not weaken this test.
            \(observation.diagnosticSummary)
            """)
        XCTAssertEqual(
            observation.nameResolutionCount, 0,
            """
            Vocca's default configuration must resolve no hostnames with the baseline wired. \
            The probe resolved:
            \(observation.nameResolutionDescriptions.joined(separator: "\n"))
            Fix the code. Do not weaken this test.
            \(observation.diagnosticSummary)
            """)
        XCTAssertEqual(
            observation.reportedActivationPolicy, "accessory",
            """
            The probe did not observe Vocca's start-up leaving the application in the \
            .accessory activation policy (saw: \(observation.reportedActivationPolicy ?? "no report at all")).
            Either AppBootstrap.configure(_:) was not called on the default-configuration path \
            — in which case the composition that now carries the wired baseline was never \
            exercised under the interposer — or it no longer sets the policy.
            \(observation.diagnosticSummary)
            """)
    }

    // MARK: - Fixtures and plumbing

    /// Reads one pin file's source from `Tests/HarnessTests/`, comments stripped — the
    /// "read the existing pins" leg: acceptance 2 asserts the lint tables' current state by
    /// extracting the literals from the very files whose tests enforce them.
    private func pinFileSource(_ name: String) throws -> String {
        let root = try PackageRootLocator.find(from: #filePath)
        let source = try String(
            contentsOf: root.appendingPathComponent("Tests/HarnessTests/\(name)"),
            encoding: .utf8)
        return SwiftSourceScanner.stripComments(from: source)
    }

    /// The body of the first bracket-delimited literal at or after `marker` in `source`.
    ///
    /// Balanced over `[`/`]` with quoted strings skipped, so a `]` inside a string cannot end
    /// the literal early. Fails loudly when the marker is absent or the brackets never
    /// balance — a renamed constant in a pin file is a reviewed edit, and a failed extraction
    /// must not read as an empty table.
    private func bracketBody(of source: String, after marker: String, file: String) throws
        -> String
    {
        guard let markerRange = source.range(of: marker) else {
            throw PinFileError.markerMissing(marker: marker, file: file)
        }
        guard let equals = source[markerRange.upperBound...].firstIndex(of: "=") else {
            throw PinFileError.openingBracketMissing(marker: marker, file: file)
        }
        guard let opening = source[source.index(after: equals)...].firstIndex(of: "[") else {
            throw PinFileError.openingBracketMissing(marker: marker, file: file)
        }
        let characters = Array(source)
        let start = source.distance(from: source.startIndex, to: opening) + 1
        var depth = 1
        var cursor = start
        var inString = false
        while cursor < characters.count {
            let character = characters[cursor]
            if inString {
                if character == "\"" { inString = false }
            } else if character == "\"" {
                inString = true
            } else if character == "[" {
                depth += 1
            } else if character == "]" {
                depth -= 1
                if depth == 0 {
                    return String(characters[start..<cursor])
                }
            }
            cursor += 1
        }
        throw PinFileError.unbalancedBrackets(marker: marker, file: file)
    }

    /// Every quoted string in `body`, contents without the quotes, in order.
    private func quotedStrings(in body: String) -> [String] {
        let pattern = #""([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(body.startIndex..<body.endIndex, in: body)
        return regex.matches(in: body, range: range).compactMap { match in
            Range(match.range(at: 1), in: body).map { String(body[$0]) }
        }
    }

    /// The keys of a dictionary literal — every `"key":` spelling in `body`.
    private func dictionaryKeys(in body: String) -> [String] {
        let pattern = #""([^"]+)"\s*:"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(body.startIndex..<body.endIndex, in: body)
        return regex.matches(in: body, range: range).compactMap { match in
            Range(match.range(at: 1), in: body).map { String(body[$0]) }
        }
    }

    /// The family names of the action-seam table — every `name: "X"` spelling in `body`.
    private func familyNameValues(in body: String) -> [String] {
        let pattern = #"name:\s*"([^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(body.startIndex..<body.endIndex, in: body)
        return regex.matches(in: body, range: range).compactMap { match in
            Range(match.range(at: 1), in: body).map { String(body[$0]) }
        }
    }

    /// The AppBootstrap digest a pin site's `pinned` array carries — every
    /// `"Sources/VoccaBootstrap/AppBootstrap.swift", "<64 hex>"` pairing in `source`.
    ///
    /// Each of the five sites spells its G5 pin as a `(file: String, digest: String)` tuple
    /// array; this extraction reads the AppBootstrap row's digest out of that spelling. A
    /// site that stops spelling its pin as a tuple (or drops the AppBootstrap row) fails the
    /// extraction rather than passing the across-the-sites leg vacuously.
    private func appBootstrapDigestLiteral(in source: String, file: String) throws -> String {
        let pattern = #""Sources/VoccaBootstrap/AppBootstrap\.swift",\s*"([0-9a-f]{64})""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            throw PinFileError.appBootstrapDigestMissing(file: file)
        }
        let range = NSRange(source.startIndex..<source.endIndex, in: source)
        guard
            let match = regex.firstMatch(in: source, range: range),
            let digestRange = Range(match.range(at: 1), in: source)
        else {
            throw PinFileError.appBootstrapDigestMissing(file: file)
        }
        return String(source[digestRange])
    }

    /// The argument text of every `ActionGate.submit(` call in `source`, comments removed
    /// first — the `ActionSeamBoundaryTests.submitCalls(inSource:)` shape, spelled locally so
    /// the call-site count leg reads the tree with the same scanner the seam suite trusts.
    private static func submitCalls(inSource source: String) -> [String?] {
        let code = Array(SwiftSourceScanner.stripComments(from: source))
        let marker = Array("ActionGate" + ".submit(")
        var calls: [String?] = []
        var index = 0
        while index + marker.count <= code.count {
            guard code[index..<(index + marker.count)].elementsEqual(marker) else {
                index += 1
                continue
            }
            let argumentsBegin = index + marker.count
            var cursor = argumentsBegin
            var depth = 1
            var inString = false
            var escaped = false
            var captured: String?
            let limit = min(code.count, argumentsBegin + 2000)
            while cursor < limit {
                let character = code[cursor]
                if inString {
                    if escaped {
                        escaped = false
                    } else if character == "\\" {
                        escaped = true
                    } else if character == "\"" {
                        inString = false
                    }
                } else if character == "\"" {
                    inString = true
                } else if character == "(" || character == "[" {
                    depth += 1
                } else if character == ")" || character == "]" {
                    depth -= 1
                    if depth == 0 {
                        captured = String(code[argumentsBegin..<cursor])
                        break
                    }
                }
                cursor += 1
            }
            calls.append(captured)
            index = max(cursor, argumentsBegin)
        }
        return calls
    }

    /// Every directory directly under `Sources/`, whatever it is called — the cross-check's
    /// own enumeration (`ZeroNetworkTests.sourceDirectories()`), spelled locally.
    private func sourceDirectories() throws -> Set<String> {
        let sourcesRoot = try PackageRootLocator.find(from: #filePath)
            .appendingPathComponent("Sources")
        let entries = try FileManager.default.contentsOfDirectory(
            at: sourcesRoot, includingPropertiesForKeys: [.isDirectoryKey])
        var names: Set<String> = []
        for entry in entries {
            let isDirectory =
                (try? entry.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false
            if isDirectory { names.insert(entry.lastPathComponent) }
        }
        return names
    }

    /// Runs one probe mode under the interposer and returns what was observed, having already
    /// asserted the three things that must hold before any observation can be believed — the
    /// `ZeroNetworkTests.runProbe` shape, mirrored so this suite's drives are guarded the
    /// same way.
    private func runProbe(mode: ProbeMode) throws -> NetworkObservation {
        let session = try NetworkInterposer.startObserving()
        let exitStatus = try session.runProbe(mode: mode)
        let observation = try session.stopObserving()

        XCTAssertEqual(
            exitStatus, 0, "Probe did not run cleanly:\n\(observation.diagnosticSummary)")
        XCTAssertTrue(
            observation.interposerDidLoad,
            """
            The interposer never loaded into the probe process, so it observed nothing. Zero \
            reported agents here would be the absence of evidence, not evidence of absence.
            \(observation.diagnosticSummary)
            """)
        XCTAssertTrue(
            observation.probeCompleted(mode: mode),
            """
            The probe never reported completing mode '\(mode.rawValue)'. Whatever it did, it \
            was not the work this test believes it was observing.
            \(observation.diagnosticSummary)
            """)
        return observation
    }

    /// The `PROBE-CODING-AGENT` line's payload — the `ZeroNetworkTests.agentPayload(of:)`
    /// accessor, mirrored. The line exists only when `exerciseCodingAgent()` ran on the
    /// default-configuration path, so its absence is a missing drive, not an empty report.
    private func agentPayload(of observation: NetworkObservation) -> String? {
        for line in observation.probeStandardOutput.split(separator: "\n")
        where line.hasPrefix("PROBE-CODING-AGENT\t") {
            return String(line.dropFirst("PROBE-CODING-AGENT\t".count))
        }
        return nil
    }

    /// The `PROBE-MCP-VOICE` line's payload — the `ZeroNetworkTests.mcpVoicePayload(of:)`
    /// accessor, mirrored. The line exists only when `exerciseMCPVoice()` ran on the
    /// default-configuration path, so its absence is a missing drive, not an empty report.
    private func mcpVoicePayload(of observation: NetworkObservation) -> String? {
        for line in observation.probeStandardOutput.split(separator: "\n")
        where line.hasPrefix("PROBE-MCP-VOICE\t") {
            return String(line.dropFirst("PROBE-MCP-VOICE\t".count))
        }
        return nil
    }

    /// Splits a `key=value key=value` report, failing closed on a malformed field or a
    /// repeated key — the `ZeroNetworkTests.parseFields(of:)` shape.
    private func parseFields(of line: String) throws -> [String: String] {
        let parts = line.split(separator: " ")
        var fields: [String: String] = [:]
        for part in parts {
            guard let separator = part.firstIndex(of: "="), separator != part.startIndex else {
                throw ProbeReportError.lineNotParseable(String(part))
            }
            let key = String(part[part.startIndex..<separator])
            guard fields.updateValue(String(part[part.index(after: separator)...]), forKey: key)
                == nil
            else {
                throw ProbeReportError.repeatedField(key)
            }
        }
        return fields
    }
}