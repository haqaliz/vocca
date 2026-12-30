#!/bin/bash
# Copyright 2026 The Vocca Authors
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Runs `swift test` and fails the run unless it actually executed tests.
#
# WHY THIS EXISTS
#
# `swift test` exits 0 when it discovers nothing. Measured on this repository: renaming every
# `func testX` to `func checkX` — the shape of a careless refactor, not of sabotage — produces
#
#     Test Suite 'All tests' passed
#          Executed 0 tests, with 0 failures (0 unexpected) in 0.000 seconds
#     swift test EXIT=0
#
# and every CI job goes green having measured nothing. The same happens if `.testTarget` is
# dropped from Package.swift, or if a `--filter` matches nothing.
#
# That matters more here than in most repositories, because *every* gate on this project is
# delivered by `swift test`: the zero-network invariant (a permanent release blocker), the module
# boundary lint, the licence-header lint, the entitlement set-equality check, and the build
# configuration detector. Without a floor under the test count there is no floor under any of them.
#
# The floor is the exact current count, ratcheted up in the same commit as every task that adds
# tests — fifteen times so far. That makes it a check against removing an individual test, not
# only wholesale disappearance of the suite: any drop below the floor, however small, fails CI and
# has to be a reviewed edit to this line rather than a silent loss. The cost is that every task
# must remember to raise it; the ledger below records each raise and why.
#
# Not overridable by an environment variable on purpose: a floor a caller can set to 0 is not a
# floor. Raising it as the suite grows is a deliberate edit to this line, visible in review.
#
# Usage: Scripts/test-with-floor.sh [extra swift test arguments...]
#   Environment (VOCCA_APP_BUNDLE, VOCCA_EXPECTED_CONFIGURATION, CI, ...) is inherited by
#   `swift test` unchanged, so this is a drop-in replacement for it in any context.

set -euo pipefail

# Deliberate, reviewed constant — not derived from the current run (see below for why). Raised to
# Deliberate, reviewed constant — not derived from the current run (see below for why). Raised to
# 717 by the merge of the C1 audio-capture branch into master: the C2/C3/C4 suite (623 on master)
# plus the capture suite the branch built on the same base (418 at its tip, 324 at the fork).
# The two ledgers below were written on their own branches and keep their own numbers — the first
# block's counts are the C1 branch's pre-merge totals, not project totals.
#
# The C1 audio-capture chain, newest first (branch totals, pre-merge):
# It was 426 by audio-capture phase 5, which added eight (434 at the branch tip — the floor line
# moves 725 → 733 in this commit). MicrophoneSourceTests drives the SessionAudioSource conformance
# over a fake graph and a real ring (and a real converter), which is what Phase 5's plan names as
# its RED, verbatim: a ring that refused samples hands over audio marked incomplete **and the
# number it carries equals the ring's refusedSampleCount** — at 16 kHz mono, and verbatim at
# 48 kHz stereo in the ring's own raw units; a ring that refused nothing hands over audio marked
# complete; and the cross-session negative case, which is why the conformance reads a per-session
# baseline at beginCapture (the ring's refusal counter is cumulative since creation, so a naive
# pass-through marks every later session incomplete after the first overrun). The remaining five:
# an empty press (a real session that captured nothing, complete), an engine that refuses to
# start (.unavailable, and no teardown is owed for an open that never happened), A8 at the seam
# boundary (one second at 48 kHz stereo arrives as exactly 16 000 mono frames — the count reads
# the rate off the data), the release-before-return obligation read off the fake graph's stop
# ledger, and a full session through the real machine — which is what makes the machine hold
# VoccaCore's own AudioBuffer and closes the C1→C2 completeness bridge (the outcome's audio
# carries missingSampleCount equal to the session's refusals).
# It was 418 by audio-capture phase 4, which added eight (426 at the branch tip, 725 on the merged
# tree — the floor line moves 717 → 725 in this commit). AudioBufferListInterleavingTests drives
# the channel policy with hand-built AudioBufferLists and reads the ring back: the deinterleaved
# two-buffer layout and the interleaved one-buffer layout (the two shapes CoreAudio produces), the
# null-mData skip with the accounting staying exact (a skipped buffer must not shorten the ring's
# count, and a refusal still counts the whole block), the oversized callback counted whole or not
# written at all, zero frames as a success, the declared channel count matching the samples at 1
# and 2 channels — the plan's "the one thing no test will catch", which this file exists to catch —
# and the clamp on a channel beyond the declared count. The sink block moved with them:
# `AudioBufferListInterleaver.receive` is now the AVAudioSinkNode block (the measured
# graph → node → block → graph leak is why), so the realtime declarations are receive + interleave
# and AudioCaptureGraph carries none.
# It was 388 by audio-capture phase 2 review round 2, which added four. The instructive one:
# 388 by audio-capture phase 2 review round 2, which added four. The instructive one:
# `convert(_:)` throws too, is called once per poll rather than once per session, and did **not**
# get the exception-safety treatment round 1 gave `finish(_:)` — so a test in the suite asserted a
# standard the code met in one place and not the other, which is this project's recurring shape.
# The rule now runs at every throwing entry point through one `discardStreamState()`.
# The second pins the premise the whole reset rests on and that nothing asserted: every sample handed
# in is either converted or counted — `output × channels + discarded == fed`, the analogue of the
# ring's `received + refused == sent`. Discarding a remainder is only defensible while it is smaller
# than a frame; unasserted, that bound was one edit away from trading contamination for silent
# truncation. The other two are an empty press (a real session that captures nothing) and
# `isHoldingAudio`, which is now computed from what is held rather than from whether convert ran —
# it reported a hazard for a pass-through that retains nothing, and each of its two terms was
# separately deletable with the suite green.
#
# It was 384 after audio-capture phase 2 review round 1, which added three — all of them one defect:
# **audio from one session reaching another session's transcript.** finish() cleaned up only after
# its flush succeeded, so a throw left the resampler's filter state and a partial frame in place for
# the next session to emit; and a session that ended any of the five ways that are not a normal
# key-up never called finish() at all, with no other way to reset. Both are silent — nothing
# downstream can tell contaminated audio from long audio. The cleanup is now in a `defer`, and
# beginSession() anchors the reset at the one point in a session's life that cannot be skipped.
# The third test drives the drain's iteration ceiling, which pins that the two drain constants
# multiply out to 524 s of 16 kHz audio against the product's 120 s ceiling — a claim the previous
# comment made without ever crossing it.
#
# It was 381 after audio-capture phase 2, which added eighteen: the format conversion to the 16 kHz
# mono interchange format (A2, A8), the downmix, the streaming and session-reuse behaviour, and a
# lint bounding which files in Sources/ may name AVFoundation.
#
# Raised to 363 by audio-capture phase 1 review round 2, which added two and closed a blocker.
#
# THE BLOCKER, because it is the one worth reading twice: a `// @realtime` marker above a **closure**
# resolved to the next `func` below it. Measured — a marker over a closure containing
# `[Float](repeating:count:)` and `print(...)`, sited above `write`'s own marker, passed the entire
# 361-test suite: both markers produced the same qualified name, `Set` collapsed them to one element,
# the set-equality assertion that is the compensating control was satisfied, all four passes ran over
# `write`'s body twice, and the allocating closure was read by nothing. **That is the exact shape
# `AVAudioSinkNode` requires and the shape phase 4 writes next**, so acceptance A3 — "the realtime
# block allocates nothing, asserted by a source lint" — would have been blind to the only realtime
# block that matters, in a file CI never executes. A marker must now sit directly above a `func`,
# with only attributes and declaration modifiers between; anything else is a hard error. The plan
# tells phase 4 to pass a named function to the sink node, and why `[` must not be deleted to get
# past the second rule.
#
# The other test is claim 2 of the @unchecked Sendable comment, checked instead of counted: no
# read-modify-write spelling anywhere in AudioRingBuffer.swift, and exactly three stores to atomics.
# It was enforced only on the realtime body, so an RMW on a cursor in the *consumer* survived the
# whole suite — behaviourally identical under one writer, and a falsification of a claim asserted as
# checkable, which is what the warrant for the codebase's only @unchecked Sendable cannot afford. The
# same edit also fixes a comment that told the reader to count `.store(` and gave the answer three;
# the grep says four, because the sentence counted itself.
#
# Two more mutations died without needing a new test: `room` — extracted the round before and left
# unlinted, where an allocation and a `print` passed everything — is now marked `// @realtime` and in
# `expectedRealtimeDeclarations`; and pass 4 now splits on `;`, closing its own bypass in the round
# after it was added (`let probe = count; Self.sidecar.total = probe` clears every earlier pass and
# cleared pass 4 because the *line* began with `let`).
#
# It was 361 after audio-capture phase 1 review round 1, which added seven. Four of them are a fourth pass in
# RealtimeSafetyTests and its controls: three planted constructs — a subscript on a stored array, a
# compound assignment on a captured object's property, and `scratch[0] = samples[0]` — survived all
# three existing passes, and the last of those is what a sink-node block is most likely to reach for
# in phase 4. The lint now also refuses `[` outright, and its header no longer reads as though the
# passes between them see everything: a permitted call *name* on a different receiver is outside
# what any text lint can reach, and that is now stated rather than implied.
#
# The other three close mutations that survived review's battery. `isValidCapacity` makes the
# power-of-two rule a testable function, because a `precondition` cannot be caught in-process and so
# both capacity checks were satisfiable by any predicate at all. A source lint pins that
# `AudioRingBuffer.deinit` calls `deallocate()`, because deleting it leaks ~23 MB per session with
# every runtime test green. And `room(capacity:write:read:)` exists so that the producer's occupancy
# arithmetic can be called with *inverted* cursors: the trapping `Int(write &- read)` it replaced is
# a `Fatal error` inside a CoreAudio callback — a dead microphone mid-sentence — and reverting to it
# is invisible to every test that goes through the API, because the trap only fires once the SPSC
# discipline is already violated. That is exactly the discipline `@unchecked Sendable` leaves
# unenforced, so it is not a state "the API cannot reach" in any sense that helps.
#
# It was 354 after audio-capture phase 1, the SPSC ring buffer the realtime thread writes into.
#
# The two that justify the raise on their own are AudioRingBufferTests'
# `testASingleProducerAndSingleConsumerNeverLoseReorderOrDuplicateASample` and
# `testUnderContentionEveryProducedSampleIsEitherReceivedOrCounted`. They drive two *real* threads
# through thousands of blocks of varying size — a hand-driven interleaving asks the hardware to
# reorder nothing — and the second pins the overrun accounting exactly: received + refused == sent,
# because the refusal counter is the only record a consumer has that the audio it holds is short.
# Scripts/test-under-tsan.sh runs both under ThreadSanitizer; read its header for what that does and
# does not prove.
#
# One of the twenty is there because a mutation battery of eighteen found it held by nothing:
# advancing the read cursor by the *requested* count rather than by what was taken drives the read
# cursor past the write cursor, `write &- read` underflows to an occupancy of about eighteen
# quintillion samples, and the ring then reports itself permanently full while the session records
# silence. The return value is identical either way and `drain()` never over-asks, so the original
# test could not see it. Of the eighteen, seventeen die; the survivor is weakening a memory
# ordering, which nothing automated in this repository can catch — see the note in
# AudioRingBuffer.swift, which says so rather than implying otherwise.
#
# RealtimeSafetyTests is acceptance A3, and it was three passes at that raise (a fourth arrived the
# round after) because each is blind to what the others see: an allow-list over call names cannot see
# `Task { … }` (no parentheses, so no call token), and neither identifier pass can see
# `[Float](repeating:count:)` or a string interpolation. Most of its tests are positive controls that
# watch each pass reject the shape it exists to reject, because nothing in CI ever executes the
# realtime block — `AVAudioSinkNode` is unsupported in manual rendering mode — so the lint is the
# only check there is.
#
# It was 317 after hotkey-source phase 6, which detects Secure Input. Of the ten tests it adds, the ones that
# justify the raise are `testSecureInputIsReportedAsBlockedAndNothingIsDoneToTheTap` and
# `testAPasswordFieldFocusedForTwoMinutesCostsNoTapWorkAndTwoLogLines` — a state that no test could
# reach before, because `IsSecureEventInputEnabled` is set by other people's software and a test
# cannot switch it on — and `testASessionSurvivingIntoSecureInputIsClosedByTheNextPollInBothModes`,
# which is the hot mic behind it: a tap that is enabled and receiving nothing has no key-up, no
# second press and no `flagsChanged` left to end a session with. Plus
# `testASessionStartingAfterTheTransitionPollIsStillClosed`, which measures the fifth instance of
# this project's recurring defect shape before it could ship: throttling the *ending* to the
# transition the way the log line is throttled leaves a session that started one poll later running
# to the 120 s ceiling, in both modes, with the whole suite green.

# The C2/C3/C4 chain, newest first (master totals):
# It was 815 by the dictation-loop widget-live-states Task 4, which added seven in
# MicrophoneLevelTests: the real `LiveLevelSource` conformance driven through the REAL interleaver
# (the callback body ships the peak accounting; the fake seam's `levelPeak` forwards the
# interleaver's atomic, and frames are fed as hand-built AudioBufferLists — the
# AudioBufferListInterleavingTests shape). The ones that justify the raise are
# `testThePublishedLevelTracksTheNewestCallbackNotALifetimeMaximum` (the level must fall when the
# voice falls — a lifetime maximum would hold yesterday's shout over today's whisper),
# `testTheLevelIsZeroWhileTheGraphIsStopped` (the seam's "decaying to 0 when stopped" half: a
# session that ends must not leave a ghost level for the waveform to draw) and
# `testEachSessionPublishesItsOwnPeakAndStoppingReturnsToSilence` (which is what grew the graph's
# stop() into engine-stop-plus-level-reset — the fresh-session-starts-silent contract, pinned
# through the fake that mirrors `AudioCaptureGraph.stop()`). The accounting itself is table-tested
# directly (`testThePeakAccountingTracksTheGreatestAmplitudeIgnoringSign` and the silence/range
# rows), and the realtime body it ships in is linted by RealtimeSafetyTests as a reviewed
# declaration (`MicrophoneLevelSource.swift: peak`, with `UnsafeBufferPointer` and `reduce` added
# to the permit list — a two-word non-owning view and the allocation-free standard fold). The
# floor moves 815 → 822.
# It was 808 by the dictation-loop widget-live-states Task 3, which added seven in
# WidgetCopyTests: the live widget's copy — every user-visible string rendered from the reducer's
# structured state, pinned to the spec with no AppKit anywhere near it (the views themselves are
# window-server glue executed by nothing in CI, so this file is the tested half). The ones that
# justify the raise are the target-indicator pair (`testTheOpeningLabelNamesTheTarget` and
# `testTheDeliveredLabelConfirmsTheTarget` — the PRODUCT_SPEC.md:70 "→ Slack" label must never
# dangle: the router folds OPENING with an empty name before the resolution lands, so an unresolved
# name renders nothing rather than "→ "), `testTheElapsedTimerFormatsAsMinutesAndSeconds` (the
# display ticks once per second, `0:04`-style, off the reducer's whole-second reading),
# `testTheEscapeHintIsTheSpecsCancelInstruction` (`esc to cancel`, `:129` verbatim — the obvious
# way out of a dictation the user has thought better of), and
# `testTheCeilingWarningCopyIsPresentAndDoesNotNameANumber` (the threshold is derived from the
# *configured* ceiling, so the copy must never hard-code the shipped 120 s). The floor moves
# 808 → 815.
# It was 798 by the dictation-loop loop-wiring Task 5, which added ten: four in
# WidgetStateStoreTests (the store fold over the closed event set — the recording timer's fires
# advance the display at the injected clock's cadence with the 2 s / 3 s surfaces appearing at
# exactly `WidgetTiming`'s constants, the DELIVERED collapse landing at exactly the 600 ms
# deadline, and the out-of-state timer no-ops) and six in DictationLoopTests (the toggle
# configuration through the root: press → runs → `.toggledOff`, the ceiling through the toggle
# timer, the `.tapDisabled` route, the mode switch moving the tap's route with the default
# hold-to-talk, the display-name resolution feeding the DELIVERED confirmation, and the widget
# clock collapsing the confirmation and stopping). The floor moves 798 → 808.
# It was 791 by the dictation-loop loop-wiring Task 4, which added seven in DictationLoopTests:
# the composed-loop acceptance driven through the real composition root (DictationLoopRoot) over
# fakes — the R8-1 100-cycle run (100 started, 100 ended, 0 overlapping, 0 orphaned, 100
# transcripts delivered into the key-down context, asserted against the fakes' ledgers rather
# than against anything the root claims), and the four failure injections the spec names
# (engine throws → .transcriptionFailed surface with the injector untouched; ladder exhausts →
# the held transcript presented on the panel; an empty buffer → no injector call; a cancelled
# session → no injector call), plus the readiness gate (`testAnUnpreparedEngineRefusesBeforeTheMicrophoneOpens`,
# which pins "the mic never opens" on the source's own begin-count and that the refusal is not a
# dead hotkey) and the arm contract (`testTheRootArmsTheTapAndStartsTheHealthPoll`, the
# `TapHealthTimer` root-ownership obligation). The floor moves 791 → 798.
# It was 768 after widget-live-states Task 2, which adds the widget reducer and the waveform
# mapping in VoccaUI — twenty-one tests (thirteen in WidgetStateReducerTests, eight in
# WaveformMappingTests), raising the floor to 791. The ones that justify the raise are
# `testDeliveredCollapsesToIdleExactlyAtSixHundredMilliseconds` and
# `testNoTimeBasedTransitionWithoutAClockEvent` (the injected-clock pair: the DELIVERED→IDLE
# collapse lands at exactly 600 ms of the fold's clock, and a fold with no clock event can be
# handed any time without moving the state — the structural pin that the widget has no hidden
# timers), `testTheCeilingWarningTracksTheConfiguredCeiling` (the warning is derived via
# `WatchdogPolicy.warningThreshold(before:)`, never hard-coded — a configured 60 s ceiling must
# warn at 50 s, the `SessionWatchdog.swift:118-128` doctrine enforced from the UI side), and
# `testTheClosedEventSetFoldsFromEveryState` (the closed action set from every state, asserting
# the bookkeeping invariants — the time anchors exist exactly while their states do — so a fold
# can never leave the widget claiming a session it no longer has).
# It was 757 before widget-live-states Task 1, which adds the widget projection and the
# live-level seam in VoccaCore — eleven tests in WidgetProjectionTests, raising the floor to
# 768. The ones that justify the raise are `testEveryMachineEffectMapsToExactlyOneResult` and
# `testRecordingNeverComesFromANonRecordingSignal` (the aspect's load-bearing pair: `.recording`
# must appear in the closed effect table exactly once, from `SessionEffect.started` — the
# machine's own recording signal, produced in exactly one place, `SessionMachine.openTheMicrophone()`
# at `SessionMachine.swift:596-603` — so a waveform can never be claimed over a dead mic), and
# `testTheLevelSourceSeamIsSendable` (the `LiveLevelSource` seam pinned at compile time by
# capturing the existential in a `@Sendable` closure — the read the widget's refresh makes, so a
# conformance that stops being Sendable stops building the test).
# It was 757 by the dictation-loop loop-wiring Task 3, which added two in
# TargetResolutionSurfaceTests: the composition root's construction surface for target
# resolution, pinned from OUTSIDE the module — the file imports VoccaInject without @testable,
# so the recipe `TargetResolution(focusedApp: AXSource(), secureInput: SystemSecureInputRead())`
# fails to compile the moment either adapter drops back to internal, and the is-checks pin that
# the type-erased values the resolver receives are the shipped adapters. The semantics half runs
# the same recipe over the seam fakes (per-file private actors, the AccessibilityRungTests norm)
# and proves one resolution yields bundleID, windowTitle and isSecureInput — the three facts
# the ladder's decision reads. Access-level changes only: AXSource and SystemSecureInputRead
# became public with public inits and public protocol witnesses; zero decisions moved and the
# H7-style seam tables are untouched (same one file per family).
# It was 751 by the dictation-loop loop-wiring Task 2, which added six in
# DictationEngineResolverTests: the engine lifecycle — the builder runs exactly once across
# repeated prepares with the resolver's own selection, and the readiness gate answers the *same*
# engine it resolved (identity-of-cast, since ASREngine is not class-bound); a non-default
# selection arrives at the builder intact; two concurrent prepares are single-flight (the first
# parked inside the engine's prepare at a gate — the ModelStore proof shape — the parked count
# stays one and the builder does not re-run, and both callers complete when the gate opens);
# readiness flips only after prepare succeeds; a prepare failure surfaces its reason intact and
# keeps engineIfReady() nil; and a failure does not poison the next attempt — the retry re-warms
# the same engine (prepare twice, builder once) and readiness opens.
# It was 742 by the dictation-loop loop-wiring Task 1, which added nine in
# DictationPipelineTests: the pipeline's whole decision table over the closed set — the cancelled
# outcome discards even while carrying audio (no transcribe, no inject, no holder touch — Esc is
# an instruction, not the pipeline forgetting), the empty captured buffer is decided empty before
# the engine is asked (the empty-buffer policy makes samples.isEmpty and text == "" the same
# fact, `ASREngine.swift:28-32`), the engine's own empty answer for non-empty audio never reaches
# the injector (no paste of ""), the happy path transcribes once and injects into the exact
# key-down context, every delivery rung ends idle with the holder untouched (over the closed
# InjectionRung set), `.widgetFailsafe` surfaces the handoff's held transcript after reading the
# holder exactly once — never holding or releasing — plus the residual row (a failsafe with
# nothing held surfaces .exhausted rather than a silent idle), the transcribe-throw row
# (.reasonOnly(.transcriptionFailed), nothing injected, nothing held), and the four non-ended
# effects routing to idle touching nothing. StubEngine gained a transcribeCalls ledger beside its
# prepareCount so the skip rows assert on a counter.
# It was 737 by the dictation-loop failure-surfaces Task 2, which added five in
# FailsafeStateReducerTests: the reason-only state's decision table over the closed action set —
# .reasonShown presents the newest reason from hidden and from every presented state, ⌘C/⏎ are
# no-ops (no text is held to copy or re-run), and the fold of every action from .reasonOnly lands
# in exactly {reasonOnly, hidden} with dismissRequested the only exit — never-auto-dismiss for
# the new state is structural, not policed. The same commit grew FailsafeCopy.affordancesLine(for:)
# to render an empty legend for the reason-only state (PRD R5).
# It was 733 by the dictation-loop failure-surfaces Task 1, which added four in FailsafeReasonTests:
# the two voice-processing reasons (PRD R5) round-trip through the recovery journal over the REAL
# FileSystemJournalStore — the reason field is persisted as its raw spelling, so only a real JSON
# encode→decode proves the spelling survives the schema — and each reason's copy renders the PRD
# sentence verbatim, non-empty, with no ⌘C/⏎ ladder affordance in it (no held text exists to copy).
# It was 405 by the local-asr download-ui: 405 by the local-asr download-ui: the three session-adapter tests in ModelDownloadSessionTests
# (the seam's happy path ends .committed with monotonic progress, a failure ends .failed with the
# cause and no presence, and a skip ends .cancelled with the .part surviving — the resume
# assertion proves the skip is a pause, not a discard) and the five reducer tests in
# DownloadStateReducerTests (the window's whole decision table, headless: clamping, terminal
# states, cancelled-reads-as-skipped). The window itself is glue executed by nothing in CI,
# which is exactly why the reducer is this thorough.
# It was 397 by the local-asr fixture-suite Phases 2-3: the four harness tests in ASRFixtureHarnessTests
# (the parameterized evaluate body proven end-to-end with stubs — the imperfect stub's WER must
# equal the scorer's direct arithmetic, which is the plumbing proof that needs no model) and the
# env-gated real-engine test in ParakeetEngineWERTests, which skips visibly without
# VOCCA_MODEL_DIR and is the C2 acceptance's real-number half where it runs. The real run on
# founder hardware passed all provisional tolerances on the first attempt (15.4 s for prepare +
# six fixtures, word-perfect on the clean clips).
# It was 392 by the local-asr fixture-suite Phase 1, which adds the WER scorer: the seven table-driven
# tests in WERTests. The ones that justify the raise are `testOneSubstitutionScoresOneOverReferenceLength`
# and `testDeletionsAndInsertionsScoreOneEach` (the score the P0 gate is judged on, pinned per
# edit class), `testTheEmptyReferenceRule` (the degenerate case must be defined, not a crash),
# and `testTheImperfectStubShapeScoresExactly` — the exact arithmetic the harness test asserts
# end-to-end through a real engine seam.
# It was 385 by the local-asr parakeet-engine Phase 3, which adds the adapter behind the seam: the three
# tests in ParakeetSeamTests that pin the H8b SDK confinement. The one that justifies the raise is
# `testExactlyOneFileInSourcesMayNameTheFluidAudioFamily` — the same shape as H7/H8, with the
# egress half of the family (`ModelHub`) explicitly in the prefix list: naming it outside the
# adapter would be the network decision escaping the one file that must hold it. The negative
# control proves the detector can fail, and the comment-strip test keeps the adapter's own
# documentation legal.
# It was 382 by the local-asr parakeet-engine Phase 2, which adds the engine's testable core: the eight
# tests in ParakeetCoreTests. The ones that justify the raise are `testTheMapperProducesOneSegmentedTranscriptAttributedToTheEngine`
# (attribution and duration-from-buffer pinned as pure rules — the adapter's transcription path
# contains no other decisions), `testLoadStateRetriesAfterAFailure` (a failed load must not mark
# loaded, or a skipped download would permanently dead-end prepare), and the timing tests (the PRD
# S1 ledger, read by C7). Every test runs headless with no model and no SDK: the core is the
# reachable side of the adapter, exactly as the H7 lesson demands.
# It was 374 by the local-asr parakeet-engine Phase 1, which shapes the model store for the SDK's repo
# layout (spike finding `spike_20260809.md` §4.1): the six tests across ModelManifestTests,
# ModelStoreTests and ModelDownloaderTests that pin `sdkDirectory` + nested names. The ones that
# justify the raise are `testNestedPartFileKeepsPresenceFalseEvenBesideTheMarker` (the "a .part
# anywhere" promise must survive nesting — a non-recursive scan would have read a half-downloaded
# SDK-shaped version as present) and `testAnSDKDirectoryManifestCommitsUnderTheDirectoryWithTheMarkerAtTheVersionRoot`
# (the layout the engine's `load(from:)` call resolves to, pinned recursively). The traversal
# rejection tests matter because a manifest name becomes a filesystem path: `../evil.bin` must
# fail at decode, where the shape failures are caught, not at write time.
# It was 368 by the local-asr spike's lint fix, which lets the licence header lint skip `.build`
# directories: `Tools/ASRSpike` is the first Tools package with a Package.swift, so its FluidAudio
# checkout (a third-party tree that carries no Vocca header) lives under the scanned `Tools/`
# directory. The skip is a reviewed rule, not an afterthought — the test that justifies the raise
# is `testABuildDirectoryIsSkippedButAHeaderlessFileIsStillCaught`, which pins the rule in both
# directions: a headerless file under `.build` is ignored, a headerless file outside it is still
# caught, and a properly headed file still passes.
# It was 367 by the local-asr model-downloader Phase 3, which adds the H8 network-confinement lint: the
# three tests in ModelDownloaderSeamTests. The one that justifies the raise is
# `testExactlyOneFileInSourcesMayNameURLSession` — the zero-network claim's enforcement, in the
# same shape as H7: a wrong code path that opens a socket anywhere in Sources/ fails this test,
# not an audit. The negative control (`testTheLintDetectsAPlantedURLSession`) makes the detector
# provably able to fail, and the doc-comment test pins that comments are stripped before the scan
# (ModelTransport's own documentation names URLSession on purpose).
# It was 364 by the local-asr model-downloader Phase 2, which adds the downloader: the seven tests in
# ModelDownloaderTests that pin every download decision above the transport seam. The ones that
# justify the raise are `testAFailedTransferResumesFromThePartialFileOnTheNextRun` and
# `testCancellationPreservesThePartialFileAndTheNextRunResumes` (a dead or cancelled transfer must
# leave the model re-downloadable from zero never — the .part is the resume anchor, and the second
# run's recorded Range must start exactly at the partial size), `testAResumeRefusingTransportRestartsOnceAndCommits`
# (a transport that ignores Range would silently assemble a misaligned file; the size check must
# catch it and the committed bytes must equal the source exactly), and
# `testCorruptBytesRestartFromZeroAndExhaustTheRetryLimit` (wrong bytes are discarded and fetched
# from zero, never resumed — and the retry ledger [0, 0, 0] proves it). The store's own contract —
# `ModelStoreError.checksumMismatch` surfaced from exhausted retries — is pinned by the mapping
# test, so the Phase 1 contract and the Phase 2 vocabulary both hold.
# It was 357 by the local-asr model-downloader Phase 1, which adds the manifest and the verified-presence
# store: the nine tests in ModelManifestTests and the eight in ModelStoreTests, written red and run
# red before any of it existed. The ones that justify the raise are the store tests, because they
# test the store's contract as *observable behaviour over the real seam* rather than as assertions
# on an implementation: `testIsPresentFlipsTrueOnlyAfterEveryFileIsVerifiedAndCommitted` parks the
# store inside the stub transport's async gate at both stages of a two-file manifest and reads the
# store while it is suspended — the first verified file sits in a `.part` awaiting commit and
# presence must still be false, which is the atomic-commit claim in the only form it can be
# observed; `testTwoConcurrentDownloadsAreSingleFlight` submits two calls while the first is parked
# in the gate, so a store without the one-flight guard starts a second download before the
# assertion ever runs; and `testACommittedVersionDirectoryIsImmutableAgainstASecondDownload`
# compares the committed directory byte-for-byte and mtime-for-mtime across a second call
# (PRODUCT_SPEC.md:273). In ModelManifestTests, `testUnknownTopLevelJSONFieldsAreRejected` and
# `testAnUnknownFieldInsideAFileEntryAreRejected` pin the unknown-field scan to the exact mechanism
# that works on this SDK: a keyed container typed with a fixed CodingKeys enum drops unknown keys
# before `allKeys` can see them (measured with a probe before the fix), so the scan goes through a
# wildcard key type — without that, unknown fields silently decode as nothing and the trust anchor
# is a registry that does not check.
# It was 340 after local-asr asr-seam Phase 2, which adds the ASREngine seam: the six tests in
# ASREngineSeamTests that pin the protocol ARCHITECTURE.md:219-229 specifies before any real engine
# exists. The ones that justify the raise are `testAStubWithoutStreamStillSatisfiesTheProtocol` and
# `testTheBatchDefaultBuffersThreeChunksIntoOneFinalTranscript` (streaming optional-with-default in
# its compile-time and runtime halves — the moment the batch default disappears, StubEngine stops
# conforming and the file stops building, and the runtime half pins "exactly one final transcript"
# so a caller never branches on supportsStreaming), and `testAttributionIsTheStubsOwnIdentityAndDiffersAcrossEngines`,
# the C2 acceptance's identity clause and the C3 swap test's seed: a transcript credited to the
# wrong engine is the "which model said this?" lie downstream code cannot detect once it has a
# Transcript in hand. `testEmptyBufferTranscribesToAValidEmptyTranscript` pins the empty-buffer
# policy (PRD M3) — silence is a transcript, never an error, because a 20 ms press is a legitimate
# C1 answer.
# It was 334 after local-asr asr-seam Phase 1, which adds the ASR vocabulary: the ten tests in
# ASRVocabularyTests that pin the types ARCHITECTURE.md §4 names before any engine exists. The ones
# that justify the raise are `testEngineIdentityIsHashableAndCodable` (the C8 directory key and the
# C14 persistence contract are both forward contracts, so a collapse or a dropped field would fail
# here years early), `testTheFormatPredicateRejectsEveryNearMiss` (the trapping init's rule made
# testable on its own — a precondition cannot be caught in-process, so any predicate at all
# satisfied the first version of such a check), and `testTranscriptRequiresAndCarriesItsEngine`,
# which pins attribution (I1) at compile time rather than by assertion: the annotated `EngineIdentity`
# binding stops compiling the day the field is weakened to optional, the same pin
# SessionVocabularyTests applies to the custody payload.
# It was 307 after hotkey-source phase 5 review round 1, whose Critical finding was that
# `TapHealthTimer.disarm()`'s forward to the policy was held by NO test: reducing it to `timer.stop()`
# alone passed the whole 306-test suite, and so did a `disarm()` that forwarded to `policy.arm()` — a
# build in which disarming Vocca RE-CREATES the tap and leaves the microphone open. Only the clock
# half was pinned, by a test that never pressed a key.
# It was 306 after hotkey-source phase 5, which wired the two timers and measured the two hazards two aspects
# had carried as unverified. Of the 39 tests it added, the ones that justify the raise are:
# `MainRunLoopTimerTests`, which measures the H10 run-loop-mode hazard rather than asserting it — a
# timer in `.default` mode delivered 0 of 33 fires through a gesture, and the shipped `.common` one
# delivered all 33; `ScheduledWatchdogTests.testAnAutorepeatTrainDoesNotRestartTheTimer`, which pins
# the one-line defect that would make the 120 s ceiling unreachable for every hold-to-talk session;
# and `OwnershipGraphTests`, which closes the four sole-owner edges phase 4's review measured as held
# by **no test at all** — each of `TapHealthPolicy.source`, `TapHealthPolicy.sink`,
# `SessionWatchdog.machine` and `SessionEventSink.watchdog` could be made `unowned` with the whole
# 267-test suite green.
#
# It was 267 after hotkey-source phase 4 review round 1, whose blocking-shaped finding was **a test
# that named the exact mutant it existed to kill and did not kill it.**
# `testTheDeferredRecoveryStillRunsIfTheObserverIsReleasedFirst` had a doc comment saying a
# `[weak policy]` capture in the deferred block *"would do exactly that, silently, on a path no other
# test in this package visits"* — and that mutation passed all 266 tests. The defect was in the test's
# **ownership graph**, not its assertions: the harness held `let policy`, so releasing the observer
# left the policy alive and the recovery ran whatever the capture list said. Production is
# `root → observer → policy → source ─weak→ observer`, where the observer is the policy's only strong
# owner. Rewritten to build that graph by hand with no strong handle on the policy, plus a weak
# liveness probe asserted *before* the queue is drained — the load-bearing line, because without it the
# test is satisfiable by any harness that retains the policy some other way. The mutation now fails on
# three assertions.
#
# **The general lesson, carried into phase 5: a harness that owns more than production does cannot
# reproduce a lifetime bug, however precisely its comment describes one.**
#
# The second test added this round kills the other survivor: a fourth entry in the classifier's table
# at event type 65 claimed a key event the mask never requested, because Swift's `<<` yields 0 on an
# over-shift rather than trapping, and every existing guard stopped at 64.
#
# Also corrected this round, and it is why this ledger is worth reading rather than skimming: **the
# stated cost of dropping `flagsChanged` from the mask was false**, in five places including this
# header and the phase-4 commit message. It does not produce "a hot mic to the ceiling, every time".
# `SessionRules.swift` puts `.keyDown` and `.flagsChanged` on one branch and ends on a matching
# `.keyUp` without consulting modifiers at all, so the session still ends — at the next autorepeat or
# at key-up, never later than the finger. The real cost is the *immediacy* of stop rule (b) and the
# ability to add a modifier-only binding. The bit stays; the justification is now the true one.
#
# It was 266 after hotkey-source phase 4, **the only phase of this aspect whose own code CI cannot execute a
# line of.** `CGEvent.tapCreate` returns `nil` without an Accessibility grant and TCC cannot be
# granted on a hosted runner, so `CGEventTapSource.swift` is untestable forever rather than untested
# for now. Twenty-nine tests were added anyway, and the reason there are any is the point of the
# phase: everything with a branch in it was kept *out* of that file. What is left there is four
# system calls, four optional guards and one `switch` that turns an `EventPropagation` into a C
# return value.
#
# Ten of them are the transcription check for the tap's second table of magic numbers
# (`TapEventClassification`). `CGEventType`'s raw values are written out by hand there, as
# `CGEventFlags`' are in the flag translation, so that no seam type reaches a file that is not the
# adapter — and a test may import CoreGraphics where `Sources/` may not, which turns a transcription
# error into a red suite. The load-bearing one is the mask, whose every failure mode is silent: too
# narrow costs stop rule (b)'s immediacy, and too wide costs the permission check itself, because
# `tapCreate` returns NULL only when the cleared keyboard bits leave the mask empty. The mask and the
# classifier are built from one table and a test walks all 64 bits requiring them to agree.
#
# Nine are the callback's own body, lifted into `TapEventDispatch` so that it has somewhere to run.
# The load-bearing one is H6 in **both** directions at the last point before the C ABI: a dispatch
# that hard-coded a disposition leaves every session test in this package green and either types the
# hotkey into the user's document or eats their whole keyboard. The `fn` rule's application is pinned
# here too — the rule itself is exhaustively covered elsewhere, but *that this path applies it, to
# this event's key code* is a separate claim, and getting it wrong makes every arrow-key binding
# unfireable.
#
# Ten are decision A — **which half of a tap disablement happens on the tap's own callback.** Both
# `kCGEventTapDisabled…` notifications are delivered *to the callback*, and
# `TapHealthPolicy.tapWasDisabled(_:)` ends in a re-creation, which is a `stop()` that invalidates
# the `CFMachPort` whose callback is on the stack. Resolved by splitting it: the session ends
# synchronously, because a run-loop turn is not a bound on how long a microphone stays open, and the
# recovery is deferred whole. `CallbackSafeTapDisablement` is where that lives — above the seam,
# with the run loop injected — so a test can stand between the two halves and look. What is asserted
# there is that the microphone is closed and the tap untouched on the near side, that an equivalent
# immediate deferral produces the identical notes, outcome and tap state as calling the policy
# directly, and that a run loop which never turns costs the tap and never the microphone.
#
# It was 237 after hotkey-source phase 3 review round 4, which closed the *class* of defect the previous three
# rounds closed one instance at a time: **a guard justified by a claim about what cannot be in
# flight, false on a path the file already models.**
#
# The last instance was the poll's arming check, which returned above every ending. `disarm()` clears
# `isArmed` and *then* tears the tap down, and the teardown is where a queued key-down is delivered —
# so an unarmed policy really can hold a running session, and it is the state with the fewest ways out
# in this file: no tap, no key-up, in toggle no physical-key poll, and no reason for an owner that has
# just disarmed to still be running a timer. What was left under it was the 120 s ceiling.
#
# Two fixes, because the prescribed one-line fix is not sufficient on its own. The poll's guard moved
# below the ending, which is the backstop; and — since after a disarm there may be no further poll —
# the two operations that can leave the policy without a tap now **end again afterwards**. The rule in
# full is no longer "end first" but *"end before, and again after, if what is left cannot end it
# itself"*. That second ending is a real decision rather than a defensive line: a creation that
# *succeeds* must keep the session its teardown started, because there is a tap now and it will carry
# the key-up, and a test asserts exactly that.
#
# The sweep the review asked for found no further instances. Every early return in the class was
# checked; the only one that skips an ending is the poll's healthy branch, and it is safe for a reason
# that is not a claim about sessions at all — a delivering tap can carry the key-up, so the session
# has its ordinary way out.
#
# Also measured rather than claimed: the recovery rate limit bounds a *run of consecutive trouble*,
# not a minute. A flapping tap gets a recovery every time — 30 recoveries and 60 log lines a minute at
# one death every other poll — and that is deliberate, because the cost is proportional to something
# real and because tightening it would delay a genuinely new fault. The constant's doc now carries the
# table, pinned by a test so it cannot drift.
#
# Mutation: 23 applied this round, 23 killed — including the three that survived every previous round
# (an ending moved below the `isArmed` guard at `tapWasDisabled`, `systemDidWake` and
# `accessibilityGrantChanged`), which the new closed-set test kills together.
#
# It was 232 after hotkey-source phase 3 review round 3, whose blocking finding was a regression the previous
# round introduced while fixing a diagnostics problem: **the rate limit sat above the ending, and
# turned a one-second hot mic into a thirty-one-second one.**
#
# The guard was justified in a comment by "nothing should be in flight — every route that clears
# aTapExists ends the session first". That is false, and false on the exact hazard this repository
# added `duringStop` to model one round earlier: a key *down* queued behind a teardown, delivered
# from inside `stop()` while the sink is still attached, starts a session **after** the entry point's
# end and **before** the flag is cleared. Measured in both activation modes — no tap, and a recording
# session, with no key-up possible because there is no tap, and in toggle no physical-key poll either:
#
#     stranded: tap attached = false   microphone open = true   state = recording
#     polls (= seconds) of open microphone:  1   (was 31)
#
# The fix is the distinction the previous round failed to draw: **what is throttled is the recovery,
# and never the ending.** A rate limit exists to save system calls, and a microphone is not a system
# call. The ending now happens on every poll — one call into an idle state machine, which answers
# `.ignore`, costing no syscall and no log line — and only the note, the re-enable and the
# re-creation are gated.
#
# The bound also covers the branch it had missed. The poll has two ways to find persistent trouble;
# the first version gated "no tap" and left "a tap that exists and never delivers" reproducing the
# unbounded numbers **to the digit** (61 creates, 121 log lines a minute). Both are now bounded, and
# measured: 3 creates and 5 log lines a minute for the second, 3 and 3 for the first.
#
# And the first discovery is never delayed, which is the trap on the other side of a rate limit: a
# healthy poll re-arms the entitlement to recover at once, so a tap that dies five seconds after it
# was created — or one that dies, is recovered, works, and dies again — is handled on the very next
# poll. Only repetition is slowed. `TapHealth` gained a fourth case for the honest answer while
# throttled: `.notDelivering`, because `permissionMissing` there would send a user to System Settings
# to grant something they granted already.
#
# Mutation: 21 applied this round, 21 killed. The one that survived the first pass was the healthy-poll
# re-arm — my test for it could not fail, because healthy polls never decrement the counter, so the
# sequence had to become trouble → health → trouble before it measured anything.
#
# It was 227 after hotkey-source phase 3 review round 2, whose blocking finding was the previous round's own fix
# containing the next hole: **the ordering defect closed on `disarm` was open on `pollTapHealth`**,
# the entry point that round had just added to close a different gap. A key event queued behind the
# disablement and delivered from inside `CGEventTapEnable` ended the session as `.keyUp` — a release
# nobody made — because the poll reaches both recovery calls by its own route through
# `restoreDelivery()` and the four-leg ordering test covered neither. Two more legs; the answer was
# already in the file, unused (`RecoveryRoute.recoveredByPoll`).
#
# Two behaviours this round bounded rather than merely recorded. The poll retried `tapCreate` **once
# per second, forever, in the state every first run is in** — no Accessibility grant, which is also
# where a user who declines it stays. Measured at 61 creates and 121 log lines a minute, which
# destroys the diagnostic channel in exactly the state it most needs to be readable: eleven real
# re-creations are invisible in it. The retry is kept, because a grant notification can be dropped,
# and slowed to one attempt per 31 polls — measured at one create and one log line in the first
# minute. `.foundDeadByPoll` is no longer spent on it either: nothing died silently there, `arm()`
# said so loudly, and that note exists to mark the case worth knowing about.
#
# And the poll's claim is now bounded to what its one read can support. `CGEventTapIsEnabled` catches
# a tap **disabled** silently; it cannot catch one **enabled and deaf** — created successfully,
# reporting itself enabled, delivering nothing. That state is not hypothetical and this package
# asserts elsewhere that it exists: a mask cleared at creation before the grant (the reason
# `accessibilityGrantChanged()` re-creates rather than re-enables), and Secure Input. In toggle mode
# the uncaught shape is still a 120 s hot mic. A test measures the gap — 120 polls, a hot mic in both
# modes, a log with nothing to say — and it will fail when phase 6 closes it, which is how the limit
# moves on purpose rather than by nobody noticing.
#
# Mutation: 15 applied this round, 15 killed, including all three the re-review found live (the poll's
# ordering, its `aTapExists` half — which needed a source that violates the contract, since a
# conforming one can never reach the guard — and a failed re-arming logged as a first arming).
#
# It was 221 after hotkey-source phase 3 review round 1, which added eleven and fixed a Critical the review
# demonstrated: **the policy returned `.delivering` with no tap in existence.** After an `arm()` that
# found no Accessibility grant, a disable notification called `resumeDelivery()` anyway and believed
# the answer — so the return value said delivering, the health log said `.reenabled`, and every
# session afterwards started nothing. Both channels wrong in the same call, and it is the exact
# hazard the class's own `systemDidWake` doc names: healthy while deaf.
#
# The root cause was one flag doing two jobs. `isArmed` means *the owner wants a tap*, which survives
# a failed creation on purpose; there was no field for *a tap exists*, which does not. `aTapExists` is
# that field, written from one place — the single call to `start(delivering:)` — because two fields
# with four update sites would be the same defect with more places to hide. The fake now models the
# same truth (a tap that does not exist cannot be switched on) and the protocol states it, so the
# decision is above the seam in both halves rather than left for an adapter to invent.
#
# The other addition is a **~1 s health poll**, which `spec.md:57` puts in scope and which no phase of
# the plan had. It is the only thing that catches a tap dying with **no** notification of any kind —
# measured before it was built: armed, delivering, session in flight, tap dies silently, microphone
# open and machine `.recording` in *both* activation modes. In toggle that is a two-minute hot mic
# bounded only by the ceiling, because toggle has no physical-key poll behind it. The policy half is
# built here; phase 5 owns the timer.
#
# It is also the one entry point that does **not** end the session unconditionally, and the test that
# matters most about it asserts the opposite of its seven siblings: a poll runs once a second for as
# long as Vocca runs, so a poll applying the class's rule without thinking would cut every session off
# within a second of starting. Both directions are pinned.
#
# Mutation: 34 applied this round, 34 killed, including all four the review found live — the `disarm`
# ordering hole (a third source call that pumps the run loop, now with a `duringStop` hook, and the
# hook's own placement pinned so it cannot model nothing), the fake's redundant second copy of one
# decision (deleted, so there is one copy and deleting it fails four tests), and the two entry-point
# table mutants that left a method covered twice and another not at all (closed by requiring the eight
# cases to produce eight distinguishable health logs, which pins `invoke` against `name`).
#
# It was 210 after hotkey-source phase 3, which added twenty-seven in TapHealthPolicyTests: the policy for a
# dying event tap, decided over an injected tap handle with no CGEvent call anywhere in it.
#
# H3, H4 and H5 are one test each per branch — a disabled tap ends the in-flight session and is
# switched back on; a re-enable that does not take is followed by a re-creation; a tapCreate that
# returns nil leaves as "permission missing" and not as silence — but the test that matters most is
# the one phrased over a closed set: **every entry point ends an in-flight session**, driven over a
# `CaseIterable` of all six, asserted against the microphone's own ledger. A tap that died may have
# dropped the key-up, and the key-up is the only thing that would have ended the session, so a
# session that outlives its tap is a hot mic with the widget insisting it is closed.
#
# Eighteen mutations were applied and fifteen died. Three shaped the commit. The ordering mutation —
# ending the session *after* the recovery rather than before it — **survived the first pass**, and it
# survived honestly: nothing arrives during a recovery in a test double, so both orders produce the
# same log. What kills it is the hazard the real system has and the double did not: switching a tap
# back on runs through CoreFoundation, CoreFoundation pumps the run loop, and the key event queued
# behind the disablement is delivered right there. So `FakeHotkeyEventSource` grew `duringResume` and
# `duringStart` — the counterpart of the audio ledger's `duringEndCapture`, for the identical reason —
# and with a stale key-up arriving mid-recovery the two orders differ: ending first leaves it ignored
# by a session already over, and ending afterwards lets an event that came through a tap Vocca has
# just declared untrustworthy end the session under the *user's* name. A `.keyUp` in the log for a
# release nobody made, and the log is the only evidence anyone gets.
#
# Two are honestly equivalent and are recorded rather than claimed. (a) A re-creation that calls
# `stop()` itself before `start` is behaviourally identical, because `start` is documented to do that
# already; the objection is that it second-guesses a contract whose failure mode is a use-after-free,
# which is a design argument and not a testable one. (b) Gating the end on `isArmed` is equivalent —
# but only *because* `disarm()` ends the session too. The two are joined: pin one and the other
# becomes vacuous, so the mutation that removes the end from `disarm()` (killed, three tests) is what
# keeps this one equivalent rather than live.
#
# It was 183 after hotkey-source phase 2 review round 1, which added one in HotkeyEventSourceTests: a second
# `start(delivering:)` on an already-started source tears the first down rather than leaving two taps
# installed. That is the exact call the tap-health policy will make — its charter is "if re-enable
# fails, tear down and re-create", and re-creating is calling `start` again — and a source that
# merely overwrote its sink there would leak a CFMachPort and a run-loop source and leave a second
# tap whose callback still points at the previous context, which is a use-after-free on the next
# keystroke reached by a caller who did everything the protocol documents.
#
# The round's Important finding added no test — it replaced a mechanism. The re-export rule held a
# list of five frameworks named after what they are, and review broke it: `@_exported import AppKit`
# planted in the real tree left the suite green at 182/0, because AppKit re-exports CoreGraphics. The
# proposed fix was five more names. Probing the SDK before adopting them (`swiftc -swift-version 6
# -typecheck` over `import <F>` plus each forbidden type) showed the list was wrong in *both*
# directions: the proposal would have added CoreServices, which carries no CGEvent type at all, while
# still missing SwiftUI — the one import VoccaUI certainly will have — and Foundation, which carries
# CFMachPort, the tap handle itself. So the list is gone and the rule is now "a file in Sources/ may
# re-export Vocca's own modules and nothing else", which cannot go stale and costs nothing because it
# fires only on `@_exported`; every module may still `import AppKit` freely. Seven planted
# `@_exported` lines now fail the suite where three used to pass, and reverting the rule to either the
# original five-name list or the review's proposed ten-name list is caught by the control.
#
# It was 182 after hotkey-source phase 2, which added seventeen: eleven in HotkeyEventSourceTests for the
# HotkeyEventSource seam and the session driven through it, and six in HotkeySeamBoundaryTests
# hardening H7 against four further ways out of a text lint.
#
# The eleven are the C1 acceptance re-run over the seam the real tap will implement — 100 synthetic
# key-down/key-up pairs at 80 ms to 60 s, through a fake source into the shipped sink, watchdog and
# machine, with ~20,000 watchdog polls interleaved — plus **H6 pinned in both directions at the far
# end of the seam**. That last distinction is the point of the file: `SessionWatchdogTests` already
# pins propagation by reading the `SessionResponse` the watchdog returns, which is a claim about the
# machine's answer, not about the answer surviving the journey back out to the caller. A source that
# ignored the disposition it was handed passes every assertion phrased against the response and eats
# the user's whole keyboard anyway, so `applicationSaw` is built from what the *source returns* and
# every H6 assertion is made against it — with an always-swallowing and an always-passing sink run
# beside it as controls, because the merged aspect's suite was green at 119/119 with a hard-coded
# `.swallow` in the path.
#
# Twenty-seven mutations were applied and all twenty-seven died: the two hard-coded dispositions and
# the inversion (3, 10 and 10 failures), the effect dropped entirely, dropped only when swallowing,
# and dropped only for the outcome (3, 1, 3), the event never reaching the session (10), a stale
# disposition returned after driving it (5), the source ignoring its answer (10) or pre-filtering to
# the hotkey's key code (1), a stopped source swallowing rather than passing through (4), an
# unavailable start attaching the sink anyway (2), `stop()` not releasing it (1), the event forwarded
# with its modifiers stripped (10) or its autorepeat cleared (2), and six against the H7 lint. Two of
# them shaped this commit: a filter that never reported a violation survived in *both* new lint rules
# — the real-tree checks iterate an empty permitted list and a clean tree, so a predicate answering
# "never" left them green — which is why both are now named functions under a positive control. A
# third case added to `HotkeyEventSourceStart` and a `CGEvent` type planted in the seam both fail at
# compile time.
#
# One is honestly untestable and is recorded rather than claimed: a sink holding the `SessionMachine`
# directly instead of the `SessionWatchdog` is behaviourally identical, and the suite stays green.
# What stops it is the constructor signature — there is no way to build the sink without a watchdog —
# not a test.
#
# The six in HotkeySeamBoundaryTests close routes a reviewer would construct next. A `@_exported
# import CoreGraphics` contains no forbidden identifier at all, because the module is not called
# CGEvent, so it puts the whole family in scope wherever the re-exporting module is imported with
# nothing for the identifier scan to see. A conformance declared on a CoreGraphics type in the
# permitted file is the typealias hole wearing a protocol: `any TapHandle` then reaches it from
# anywhere in Sources/. A `typealias` nested inside a type launders exactly as completely as one at
# file scope. And the walk is now proven to reach a violation planted in a subdirectory — which found
# a real defect in the scan itself: relative paths were computed by string subtraction without
# resolving symlinks, so a root reached through one (every macOS temp dir, and any repository checked
# out under one) yields mangled paths and an allow-list that silently stops matching.
#
# It was 165 after hotkey-source phase 1 review round 1, which added three in HotkeySeamBoundaryTests: H7's
# "exactly one permitted file" claim, enforced rather than left in a comment; a prohibition on a
# typealias in that permitted file; and its positive control.
#
# The typealias rule is the one worth explaining. The H7 lint matches identifier text, so once the
# tap adapter is on the permitted list, `public typealias TapHandle = CFMachPort` declared *there*
# is invisible everywhere else in Sources/ — verified: the aliased use site scans clean. One alias
# in one permitted file would reopen H7 across the whole tree with the suite green. `CGKeyCode` and
# `CFRunLoop` joined the forbidden prefixes for the same reason: both carry the seam, and CGKeyCode
# looks harmless because it is only a UInt16 typealias.
#
# The round's Important finding added no test — it added two assertions to an existing one. The
# 30-count guard ran on the *array* while the set comparison ran on `Set(map(\.code))`, so a
# duplicated fixture row made the array 30 and the set 29, and an implementation missing kVK_F20
# passed 13/13 with F20 bindings silently dead. Reproduced exactly, then closed by asserting the
# de-duplicated cardinality of both the codes and the names. Same class as the controlBit superset
# mutation this phase set out to close — a cardinality guard over a container that admits duplicates
# — closed for the flag constants and missed for the key codes.
#
# It was 162 after hotkey-source phase 1, which added nineteen: thirteen in HotkeyFlagTranslationTests for the
# event-flag translation and the founder's `fn` rule, four in HotkeySeamBoundaryTests for acceptance
# H7, and two in ModuleBoundaryTests.
#
# The two in ModuleBoundaryTests are a *replacement*, not an addition. VoccaHotkey stopped being a
# leaf module in this commit — it implements a seam VoccaCore owns, so it depends on VoccaCore — and
# leaving it in `leafModules` while it did so was impossible. Rather than delete the coverage, rule 3
# restates it with exactly one import exempted, and its positive control runs it against a map that
# violates it. Measured: with VoccaHotkey importing VoccaAudio, rule 3 fails exactly as rule 2 did.
#
# Of the thirteen, one is there because of a mutation that survived the other twelve. Changing
# `controlBit` from 0x0004_0000 to 0x0004_0001 — a transcription slip, not sabotage — was invisible
# to a table driven by known-good flag words, because `rawFlags & bit != 0` still matched whenever
# the real bit was set and nothing in the suite ever set bit 0. Sweeping all 64 bit positions and
# requiring that exactly six produce anything is what pins the constants. Six further mutations were
# applied and all six died: a key code dropped from the implicit-`fn` set (3 failures), forward-Delete
# confused with backspace (5), the `fn` strip made unconditional (12), `kVK_Function` wrongly added to
# the set (3), an unrecognised bit folded into a modifier (2), and a CGEventFlags type planted in code
# (H7, 1).
#
# It was 143 after task 7, which put VoccaCore's real work inside the zero-network invariant. The probe now
# drives one complete session — press, three watchdog wakes, release, custody — through the real
# SessionMachine and SessionWatchdog, and ZeroNetworkTests asserts the post-condition it reports.
# The added test is the guard on that assertion: the expected post-condition is one string, and
# strings that appear in a failing diff get regenerated, so it is read back and refused unless it
# still describes a session that captured audio, handed it to custody and released the microphone.
# Fourteen weakenings of it were applied and all fourteen died.
#
# It was 142 after task 6's review round, which added one in SessionMachineTests: the stale-claim valve, in
# toggle. Two mutations that skipped it in that mode survived 141/141. The valve is *more*
# load-bearing in toggle than in hold-to-talk and was tested only in hold-to-talk — a stale claim
# there lives at most one poll interval, because `observePhysicalKey(isDown: false)` clears it, and
# in toggle there is no poll, so a fresh press is the only thing that ever releases it. Until then
# every press of the hotkey's key code is swallowed instead of typed.
#
# It was 141 after task 6 itself, which added twenty for toggle mode: seven in SessionDecisionTests (including a
# second 144-row truth table, because the two modes are two policies and a row given to the wrong
# half of a combined table would read as a deliberate difference), five in SessionMachineTests, seven
# in SessionWatchdogTests, and one in SessionVocabularyTests. Four of them carry the mode's whole
# risk: the ceiling is driven wake-by-wake *through the watchdog*, because a toggle branch that
# returns `.unchanged` instead of ticking passes every rules test and every machine test that ticks
# directly; the physical key is asserted never to be read in toggle with a hold-to-talk run beside it
# as the positive control; the cost of having no rule (f) is measured rather than argued — one poll
# interval against 700 of them for the same lost stopping gesture; and a stalled clock, which task 5
# measured as costing hold-to-talk nothing beyond the ceiling, is shown to remove the *only*
# unconditional backstop toggle has.
#
# It was 121 after task 5's second review round, which added two in SessionWatchdogTests — both about the
# direction of propagation the first round left unpinned. The tap delivers *every* key event to the
# watchdog, because stop rule (c) applies to any event whose flags drop the modifier, so a wrapper
# that hard-coded `.swallow` would eat the user's entire keyboard in every application. Round 1
# asserted propagation only for keys that are supposed to be swallowed; that mutation survived
# 119/119. Now an event the machine passes through is asserted to reach the application across that
# seam, in three states, and a key event delivered from inside the handoff gets the machine's own
# answer rather than a fabricated constant.
#
# It was 119 after task 5's first review round, which added two in SessionWatchdogTests. A clock that never
# advances disables the ceiling outright while every other mechanism keeps working — `elapsed`
# accumulates deltas, so stalled readings do not delay the ceiling, they remove it — and the test
# measures the half that bounds the damage too: the poll reads no clock, so it still ends the
# session the moment the key comes up. And every input a session owner has now arrives through the
# watchdog, including the key events that are the only thing that can *arm* it; that test pins the
# arming path and that cancellation still closes the microphone.
#
# It was 117 after task 5 itself, which added thirteen in SessionWatchdogTests: the watchdog policy — when to poll,
# what a release means, and how the system triggers map. The two that are not obvious from that
# list are the ones that make the rest mean anything: a **positive control** proving the hot-mic
# meter can detect a session that did stay open (a run whose only difference is a seam that never
# reports a release), and a measurement of what a backwards clock costs — three backward steps cost
# exactly three poll intervals, and a step smaller than an interval costs only its own size.
# `MonotonicClock.swift`'s "at most one tick interval" is per jump, not per session, and this is
# where that is measured rather than restated.
#
# It was 104 after task 4's first review round, which added two in SessionMachineTests: a stop arriving inside
# the microphone opening is now applied the moment the session exists rather than dropped (the
# review measured the real recovery for a dropped `.tapDisabled` as the 120 s ceiling, not the one
# poll interval the code claimed), and the bookkeeping on that same re-entrant path is pinned.
#
# It was 102 after task 4 itself, which added twenty-five: twenty-three in SessionMachineTests for
# the session state machine and its custody funnel, and two in CoreBoundaryTests — that a SessionOutcome is
# constructed in exactly one place in VoccaCore, and that the module reads no standard-library
# clock. The second of those closes a gap the import allow-list structurally cannot: ContinuousClock
# and SuspendingClock need no import, so `ContinuousClock().now` inside the session machine would
# leave the ceiling untestable with the boundary lint green.
#
# It was 77 after task 3's second review round, which added one: the dictate and converse bindings of
# PRODUCT_SPEC.md:127 must not match each other's press. Starting a session now requires an *exact*
# match on the bindable modifiers (locks masked), because superset semantics let one press match two
# configured bindings — and the direction that matters types speech meant for the agent into the
# focused field.
#
# It was 76 after the first review round, which added one: a multi-modifier chord must be matched as a
# whole and not in part. Every other test configured a hotkey with one modifier or none, and for
# those a chord predicate meaning *intersects* is indistinguishable from one meaning *contains all*
# — the suite was green at 75/75 with that defect in place.
#
# It was 75 after task 3 itself, which added twenty-three: twenty-one in SessionDecisionTests for
# the decision function, and two in CoreBoundaryTests (no mutable global state in VoccaCore, and
# the SessionOutcome source pins).
#
# It was 52 after task 2, which added sixteen: six in CoreBoundaryTests and ten in
# SessionVocabularyTests. (That one passed through 48 and 51 mid-task; review round 1 added the
# transitive re-export rule with its positive control and the autoclosure check, round 2 the
# CapturedAudio constraint.) It was 36 after the package-root-helper consolidation (task 1), and 33
# before that.
#
# It was 822 when the dictation-loop branch forked, and the probe-full-cycle aspect raised it to
# 823: one new test — `testTheAssertedCyclePostConditionStillDescribesACompleteDictationCycle`,
# the guard-the-guard that reads the full-cycle post-condition back and refuses a version that no
# longer describes a cycle which started, captured, transcribed with the stub's attribution,
# delivered through a real rung, and never touched the failsafe, the handoff or the download
# session. The extended `testDefaultConfigurationMakesZeroNetworkConnections` assertion is the
# same test, grown.
#
# It was 823 by the dictation-loop review-closure commit that routes the session's cancel key:
# eight tests. Six in SessionKeyPolicyTests pin "Escape is a session key" two-sided, in the
# tap-policy layer (`VoccaHotkey`, the H7 shape — the adapter stays decision-free): a fresh
# Escape key-down is the cancel gesture, the closed set of near-misses is not (autorepeat,
# key-up, flagsChanged, the hotkey's own key, a letter), the session key is swallowed while
# something is in flight and passes through over an idle Vocca, a non-session key passes through
# in both states, and the two dispositions are not collapsed into one. Two in DictationLoopTests
# close the route through the composed root, the `PRODUCT_SPEC.md:129` acceptance: Esc during
# RECORDING delivered **through the tap** ends the session `.userCancelled` (the only
# `EndReason` permitted to discard), closes the microphone, swallows the key — the focused app
# never sees it — and injects nothing; Esc during TRANSCRIBING cancels the in-flight transcribe
# parked on `GatedTranscribeEngine`'s real sleep, the engine observes the cancellation, and a
# cancelled transcription never injects, never notices and returns the widget to IDLE. The
# floor moves 823 → 831.
#
# It was 831 by the dictation-loop review-closure commit that wires the live pill into the
# composition root: five tests. Four in WidgetPanelBindingTests pin the store↔window binding —
# show/hide follows the reducer state in both directions (IDLE → RECORDING → IDLE), OPENING and a
# terminal notice also order the window front, and the pill is non-activating and **can never
# become key** — that last one is a caught defect, not a formality: a titled NSPanel can become
# key by default, so the shipped panel's "never takes focus" (`PRODUCT_SPEC.md:22`) was inherited
# rather than real, and `WidgetPanel` now overrides `canBecomeKey` to `false` — the exact inverse
# of `FailsafePanel`'s override. One in DictationLoopTests is the composition recipe: the root's
# `liveWidget` is bound (identity, not type) to the same store the effect stream folds and to the
# injected level source, `configure` created no window, and the first non-IDLE fold through the
# real effect stream constructs the panel and it orders itself front. The window itself is glue
# executed by nothing in CI (the precedent); the binding and the recipe are the tested half, and
# the zero-network probe still drives `configure` with no window created (the panel is lazy).
# The floor moves 831 → 836.
#
# The floor moves 836 → 894.
#
# The deterministic-cleanup rules-engine aspect raises it: the raise absorbs the cleanup seam's
# five tests (its plan deferred the raise to M8) and this aspect's thirteen — the B1–B12
# acceptance tables of `RulesCleanupTests`. `pipeline-wiring` (M8) will ratchet further to its
# own total — the ratchet working, not a conflict.
#
# The deterministic-cleanup user-dictionary aspect raises it again: the B1–B4 semantics and
# round-trip tables of `UserDictionaryTests` (eight), the real-store B5/B6/B8 tests of
# `DictionaryStoreTests` (eleven) and the FileManager seam's planted-tree negative control
# (one) — the suite executes what this aspect shipped, so the floor follows it.
#
# The deterministic-cleanup pipeline-wiring aspect raises it to 925: the pipeline's cleanup
# contract tests (eight, B1–B8-pipeline) and the ShippingCleanup contract tests (three, B10).
# The floor now equals the suite again — the latency-instrumentation gap (40 tests shipped
# unfloored) is closed for this aspect, per the review finding `prd.md:120-123`.
#
# The deterministic-cleanup eval-harness aspect raises it to 934: the pairwise-preference
# comparator's decision table (nine, B1) — every blind-answer × presentation row, the oracle's
# four rows, the exact percentage arithmetic (3 of 4 ⇒ 0.75), the tie-excluded denominator, the
# named `noPreferenceSample` error on all-tie and empty runs, and the seeded presentation
# order's determinism (the blindness mechanism's determinism half).
#
# The same aspect raises it to 940: the corpus loader's contract (six, B2) — discovery over a
# scratch corpus at the vacuity minimum with `dictionary.json`/`FIXTURES.md` ignored, the
# `missingCleanTarget` / `missingClassTag` / `unknownClassTag` loud failures naming the pair,
# `noPairsFound` on an empty directory, and the `corpusBelowMinimum` vacuity guard with its
# at-the-minimum success row.
#
# The same aspect raises it to 943: the provisioning script's contract (three, B5) — the
# deterministic two-run byte-identical generation over scratch goldens (24 pairs, clean side
# byte-equal to the golden, the injection actually happening), the planted raw-preferred pair
# emitted with raw == clean, and the loud rejections (unknown class directory exits 2 naming it,
# an empty goldens tree exits 1, neither creating an output directory).
#
# The same aspect raises it to 949: the provisional targets and the latency gate (six, B5/B6) —
# the stand-in corpus cleaning under the provisional p50 budget, the seeded-slow rule genuinely
# failing the gate (a gate that cannot fail proves nothing), the gate consuming the provisional
# table, the table's own existence and values, the real run consuming the preference minimum,
# and the single-source scan pinning `0.80` to the named table and its pinning test.
#
# The same aspect raises it to 954: the headless stand-in run (four, B3) — the whole-corpus
# score with the recovery guarantee (every non-planted pair cleaned, the per-class tallies
# covering all six classes, the percentage equal to the scorer's arithmetic), the planted pair
# counted as a loss through the real engine, the two-run determinism, and the printed record
# (exact percentage, seed, per-class lines) — plus the eval-family no-`URLSession` lint row in
# ModelDownloaderSeamTests (one), the family's empty-permitted-set confinement.
#
# The same aspect raises it to 958: the env-gated real run (four, B4) — the missing-pairs-
# directory loud failure naming VOCCA_CLEANUP_EVAL and the smoke step, the ballot-and-verdict
# flow (verdicts follow the comparator's mapping for the printed seed, the run records and
# never gates on a losing ballot), the missing/unknown-answers loud failures, and the
# env-gated test itself (visible skip without the variable, hard failure with a broken
# directory, wav-sidecar engine-attribution guard, recorded comparison line when complete).
#
# The llm-transport aspect raises it to 971: the LLM transport seam's contract tests (eight,
# B1/B3/B4) — the seam round-trip through the stub, the `Sendable` existential compile pin, the
# closed-and-distinct error vocabulary, `serverStatus` carrying its code, the stub emitting
# every failure mode, the default POST method, the recorded request's URL/method/headers/body,
# and the hang mode parking a call at the gate until release.
#
# The ollama-provider aspect raises it to 985: the Ollama cleanup provider's contract tests
# (fourteen, B1-B5) — the identity/network/budget declarations, the request shape over the stub's
# ledger (`api/generate`, the JSON body, the pinned prompt prefix), the happy path, the seven
# failure modes throwing (unreachable/serverStatus/invalidResponse passed through, malformed
# JSON, missing response key, empty and whitespace-only responses), and the two pinned prompts'
# byte-fidelity.
#
# The byok-provider aspect raises it to 1010: the BYOK cleanup provider's contract tests
# (nineteen, B1-B8) — the identity/network/budget declarations, the request shape over the stub's
# ledger (the configured endpoint, the `Authorization: Bearer <key>` header, the chat-completions
# body with the pinned system instruction), the nil-model omission, the happy path, the key
# absent ⇒ `.keyUnavailable` and key-throws rethrow rows (both with no recorded request), the
# 401/403 ⇒ `.unauthorized` mapping (exactly one request — never a retry — and no key in the
# error), the seven remaining failure modes throwing (unreachable/serverStatus(500)/
# invalidResponse passed through, malformed JSON, missing choices, empty choices, empty and
# whitespace-only content), and the B8 key-hygiene sweep (the sentinel rides the wire and
# appears in none of the error descriptions across every failure path) — plus the six-test
# Security seam row (tree-wide scan, one-file-per-seam, two-sided pin, planted-identifier
# negative control, the planted-tree "another file" control, comment-strip control).
#
# The cleanup-chain aspect raises it to 1017: the rules-then-LLM cleanup chain's contract tests
# (seven, B1-B7) — the rules-only passthrough (identity/network/budget from the rules provider),
# the chain composition (the LLM stub receives the rules output as its transcript, its result
# returned), the LLM-throws degrade to the rules output, the empty/whitespace LLM output degrade,
# the cancellation rethrow (a genuinely-cancelled task rethrows CancellationError rather than
# returning a stale rules result), the identity/network/budget propagation from the LLM stage,
# and the never-empty rule (an empty or whitespace rules output skips the LLM stage entirely).
#
# The cleanup-config aspect raises it to 1037: the config types' decode table (nine, B1-B2 —
# the kind round-trip with pinned raw values, the unknown-kind loud degrade, the valid full
# config with unknown keys tolerated, the silent rules config, the ollama-without-model, the
# byok-without-endpoint, the wrong-typed field, the non-dialable endpoint, and the never-throws
# sweep), the store's load contract (three, B3 — the silent missing-file default, the valid-file
# decode, the corrupt-file loud degrade that never rewrites the file), the resolver's resolve-once
# and decision table (seven, B4-B5 — the single-flight no-re-read proof, the absent-file/rules/
# ollama/byok resolution rows, and the two loud degrades), plus the FileManager seam table's
# exact-three-seams pin (one, B6 — the config row joined the table).
#
# The egress-badge aspect raises it to 1048: the egress badge's reducer contract (seven, B1-B3,
# B5 — the .none default, the active-state endpoint, the egressChanged set, the no-other-action-
# touches-egress enumeration, the no-dismissal enumeration, the wiring's explicit clear, and the
# survives-a-full-session fold), the store's setEgress fold (one), and the badge copy's
# byte-fidelity (three, B4 — the U+2601+U+FE0F glyph, the spec-pinned hover template, and the
# endpoint interpolation).
#
# The root-wiring aspect raises it to 1052: the composition root's cleanup wiring contract
# (four, B4 — the fromResolvedProvider fold for a network provider and for an offline provider,
# the absent-config resolve ⇒ rules ⇒ .none fold through the widget store, and the ollama-config
# resolve ⇒ requiresNetwork ⇒ .active(endpoint:) fold through the widget store), while the
# zero-network probe's own cycle report now carries `egress=none` on the default path.
#
# The widget-streaming aspect's Phase 2 raises it to 1068: the widget reducer's streaming-partial
# contract (WidgetStateReducerTests, eight) — the partial fold into RECORDING and TRANSCRIBING,
# the truncation at exactly `WidgetTiming.maxPartialCharacters` (the cap pinned both directions
# from the one named constant), the clearing rows (adopting IDLE/DELIVERED/a notice), the keeping
# rows (adopting RECORDING/TRANSCRIBING), the never-into-DELIVERED pin, the state-carries-the-
# text pin for the view's Reduce Motion choice, the dropped-outside-the-live-states row, and the
# closed-set fold's new `.partial` action under the invariant that provisional text rides only
# over RECORDING/TRANSCRIBING.
#
# The warm-start aspect's Phase 1 raises it to 1060: the warm-start ratio evaluator's contract
# table (WarmStartRatioTests, eight) — the within / exactly-the-bound-inclusive / exceeds-with-
# the-bound-named rows of the decision table, the two insufficient-samples rows (an empty side
# is never fabricated into a ratio, the `notPresent` precedent), the median pin for the
# steady-state side (the p50 discipline), the target's own value pin, and the single-source
# scan that keeps the bound's literal in exactly the named table and its pinning test.
#
# The first-run-permissions aspect A1 (flow-reducer) raises it to 1153: the onboarding
# flow's decision table (OnboardingReducerTests, 26) and its pinned copy
# (OnboardingCopyTests, 13). The reducer tests that justify the raise are the resume
# matrix (begin/windowClosed folded from every step × every status combination, the S3
# "resume at the first incomplete step" rule pinned in both directions), the M5c
# restart-offer invariant (restartOffered is only reachable from grantedNotArmed, driven
# over the whole closed set), the M4 completion pin (tryItSucceeded is the only transition
# that sets completed, swept over the closed set), the model state's terminality
# (straggler rejection after skipped/committed/failed with M7's fresh-download door), the
# M7 refusal rows (absent/failed/skipped refuse with .modelUnavailable, committed/in-
# flight are ready), and the closed-set totality fold over representative states at every
# step. The copy tests pin §6 byte-for-byte (PRODUCT_SPEC.md:211-244), including the ⌥
# (U+2325) and ≈ (U+2248) characters as-is, plus the two NEW-COPY surfaces (the M5c
# three-state line and the M7 model-unavailable line) to their documented sources.
#
# The first-run-permissions aspects A2 (permission-reads) and A3 (completion-store)
# raise it to 1178: A3's completion flag store (CompletionFlagStoreTests, six — absent →
# false, markComplete → true, idempotency, Boolean-under-key storage, cross-instance
# persistence, the frozen-key pin) plus its UserDefaults seam family (six seam-table
# rows: the two-sided pin, the exactly-one-file test, the tree-wide escape scan, the
# planted-identifier negative controls, the comments-stripped test), and A2's
# permission-read mapping (OnboardingPermissionReadsTests, five — the (trusted,
# tapArmed) three-state accessibility table and the microphone 4→3 mapping), the pane
# URL pins (SystemSettingsPaneTests, five) and the microphone-authorization translation
# (MicrophoneAuthorizationTests, three). The A2/A3 floor raise lands in one integrator
# commit after both aspects, because both agents shared the floor line.
#
# The first-run-permissions aspect A4 (try-it-target) raises it to 1186: the
# onboarding injector's full-cycle contract (OnboardingInjectorTests, eight) — the
# completed session's transcript delivered into the sink with a *delivered* record
# (the vocabulary-artifact rung pinned, never a failsafe hold and never a fabricated
# failure), the cancelled-during-TRANSCRIBING row (nothing delivered, record
# `.aborted`, the asked engine attributed), the two empty-skip rows (empty captured
# buffer decided before transcribe, the engine's own empty answer — the sink is never
# asked on either), the resolve row (delivery reaches the sink regardless of the
# focused-app read — nothing focused and Secure Input included, so none of the
# ladder's rung-0 refusals leak into the onboarding path), the honest-failure row (a
# refusing sink surfaces `.reasonOnly(.exhausted)` and finalizes `.failed` — never a
# fabricated delivered), and the composition pins (`injectorComposition`: complete ⇒
# ladder — the onboarding injector is never reachable when the flag is set —
# incomplete ⇒ onboarding sink). The probe's `PROBE-CYCLE` post-condition is
# byte-identical by construction: it is produced by the probe's own cycle drive
# composing its own `LadderInjector` (`DictationCycleDrive.swift:379-389`), which A4
# does not touch.
#
# The first-run-permissions aspect A5 (onboarding-window) raises it to 1208: the
# onboarding store's fold contract (OnboardingStoreTests, eleven) — the WELCOME
# opening state, the closed-set route through the reducer, the injected-read
# refresh with the armed-fact feed's three-state mapping (`TapHealth !=
# .permissionMissing` → armed input, M5c), the mic read through the pure seam, the
# no-reads-on-fold pin (the store never calls a system API), the completion write's
# exactly-once and no-other-writer pins (R4), and the advance rule's rows
# (permissions-met → MODEL, committed → TRY IT, never at WELCOME, never over the
# M7 refusal, close-resumes-and-never-uncompletes) — and the onboarding window's
# headless contracts (OnboardingWindowContractTests, ten) — lazy construction
# (built only on show — `configure` stays window-free), the activation-policy
# dance routed through the seam (.regular on show, .accessory on every close, S2),
# close-folds-resume (S3), canBecomeKey (the focus-taking window — TRY IT's field
# needs the keyboard), restart single-fire per presentation with the re-arm on
# re-show (M3/R2), the stray-restart no-op, and the TRY IT delivery wiring
# (delivered text appends to the field and completes — G5; a second delivery
# appends; a delivery with no registered destination fails honestly — the A4
# refusal, tryItFailed folded, never a fabricated success; and a delivery to a
# **closed** window refuses — the A4 "binding is gone" shape, completion never lands
# behind a closed window). The A4 stand-in
# (`PendingOnboardingSink`) is gone: the real sink is the window's field binding,
# registered at window construction. The zero-network probe stays green by
# construction: `configure` builds the window-free store and sink, the model-
# presence fold is a disk read, and the window itself is never constructed by
# `configure` or `main` (M9 — the download starts only from the window's MODEL
# step, user-initiated).
#
# The fix/dictionary-last-row change raises it to 1210: the settings Dictionary tab's
# save-over-existing regression (DictionaryStoreTests, two) — the second save after the
# first must replace the committed file rather than fail with "a file with the same name
# already exists" (the real adapter's commit is now the atomic replace, not `moveItem`,
# which refuses an existing destination), pinned both as the empty-dictionary case (the
# reported remove-the-last-row bug) and the one-row-of-several case.
#
# The store-seam aspect (C8) raises it to 1274: the gate-resolution amendment
# (InjectionStrategyTests, two — the bundle-ID key the store upserts by and the Codable
# round trip the strategies.json schema depends on), the strategy store contract
# (InjectionStrategyStoreTests, fifteen — the atomic temp-write→rename pair for update and
# save, the byte-stable save, the torn update leaving the previous committed content, the
# missing file's silent empty load, the corrupt-element/non-object/unknown-version
# tolerances with their loud-log counts and byte-unchanged pins, the stray-temp never-read,
# the real-store round trip, the refused-write throw, the cap refusals for new apps with
# known apps flowing on both stores and the refused file untouched, the cap-bypassing
# wholesale save, the ephemeral end-to-end reset, and the maximumRememberedApps
# single-source definition scan), and the four-seam FileManager exact-set pin
# (journal/dictionary/config/strategy, S15).
#
# The `memory-order` aspect's read side adds fifteen (1274 -> 1289): twelve in
# MemoryBackedInjectionStrategyOrderTests (learned-tried-first with its unlearned control,
# demote-on-fail driven through the real LadderInjector and the real decision, the re-probe
# rediscovery pinned inclusively on both sides of the window with the restored rung's window
# dropped, the failed re-probe's fresh window, the seeded hostile applications on a first
# dictation *and* their launch-minted window against an unseen app's absence of one, the
# promotion flow with both gates asserted at every step, the failed probe and the unverified
# silent lie that must not promote, the failsafe's absence across the closed projection space,
# the never-demoted clipboard and never-empty order, the learned entry beating the seed, and
# the absent-file path compared row by row against the shipped C4 order), and three in
# SeededHostileAppsTests (the exact two identifiers, disjointness from the allowlist seed,
# and the reverse-DNS spelling that a display name would fail).
#
# The aspect's write side adds six (1289 -> 1295): InjectionStrategyRecordingTests' rung-0
# refusals writing nothing and leaving no row at all, the delivered candidate marker and the
# exhausted ladder's demotion derived from its intact trace, the gated-store proof that the
# injector returns while the persist is still parked, the handoff-refusal residual still
# reaching the seam, the in-memory apply the next projection reads before any disk write, and
# the chained persists landing in order when two are released from one gate together.
#
# The aspect's wiring adds five (1295 -> 1300): the identity pin that the order slot, the
# accessibility rung's gate and the recorder are one object; the C4 factory still building a
# ladder that learns nothing; a promotion recorded through a factory-built ladder reaching the
# gate a window later; and the custody chain's extracted assembly, which must load the store
# before it builds the ladder and must leave an absent strategies.json unwritten. The probe's
# `strategy=absent` field rides the existing whole-line assertion and its guard-the-guard test.
#
# The `apps-tab` aspect adds thirty-three (1300 -> 1333): seven copy pins (the three health
# labels byte-for-byte from PRODUCT_SPEC.md:275, the reset button's one permitted deviation
# from the spec's prose, the picker reusing the health vocabulary rather than a second dialect,
# the overridden/learned badges being distinguishable in words, the honest empty state, the
# save-error surface and the column headings); twenty reducer rows (the load/empty/opening
# states, name-sorted rows with a bundle-ID tiebreak, the health mapping for every effective
# first rung including the two that must read alike, the settled health under a due re-probe,
# override set/clear/unknown-app/unrecognised-order, the S2 freeze driven through Core's own
# record fold, reset dropping learned rows while preserving pins, save failure and its intact
# rows, and the closed-set totality/equality pins); three SettingsTab pins (the five tabs in
# reading order, the Apps tab's label and symbol, and every tab's title/symbol/id being
# distinct); and three for the memory's wholesale-replace write path (the live ladder sees the
# pin, the store is handed exactly what the caller decided, the seed is re-folded into memory
# only, and a refused save throws where the Apps tab can show it).
#
# The `matrix-smoke` aspect adds eight (1333 -> 1341), all of them about the harness rather
# than the matrix: the script parses, the self-check passes and states both numbers the >=95%
# bar is made of, `--dry-run` exits zero on a machine with none of the twenty applications (a
# CI runner is exactly that machine), and an unknown argument or row name is refused loudly
# rather than starting a twenty-application run. The last three plant a violation in a copy of
# the shipped script — a renamed row missing from the checklist, a known-hostile row expecting
# a rung, an invented rung — because a self-check that cannot fail proves nothing.
#
# The tier-keying aspect adds eleven (1345 -> 1356): the collision the two Whisper manifests
# carried — one directory and one verified marker for two different artifacts — plus the
# per-tier presence, disk-usage and removal queries the Speech tab asks, and the uniqueness
# guard that stops the class recurring. The guard's own planted-duplicate row is included: a
# gate that cannot fail proves nothing.
#
# The bundle-identifier verification adds four (1341 -> 1345): the seed cross-check caught in
# both directions (a row claiming a hostile seed the Swift data does not name, and a seeded
# application marked unseeded), a display name planted where a bundle identifier belongs, and
# `--verify-bundle-ids` itself run against this machine's installed applications — the only
# check in the repository that can tell a correct identifier from a plausible one, and the one
# that would have caught `com.google.docs` before it reached a plan.
#
# The settings-store aspect adds nineteen (1356 -> 1375). Eleven are the Core vocabulary's: the
# on-disk spelling of every tier and every activation mode pinned as a literal rather than asked
# of the enum, which is the only form of the test that a case rename cannot pass through; the
# pairwise-distinctness guard for each type, each caught with a planted collision because a guard
# that cannot fail proves nothing; the round trip over allCases, so a case added without a decode
# arm is a setting the user can choose and lose; the tolerant decode's three answers, where the
# assertion that earns its place is the loud one — an absent value is the shipped default reported
# to nobody, an unreadable one is the shipped default plus a report naming the string it rejected,
# and a silent reset is the failure the rule exists for; and the pin holding the duplicated
# activation default against the root's DictationLoopRoot.defaultMode, which the test target is the
# one place that may import both modules to check.
#
# Eight are the adapter's, and all but one are about the half only the adapter can get wrong: a
# written value read back from a fresh instance rather than the one that wrote it, the silent fresh
# install, the unknown identifier reported loudly through the store's own injected log, the two
# frozen keys and their distinctness, and the rule that a failed read never rewrites what it failed
# to read. The load-bearing row is the stored value of the wrong type. `string(forKey:)` answers nil
# for a stored array exactly as it does for a key never written, so a corrupted preferences file
# would be indistinguishable from a fresh install and would reset a user's settings in silence; that
# test fails on its own against the obvious implementation, which is how it was written.
#
# The engine-resolution aspect adds twenty-six (1375 -> 1401), of which the load-bearing few are
# worth naming. The readiness latch became two-way — a switch has to be able to close the gate it
# could previously only open — and the test that guards the dangerous direction is a scan of the
# shipped source rather than a behavioural check: a behavioural test can only exercise the openers
# that already exist, and the hazard is the one nobody has written yet. Planting a second opener
# fails it, in either spelling the type has used.
#
# The sharpest row is the stale-preparation race. The launch preload can still be warming Parakeet
# when the user picks Whisper; the switch replaces the resolver and starts a second preparation, and
# then the first one succeeds — for a resolver nobody is using. With the guard removed the test
# fails three ways: the gate opens over an engine that was never prepared, a pipeline is installed
# over the replaced one, and a press really does open the microphone. That is the whole reason the
# row exists, and it is the reason the resolver is re-compared after every suspension rather than
# merely swapped.
#
# The rest are the wiring: five hardcoded sites collapsed to one read, pinned by counting the reads
# rather than checking a value — two sites reading differently is the failure a five-site change
# invites, and one read cannot produce it; the activation mode read at launch and written back, each
# row driving a real chord through the tap so the assertion is which microphone opened rather than
# which mode the root claims; and a preparing state distinct from an unavailable one, because after
# a switch the model is on disk, nothing is wrong, and an icon reporting "no model" would tell the
# user their switch broke something. One test was deleted with the duplication it guarded: the
# shipped activation default no longer exists twice.
#
# The speech-tab aspect adds twenty-six (1401 -> 1427). Fourteen are the tab's own decision table
# and five its words, and the pair worth naming there are the two that could not have been written
# against the picker that already existed: presence is keyed by *tier*, so one Whisper tier being
# on disk must never make the other read `[ installed ]`, and `EnginePickerState` keys by engine —
# one slot for both rows, which cannot express the distinction at all. Planting the engine-keyed
# answer fails it. The management controls are asserted to be the spec sentence's own phrases
# rather than three fresh literals, because two spellings of one string is how a copy change lands
# in the prose and never on the buttons.
#
# The four load-bearing ones are the agreement rows. Each drives **one composed root** into an
# in-between window and asserts what the Speech tab, the menu bar and the next press say
# *together*, in a single comparison. Three separate tests could not do it: each would pass while
# the surfaces described different instants, which is this repository's dominant bug class and the
# reason M11 calls the window a must-have. They found two real defects on the first run. The pill
# was left stranded in OPENING by every refused press — the widget reducer has no time-based
# transition in it by design, and the router presented the failsafe panel without telling the
# widget anything, so the pill went on claiming a microphone was opening until the next press. And
# the menu bar had no word for a model that was deleted: an unprepared engine read as
# `downloadingModel`, whose copy promises dictation "as soon as it finishes", which stops being
# true the moment a [Remove] button exists. The fourth row is the half a naive wiring gets wrong —
# a background download of an engine nobody selected must block nothing.
#
# The rest are the guards: removal refused while a dictation is in flight (and refused in the
# *plan*, not only in the button, so a caller that skipped the control is refused too), M12's
# cancel-then-remove expressed as a returned value rather than as three calls in the right order,
# and the wiring read out of the shipped source because `showSettings()` builds a window CI cannot
# construct. `DownloadProgressView.swift` was deleted whole — zero callers since C2 — and the
# count did not move, which is what confirmed it was dead rather than merely unloved.
#
# The verification-smoke aspect adds eight (1427 -> 1435), and seven of them exist so that the
# eighth means something. The eighth is the artifact check — every shipped manifest's declared
# digest and byte count against the bytes on a real disk — and it is env-gated on VOCCA_MODEL_DIR,
# so on this runner it does exactly one thing: it skips, visibly. That is the whole of what CI can
# honestly do with a 1.6 GB GGUF, and a silent pass in its place is what let a 2-byte config.json
# with the SHA-256 of the literal string {} sit in the Parakeet manifest for two weeks while the
# badge stayed green.
#
# So the seven are the gate proving it can fail, over files the suite synthesises and then lies
# about: a planted digest, two planted digests in one run with a clean file between them (the run
# must continue past a failure and past a success — a manifest from a partial provisioning run has
# more than one wrong line), a byte count that disagrees with the disk, a declared file that was
# never written, a directory where a file was declared, and the SDK-nested layout the Parakeet
# manifest uses — a verifier pointed at the version root alone would report a healthy install as
# thirteen missing files, fail for the wrong reason, and be switched off. None of them touches a
# network: the check reads local bytes, because a verification that fetched what it was verifying
# would prove only that the fetch and the manifest agreed with each other.
#
# The count is what a check of this shape costs. The manifests are unverified rather than
# defective, and the seven rows are the difference between being able to say that and guessing it.
#
# The cleanup-tab aspect adds sixty-five (1435 -> 1500), on the one surface ROADMAP.md principle 2
# says must survive an audit of the actual code paths — so the count is worth accounting for
# precisely rather than waving at.
#
# Seven give the config store a save path it deliberately shipped without, and two of those seven
# are the reason the other five are not decoration. Both blocks survive a save of either rung — a
# round trip CleanupConfig.tolerantDecode had promised in prose since C6 and nothing had ever
# checked, so switching to the local default silently cost the endpoint a user had typed. And the
# written document carries no key material under any spelling: the BYOK key lives in the Keychain,
# this is a plain file in Application Support a user is invited to open, and the absence is asserted
# rather than trusted to a type that might grow a field.
#
# Eight are F3 — the tab reported the literal "Built-in rules" regardless of what had resolved, so a
# user on Ollama or BYOK read the local answer while the widget's egress badge, folded from the same
# provider, correctly showed the cloud marker. Two surfaces describing one fact, and one of them
# lying. The load-bearing pair are the two directions of one rule: an endpoint is never rendered for
# a provider that does not dial (a degraded LLM block leaves a string in hand, and a cloud line over
# a provider that never dials is the badge's failure in reverse), and a provider that declares
# egress with no endpoint still says the text leaves — a surface that inferred the first fact from
# the second would fall silent, showing the reassuring local line, in exactly the case it knows
# least about. The wiring row is a source scan rather than a behavioural check, because the defect
# was not a wrong value: it was a literal no configuration could move.
#
# Twenty-five are the reducer and its copy. Every string is pinned byte-for-byte to
# PRODUCT_SPEC.md:263-274, and the one that earns its own test is the warning glyph, asserted as
# U+26A0 + U+FE0F rather than as a character that looks right: without the variation selector macOS
# draws a thin monochrome outline that reads as decoration, and a warning nobody reads is not one.
# The reducer's own load-bearing row is that the selection moves on saveSucceeded and on nothing
# else — the file is what the next launch reads, so a radio that moved on the click would need a
# rollback on every failure path, and the rollback nobody writes is how a user ends up believing
# they are on the local rung.
#
# Sixteen are R3, the one-time confirmation, and they are the ones this file would keep if it had to
# keep only some. Three planted mutations fail them: removing the gate, resetting the selection on
# decline, and treating a dismissal as agreement. The decline test drives from Ollama rather than
# from the shipped default on purpose — a rollback that reset to rules would pass a test written
# from rules and would silently take a user off Ollama for dismissing an unrelated dialog. The
# persisted half degrades an unreadable acknowledgement to *not acknowledged*, loudly, because the
# other direction spends an agreement the user never gave.
#
# Nine are the draft/config translation and the page's wiring — the seam where a settings surface
# most easily becomes a second copy of the config. The row that earns its place is that a blank
# block is not written at all: an ollama block with an empty model does not decode, and
# tolerantDecode degrades the *whole* config to rules with a loud log, so a user who typed a cloud
# endpoint and never touched Ollama would find their cloud rung silently off.
#
# What none of it proves is that any of this has been seen. The page is executed by nothing in CI
# (the window-server rule) and a dialog is not its decision table: whether it is legible, and
# whether SwiftUI presents it at all, are questions only a human at a window can answer.
# SMOKE_CHECKLIST.md section 15 (steps 105-110) is that execution, and step 107 is the one that
# matters.
#
# The removal-during-preparation fix adds one (1500 -> 1501), and one is the right number because
# the defect had exactly one shape. The stale-preparation guard had been asked only one question --
# "is this still the selected resolver?" -- and a *removal* changes no selection: the user deletes
# the model of the engine they are already using, so the preparation in flight is still holding the
# current resolver, passes the guard, and calls markEnginePrepared() over bytes that are gone. The
# gate reopens, the menu bar returns to "ready", and the Speech tab goes on offering to download the
# model it is claiming to run. Three surfaces disagreeing about one instant, which is the class
# EngineStateAgreementTests exists to make impossible -- and it is where the defect first showed
# itself, intermittently, because the race is a race.
#
# The new row is deterministic instead: the engine is held inside prepare() until the removal has
# been delivered, so the ordering is written down rather than hoped for. It sits beside the switch
# race in EngineSwitchTests because it is the same guard, and reading the two together is what says
# the guard has two reasons rather than one.
#
# Nothing was added for the drains that were corrected in the same commit, and that is the point of
# mentioning them here: EngineStateAgreementTests waited on the resolver's own isPrepared while
# asserting on the gate flag that markEnginePrepared() sets a turn later, so the wait could return
# before the thing it was waiting for. A drain must wait on what the assertions read. The same
# correction was applied to the one WarmStartLaunchTests drain that clears the way for a press; the
# two that assert on the resolver itself were left alone, because there the resolver is the subject.
#
# The streamed-vs-batch equivalence machinery adds twenty-two (1651 -> 1673): the pure comparison,
# the token-diff shape, the verdict decision (including the seeded unequal pair that must FAIL — a
# gate that cannot fail proves nothing), the run summary, the renderer, and the single-source scans
# for the placeholder tolerance table and the stream chunk constant. The env-gated real-run rows
# (steps 125-126's execution) count as executed only when they run; their skip path is the
# twenty-two's CI shape.
#
# The fixture-driving runner and its env-gated shell add eight (1673 -> 1681): seven runner rows
# over scripted engines (equal script → GO, unequal script → NO-GO without throwing, batch-only →
# all-VOID, and the loud named failures for a missing tolerance, zero finals, two finals and a
# misattributed transcript — invariant I1), plus the two-var-gated real-engine shell, which counts
# as executed on its skip path in CI.
#
# The suppression discipline adds four (1681 -> 1685): an unreadable suppression read voids every
# row with the "treat every number below as void" reason, a suppressed run records with the
# "SUPPRESSED — darwin background" label beside the numbers (never voided by throttling alone,
# never presented as clean), an unexpected priority records with its label, and the env-gated
# shell's skip names the provisioning script — the loud-instruction half of the gate.
#
# The key-up cost accounting adds two (1685 -> 1687): the injected clock's reads are
# deterministic, so the batch/key-up/streamed durations are pinned as exact hand-asserted deltas
# (the key-up cost = last chunk's delivery to the final, the honest finish()-decode figure), and
# the zero-partials note renders exactly when no partials were observed — "the key-up decode
# covers the full window (X ms)", a measured fact, not an assumption.
#
# The whisper streaming adapter's contract rows add twelve (1687 -> 1699): the eleven
# seam-double rows over StubWhisperContext's scripted streaming half (partials then one final;
# final equals batch by construction, engine half; mid-utterance end; empty stream; all-empty
# chunks; mid-stream decode failure; consumer cancellation; final-decode timing; missing-sample
# accumulation; transport silence; stream before prepare) plus the mapper's partial-flag
# passthrough row. The flip of WhisperEngineTests' supportsStreaming pin adds no count.
#
# The keep-in-tray option adds fifteen (1731 -> 1746): the quit policy's decision table
# (AppQuitPolicyTests, five — the option-off baseline where every quit terminates now and the
# tray return never runs; the refused unmarked quit returning to the tray exactly once; a marked
# intentional quit — the tray menu's Quit and the onboarding restart both mark — terminating
# whatever the option; the mark consumed by the quit it was made for, so a refused quit leaves
# the option still refusing; and the option asked at quit time rather than captured, so a toggle
# flipped while Settings is up is honoured by the next quit), the keep-in-tray tolerant-decode
# rows (PersistedSettingsTests, four — the "enabled"/"disabled" spellings pinned as literals,
# the round trip both ways reported silently, the absent value `false` and silent, and the
# unreadable value `false` and loud naming what was rejected — the safe direction, where a
# corrupted preferences entry costs a setting and never a process held hostage to a keep-alive it
# cannot read), the adapter rows (UserDefaultsSettingsStoreTests, four — the choice surviving a
# relaunch from a fresh instance, the fresh install quiet, the unreadable value "quit normally"
# and loud, and the withdrawal — plus the frozen-key pin and the distinctness sweep grown to
# include it), and the copy pins (SettingsCopyTests, two — the toggle label "Keep in menu bar"
# and the detail naming the intercepted path (⌘Q, U+2318 asserted as the real glyph) and the way
# out: the tray menu's Quit always quits, so the option can never hold the app hostage).
#
# The matrix evidence vocabulary adds seven (1746 -> 1753): MatrixEvidenceLineTests' exact-line
# contract for the evidence formatter — the session-opened spelling per mode (dictation and
# conversing), the accessibility-verified delivery, the clipboard-paste unverified delivery
# rendering the full trace, the keystroke-synthesis line, the failsafe outcome's line, the
# refusal's exact `attempted: []` spelling (the step-92 artifact the smoke checklist quotes),
# and the trace-order pin.
#
# The ladder's evidence emission adds two (1753 -> 1755): LadderEvidenceTests drives the real
# `LadderInjector.inject` over the shared doubles with a stub MatrixEvidenceRecording wired in —
# the exactly-one claim (a single delivery event per inject call, carrying the result verbatim
# and the target's bundle id, rendered through MatrixEvidenceLine.format so the emission cannot
# drift from the tested vocabulary), and the Secure Input refusal emitting the same event with
# the empty trace — step 92's `attempted: []` artifact flowing through the seam, not just the
# formatter.
#
# The f2-defect-fixes flow test adds one (1755 -> 1756):
# `testTheFirstInvocationPrintsASeededBallotAndTheSecondPrintsVerdicts` drives the env-gated
# two-invocation flow headlessly over a scratch stub corpus at the vacuity floor — the first
# invocation prints a seeded, side-blind ballot whose bare-hex seed round-trips through
# `parseAnswers`, the simulated `answers.tsv` carries tie/noPreference rows, and the second
# invocation prints the verdict rows with the seed beside them through the same presentations.
#
# The wav-only discovery pin adds one (1756 -> 1757):
# `testAWavOnlyCorpusWithoutRawTextsThrowsNoPairsFound` pins that a corpus of
# `.wav + .clean.txt + .class.txt` triples with no `.raw.txt` loads zero pairs — discovery
# keys on the `.raw.txt` suffix only, the rule the F2 procedure docs now state. Green on
# arrival: it pins the loader's existing behaviour so a future discovery change breaks loudly.
#
# The latency-record composite-row test adds one (1757 -> 1758):
# `testTheCompositeRowTotalsPerCycleAndNamesTheCleanupSpan` drives the seeded harness over the
# fixture suite and pins the real-run printer's composite (total) row as a pure computation —
# per-cycle totals over the recorded spans (exactly 15 ms over the seeded 3/5/7 ms deltas),
# nearest-rank p50/p95, and the cleanup span's presence named notPresent, never dropped.
#
# The loss-observability pins add four (1760 -> 1764), and the floor closes a two-test gap it
# was already carrying: at the branch point the suite executed 1760 against a floor of 1758.
# `docs/STATUS.md`'s "Floor 1758 -> 1760 tests" for the matrix-harness work reads as a ratchet
# but was an executed count — `1985da6` changed only `Scripts/injection-matrix.sh` and never
# touched this line — so the floor stayed at 1758 while the suite grew past it. Raising it to
# the observed 1764 restores the invariant that the floor is the current count, not a stale one.
#
# The four: `testALostTranscriptIsDistinguishableFromAFailureThatHadNoneToLose` pins the defect
# behaviourally — the route that loses a transcript (the ladder reaching `.widgetFailsafe` with
# the journal refusing custody) must not finalize as the same class as a route that never
# produced one, or the P0 gate's count of exactly zero (`ROADMAP.md:96`) is uncomputable.
# `testNeitherStreamingFailureRowIsRecordedAsATranscriptLoss` covers a hole: no streaming test
# was recorder-wired, so what class `routeStreaming` finalizes on a failure was asserted by
# nothing — both rows (the stream that threw, the stream that ended with no final) are `.failed`,
# neither a loss. `testEveryOutcomeClassRendersAsItsOwnStringThroughDescribe` pins all six
# renderings mutually distinct and non-nesting, because every consumer of `describe()` reads it
# with `contains`. `testExactlyOneSourceLineRecordsATranscriptAsLost` scans comment-stripped
# `Sources/` so a second loss site has to be a reviewed edit rather than a quiet addition.
#
# The usage-vocabulary aspect adds fifty-six (1764 -> 1820), in five groups.
#
# Session kind (3): `testTheRecordTellsASetupDemoApartFromARealDictation` pins that a setup demo
# and a real dictation do not record identically — onboarding shares the production ledger and its
# injector never holds, so a refused TRY IT finalizes `.lost`. `SessionKindWiringTests`' pair pins
# the one place a composition becomes a kind (`AppBootstrap.configure`) and proves the scan rejects
# an exchange of the two arms: swapped, every onboarding session records as real work and the rest
# of the suite stays green.
#
# CalendarDay (8): the proleptic Gregorian day-number conversion, so "consecutive" is integer
# subtraction in a module that has no `Calendar`. Boundaries across months, years and a leap day,
# plus the leap-century case (2000 has a February 29, 1900 does not) that catches an ad-hoc
# divisible-by-four calendar. An impossible date is refused rather than repaired, since a clamped
# date yields a `dayNumber` indistinguishable from a real one.
#
# LatencyHistogram (9): bucketing with inclusive upper bounds — a dictation of exactly 800 ms is
# inside the P2 gate — and milliseconds rounded up, never truncated, since truncation moves
# readings into buckets they exceed. Percentiles by integer nearest rank, reported as a bucket
# bound so a UI cannot render one as a spot value, and `nil` rather than a fabricated zero when
# there are no samples. The load-bearing row is the window percentile, which sums buckets and is
# demonstrably not the average of per-day percentiles — the reason the format stores buckets at all.
#
# DayAggregate (12): the fold, total over all six outcome classes and both session kinds with
# nothing coerced. Onboarding is counted beside real work and never inside it, rung tallies come
# only from `.delivered`, and a session that measured nothing contributes no latency sample rather
# than a zero.
#
# UsageWindow (24, including the streak refinement): a day extends a streak only when a transcript
# existed — `delivered`, `failsafeHeld` or `lost` — so a stray hotkey press, a cancellation, and a
# day of nothing but transcription failures do not. `.lost` counts because the transcript existed.
# Thirty days, evicted oldest-first on insertion. An onboarding-only day and a stray-press-only day
# each break a run exactly as an absent day does, asserted as equality against the absent case so
# the rules cannot drift apart.
#
# The usage-store aspect adds fifteen (1820 -> 1835): the round trip through a real temp
# directory, and the tolerance gates. Two of the gates found defects rather than confirming
# behaviour — a file carrying an unknown `version` loaded its rows, and a file whose latency
# bucket bounds were not this build's loaded its days as data. Both now load an empty history
# with one loud log, the bounds gate rejecting a same-length array with shifted values and not
# only an obviously wrong one, because bucket counts are meaningless without the bounds that
# produced them and a silent re-read is the failure nobody would report.
#
# The rest: a missing file is empty and silent, since a first run is not an error; a corrupt row
# is skipped loudly while its neighbours load; a load never rewrites the file; a stray `.tmp`
# from a crash is never read, pinned with a *decodable* planted file so it cannot pass on
# garbage; a failed rename leaves the previous commit intact; six spellings of an impossible or
# malformed date skip their row rather than being repaired; retention survives the round trip;
# and the default location is asserted on the constructed URL rather than by writing to a real
# Application Support directory.
#
# `testTheEncodedBytesCarryNoTextAndNoWallClockTime` is the unit's central promise asserted on
# the artifact instead of in a doc comment: no phrase, no `HH:MM`, no ISO-8601 marker, no
# epoch-looking integer. Its time half has teeth today — a `generatedAt` is one line away and
# every shape of it is caught — and its phrase half is the assertion that fires the day a row is
# widened to carry a name.
#
# The usage-wiring aspect adds forty-three (1835 -> 1878), in four groups.
#
# The ledger sink (5): a finalized record reaches an installed sink exactly once and equals what
# `snapshot()` kept; a refused finalize delivers nothing, since a record that never existed cannot
# be folded; the sink sees all 600 finalizes while the snapshot keeps 512, because the cap bounds
# what the ledger *shows* and never what happened — a fold reading from the snapshot would
# undercount exactly the busiest days; a full drive over a sink-installed and a sink-free ledger
# answers identically; and a ledger with no sink retains its record and delivers nothing.
#
# The day provider (with its Calendar seam): an instant resolves to the *local* calendar day, over
# injected zones so the tests do not pass only on this machine, including an instant whose local
# day differs from its UTC day — the reason the provider exists rather than dividing epoch seconds
# — and a DST transition. The `Calendar` family table ships with the repository's first
# `Calendar`-naming file, matched whole rather than by prefix, because the tree owns a pure
# `CalendarDay` type a prefix rule would fire on.
#
# The recorder (the composition): a finalized record folds once, on the day the provider named;
# every outcome class and both session kinds fold through the real wiring; a second launch sees the
# first launch's counts; a load failure leaves a usable empty window and never blocks a dictation; a
# fold after midnight lands on the new day; folds that arrive before the launch load are held and
# applied on its way in, and nothing is written before that load completes, because committing a
# window that has not read the file would replace a real history with a partial one.
#
# The cadence: `testFoldingPerformsNoWriteAtAll` is the one that matters — twenty-five folds
# through the real store produce an empty call log on the injected file-system seam, with a flush
# in the same test proving the seam records when a write does happen. A rollover commits the
# completed day, termination commits whatever is unwritten, and many folds inside one interval
# coalesce to a single write. The 60 s interval is pinned to its own constant tree-wide.
#
# And the probe's usage drive, which replaced `VoccaUsage`'s placeholder metatype witness with a
# real launch-shaped round trip — load, finalize, fold, decline, flush, reload — so the module's
# zero-network coverage comes from an effect rather than a reference.
#
# The usage-tab aspect adds fifty-two (1878 -> 1930): the sixth settings tab, its reducer, its
# copy, and the clearing path.
#
# The four honesty rules are pinned rather than described, because this is the page a sceptical
# user opens to check what Vocca keeps about them. A percentile renders as a bound — `at most
# 400 ms`, and `over 5 s` past the last bucket — since printing a spot figure from bucketed data
# would be an invention; `not recorded` is a state distinct from zero, with deliberately no code
# path rendering a missing measurement as `0 ms`; the delivery tallies are counts and never a
# rate, because that denominator belongs to the injection matrix; and setup demos are labelled,
# never summed into real work. Nothing on the page is a verdict, which the copy says in its own
# words rather than leaving to a test alone.
#
# Clearing is pinned all the way down: the recorder empties its window and marks itself loaded so
# a launch read already in flight cannot seed the deleted history back, the store removes the file
# rather than saving an empty one, and a failed removal is loud and leaves the window unwritten so
# the next write still empties it. A cancelled confirmation clears nothing.
#
# The speech first-half raise (1930 -> 1949) is restored here — it shipped without its ledger
# paragraph. `07357c5` raised the line to 1949 in the same commit as the parameterized suite body
# (`SpeechFixtureSuite` + `SpeechSynthesizerSuiteTests`, the stub run in CI and the system renderer
# env-gated), and the matrix feature's "1936 -> 1949" history was a record-drift fix: that executed
# count had never been written into this line, so the floor understated the suite while the history
# claimed a raise that never landed. The floor now names what the suite executes.
#
# The port-vetting provenance pin adds three (1949 -> 1952; executed 1980): the kokoro-binding
# unit's first aspect, `KokoroDependencyTests`, pins the dependency decision as a manifest fact —
# the kokoro-coreml package URL (`https://github.com/Jud/kokoro-coreml.git`) declared in
# `Package.swift`, the `VoccaSpeech` target's dependency on the `KokoroCoreML` product of that
# package, and the `VoccaBootstrap` composition root's dependency on `VoccaSpeech`. Headless: the
# URL is read from the manifest's raw text (SwiftPM encodes package-level dependencies nowhere the
# `PackageManifest` dump helper decodes) and the target edges from `swift package dump-package`.
#
# The engine-binding raise (1952 -> 1963; executed 1991) adds the Kokoro conformance's headless
# pins and its family lint. `KokoroEngineTests` pins the second real `SpeechSynthesizer`
# implementation with no model and no network — identity (`engineID` "kokoro-82m", distinct from
# the system engine), init purity over a nonexistent model directory (the port's own init would
# throw there — the adapter stores plain data only), empty-speak short-circuiting before any port
# touch, the absent-models stream error mapped to `KokoroEngineError.modelsUnavailable(directory)`
# (asserted by identity, never a crash), cancel-with-nothing-in-flight as a safe no-op, and the
# Float32-little-endian sample->chunk conversion (4 bytes per sample, 24 kHz mono, duration =
# count/24000, empty -> nil). `KokoroSeamBoundaryTests` confines the Kokoro-runtime family
# (Kokoro, SpeakEvent, SynthesisResult, VoiceStore, EnglishG2P, BARTG2P, Phonemizer) to the one
# seam file `Kokoro/KokoroEngine.swift`, with the planted-violation and comment-strip controls,
# and pins that the permitted file imports no AVFAudio/AVFoundation (the expected-import set is
# unchanged) and names no URLSession (the port's downloader is never reached from the seam file).
#
# The env-gated Kokoro suite entry adds two (1963 -> 1965; executed 1993): `SpeechKokoroSuiteTests`
# runs the same `SpeechFixtureSuite` body over the real `KokoroEngine` on the founder's machine —
# the two-variable gate (`VOCCA_RUN_REAL_SPEECH` + `VOCCA_KOKORO_MODEL_DIR`), the fixture duration
# floors, cancel ≤50 ms wall-clock, the re-invoke leg, and the KOKORO-TTFA row (warm, after a full
# warm-up speak — the CoreML compile is a prepare fact, never part of the measurement). CI has no
# Kokoro model, so CI runs the skip path: both tests skip visibly with a message naming both
# variables and still count as executed, which is what this line's arithmetic assumes. The ≤300 ms
# budget is a recorded measurement, never a gate — the row prints `KOKORO-TTFA <ms>ms
# fixture=three-sentence-reply baseline=178.8ms budget=300ms recorded-never-gated`, and an
# over-budget number is recorded verbatim.
#
# The provisioning aspect's manifest machinery adds nine (1965 -> 1974): `KokoroModelManifestTests`
# pins the TTS manifest's shipped shape (engineID "kokoro-82m", version "1", the single-component
# sdkDirectory "kokoro", exactly the one `kokoro-models.tar.gz` entry with a 64-hex digest and a
# positive byte count), its passing of the manifest-validation shape, and the pairwise-distinct pin
# that the Kokoro engineID collides with none of the three ASR storage keys — the sibling loader
# exists precisely so the EngineTier-closed `ShippedModelManifest` switch does not grow.
# `TarballExtractorTests` runs the committed `fixture.tar.gz` through the real extractor: both
# files land and the target directory is created, a double run skips (proven by poisoning the
# tarball copy between runs), a partial trio re-extracts, and the three failure modes are recorded
# errors — missing tarball, tar's own non-zero exit on corrupt bytes, and the load-bearing
# post-check that tar exiting 0 on an empty archive (measured on macOS) is still a failure, never
# a silent partial. All nine run headless in CI — the fixture is committed bytes, no network.
#
# The provisioning sequence adds four (1974 -> 1978; executed 2006): `KokoroProvisioningTests`
# runs the sequence headless over the committed fixture — `downloadIfMissing` through the store
# with the fixture-pinned in-test manifest and a transport double, extraction into
# `<root>/kokoro-82m/1/kokoro`, the composition root's builder yielding the real `KokoroEngine`
# (identity "kokoro-82m"/"af_heart"), the injected path pinned through the engine's own recorded
# `modelsUnavailable` URL (the probe removes the extracted trio first — the fixture's trio
# satisfies the port's availability check), and the double run downloading once on the store's
# verified marker. The provenance test drives `prepareSpeechModels` with a recording transport
# and the shipped manifest — whose digest is the real 103 MB asset's, so the fixture's bytes can
# never verify: the expected `checksumMismatch` is the proof the SHIPPED manifest was loaded, the
# recorded file name and destination pin the `kokoro-models.tar.gz` release asset under
# `kokoro-82m/1/kokoro`, and the transport's base URL pins `kokoroModelRepository` to the
# models-2026-03-23 release base. The digest-verification suite gains the TTS row
# (`testTheKokoroManifestMatchesTheProvisionedBytes`), env-gated on `VOCCA_MODEL_DIR` like the
# EngineTier loop it sits beside — it skips in CI and still counts as executed, which is what
# this line's arithmetic assumes.
#
# The sdk-vetting provenance pin adds three (1978 -> 2009; executed 2009): the
# turn-taking-barge-in unit's first aspect (`docs/planning/turn-taking-barge-in/
# sdk-vetting/plan_20260915.md`) pins the FluidAudio VAD/EOU decisions as manifest facts —
# `SileroVadProvenanceTests` pins the FluidAudio package URL (`https://github.com/
# FluidInference/FluidAudio.git`) and its recorded range (`from: "0.12.4"`) in `Package.swift`'s
# raw text, the `VoccaASR` target's dependency on the `FluidAudio` product through
# `swift package dump-package`, and the shipped `silero-vad.json` manifest (engineID
# "silero-vad", version "1", sdkDirectory "vad") pinning the five files of the
# `silero-vad-unified-256ms-v6.2.1.mlmodelc` directory the resolved SDK names — each with a
# 64-hex digest and a positive byte count measured from the ACTUAL provisioned bytes. Headless:
# the URL and range are read from the manifest's raw text, the target edge from
# `dump-package`, the artifact manifest as raw JSON from the repo (the `ModelManifest` decoder
# is EngineTier-keyed and out of scope). The raise closes the gap the floor was already
# carrying — the kokoro unit recorded executed 2006 against this line's 1978 — restoring the
# invariant that the floor is the current executed count, not a stale one (the loss-observability
# precedent, `1985da6`'s gap closure).
#
# The voice-detection raise (2009 -> 2041; executed 2041) adds the C10 turn-taking-barge-in
# unit's seam aspect: `VoiceActivitySeamTests` (14) pins the `VoiceActivityDetector` seam —
# the `requireDetector` existential compile pin, the exhaustive `SpeechActivity` switch, the
# plain-data `VADConfiguration`, the five committed fixture rows (all-silence, tone-burst,
# onset-offset-hysteresis, amplitude-ramp, constant-at-margin — every row carrying >=10%
# amplitude margin), the dead-zone freeze, the missing-samples and chunk-shape-invariance
# pins (merged 1600 vs split 4x400 flip at the same cumulative sample count), the empty-frame
# and non-finite retention pins, and the no-branch stub-double pin.
# `TurnDetectorSeamTests` (12) pins the `TurnDetector` seam — the `requireDetector` compile
# pin, the exhaustive `TurnCommitment` switch, the plain-data `TurnScore`, the seven
# committed fixture rows (pause-below/at/above-threshold with the inclusive Float-exact 0.5 s
# boundary, long-pause-short-utterance — the not-a-bare-silence-timer guard, empty-pause,
# empty-utterance, duration-guard-only), the strict score monotonicity pin, and the
# no-branch stub-double pin. `VoiceActivitySuiteTests` (1) and `TurnDetectorSuiteTests` (1)
# run the two parameterized suite bodies (the `SpeechFixtureSuite` shape the `sdk-adapters`
# aspect reuses env-gated) over `EnergyVAD` and `SilenceThresholdDetector` — the VAD suite
# applies its cases in order to one stateful detector, so its onset-offset-hysteresis row is
# written against the state tone-burst leaves. `VoiceDetectionSeamBoundaryTests` (4) confines
# each of the four seam names to its permitted files with the planted-violation and
# comment-strip controls and the non-vacuous guards. All headless: synthetic frames, no
# model, no network, no dictation-path change.
#
# The streaming-capture raise (2041 -> 2054; executed 2054) adds the C10
# turn-taking-barge-in unit's capture aspect (`docs/planning/turn-taking-barge-in/
# streaming-capture/plan_20260915.md`): `StreamingCaptureTests` (13) pins the
# `ContinuousAudioSource` seam and its first conformance over a fake graph with a real ring
# and a real converter — the start/stop ownership contract (the graph opens exactly once,
# a refused open maps to `.unavailable` with nothing scheduled and no stream, a second start
# while running is refused as `.alreadyStarted` with the first stream untouched, stop-before-
# start and double-stop are no-ops, start-after-stop begins a fresh stream with a fresh
# `beginSession()` reset and a fresh refusal baseline), the stream contract (chunks converted
# to the 16 kHz mono interchange format in order and contiguous with one whole conversion,
# one chunk per populated tick and none from an empty one, no empty chunk ever, the stop
# remainder with the converter-finish flush as the final chunk, the loss counted on the
# conformance's `refusedSampleCount` while every chunk carries `missingSampleCount == 0`,
# two instances on two rings not interfering, and the consumer-drop edge ending exactly once
# with the device released) — plus the no-touch pin, one test
# (`testTheDictationCaptureFilesAreUnchanged`) pinning SHA-256 digests of the three dictation
# files (`MicrophoneSource.swift`, `SpeculativeFeed.swift`, `AudioRingBuffer.swift`) so the
# voice loop's capture can never silently meet the dictation path. All headless: the graph is
# faked (the real one is executed by nothing in CI), the ring and converter are real.
#
# The playback-ducking raise (2054 -> 2080; executed 2080) adds the same unit's output aspect
# (`docs/planning/turn-taking-barge-in/playback-ducking/plan_20260915.md`): the new
# `PlaybackEngine` seam in VoccaCore and `SystemPlayback` in `Sources/VoccaAudio/Playback/`.
# `PlaybackEngineSeamTests` (20) pins the seam shape (the requireEngine existential + annotated
# binding), the N2 duck knob as numbers (0.5 = -6.02 dB, the 20 ms ramp fitting the recorded
# barge-in decomposition 30 + 50 + ramp + margin <= 200), the pure `LevelRamp` schedule over the
# injected clock, the Float32 arithmetic-mean downmix (the silent-channel-0 killer included),
# and the duck/halt state machine over the injected clock and a ledger fake: drain-return,
# empty stream, idempotent duck, the halt at exactly the ramp end and not before, the
# frozen-clock bounded poll, idle no-ops, cancel-then-replay, the duck/halt/play hammer, the
# stream-error and format-change halts, teardown/reopen, and the refused-start propagation.
# `PlaybackOfflineRenderTests` (3) executes the real adapter headlessly through
# manual-rendering mode: sample-for-sample rendering with the recovered frequency, a duck and
# a halt as ramps not cuts (the reconstructed envelope monotone to zero over exactly
# rampDuration x rate frames, no leaked tail), and a clip larger than the ring's capacity
# rendering whole (the wait-for-room backpressure never drops). The realtime device path is
# executed by nothing in CI (the AudioCaptureGraph/tap-adapter precedent); SMOKE 132
# (`barge-in-loop`) is its first real execution. `PlaybackSeamBoundaryTests` (3) confines the
# AVFAudio family to `SystemPlayback.swift` within `VoccaAudio/Playback/`, with the planted-
# violation and comment-strip controls and the non-vacuous guards.
#
# The sdk-adapters raise (2080 -> 2095; executed 2095) adds the turn-taking unit's adapter
# aspect (`docs/planning/turn-taking-barge-in/sdk-adapters/plan_20260915.md`): the headless
# `SileroVADAdapterTests` (11) pins the FluidAudio VAD adapter's contract — the seam compile
# pin, the pure-init construct pin, the empty-frame and sub-chunk short-circuits (observable
# because the model is absent), the memoized clear error, the missingSampleCount pin, and the
# two pure functions (`derivedConfig`'s seam->SDK field mapping with the SDK-defaults row,
# `chunked`'s identity conversion at the SDK's 4096-sample boundary). The env-gated
# `SileroVadRealSuiteTests` (2) gates on `VOCCA_RUN_REAL_VAD` + `VOCCA_VAD_MODEL_DIR` and
# skips visibly in CI — skips count as executed, which is what this line's arithmetic assumes —
# with Row 1 asserting only the direction of travel (speech as speech, silence as silence) and
# Row 2 printing `VAD-CLASSIFY-LATENCY` recorded-never-gated. The H8b amendment grows
# `ParakeetSeamTests` (3 -> 4) with the VAD/EOU/ModelNames/MLModel family prefixes, the
# planted-violation and comment-strip controls, the new permitted file
# (`VoccaASR/VAD/SileroVAD.swift`) and the AVFoundation/URLSession structural row for it. The
# digest suite gains the silero row (1, env-gated on `VOCCA_MODEL_DIR`, skipping when
# unprovisioned — the comparison `sdk-vetting` promised). The PROBE-VAD assertion extends the
# existing zero-network default-configuration test (count-neutral) with the drive's construct
# report. The founder's env-gated runs verified Row 1 and the digest row against the
# provisioned bytes (recorded, never gated).
#
# The barge-in-loop raise (2095 -> 2160; executed 2160) adds the C10 turn-taking-barge-in
# unit's composed acceptance aspect (`docs/planning/turn-taking-barge-in/
# barge-in-loop/plan_20260915.md`): `TurnTakingLoopSeamTests` (32) pins the coordinator's
# contract — the transition table T1-T24, the gate-behavior legs through the loop, the
# review-gate pins (contiguous fed-frame counts, the reply-end race in both orderings,
# one-consumer ownership), the budget's coordinator half (tCancel - tSpeech <= 50 ms over the
# injected clock) and the chunk-decode pin. `EchoGateTests` (13) pins the gate's synthetic
# overlapped rows over unit-RMS sines (pure-echo and the gain-invariant scaled copy discard;
# mixed-ducked-overlap accepts the residue; overwhelming-echo and the noise-floor row
# discard; silence with a hot reference never gates; the residue formula, tail alignment and
# identity; the vacuous empty paths). `TurnCommitmentHarnessTests` (8) pins the 5x-weighted
# scorer (the three hand-computed demonstrations, the tolerance rows, the empty-corpus
# throw) and the corpus runs — passing clears at 1.0000 with zero false cutoffs, the planted
# false-cutoff corpus genuinely fails at 0.0000 (every boundary a false cutoff), the
# late-commit corpus fails at exactly 0.2500 (L=3, C=1). `TurnTakingComposedAcceptanceTests`
# (8) pins the composed headless acceptance — the <=200 ms halt over the injected clock at
# the contract thresholds, stream continuity, echo zero, silence never gating, the reply-end
# race, the 3-cycle cancel hammer, the no-trap capture failure, and the G5 digest pin
# (SessionMachine, DictationPipeline, AppBootstrap — byte-for-byte). `ZeroNetworkTests`
# (9) gains the PROBE-TURN verbatim post-condition, its assertion block and the
# guard-the-guard. `TurnTakingLoopRealSuiteTests` (3) gates on VOCCA_RUN_REAL_TURN_LOOP +
# VOCCA_MODEL_DIR and skips visibly in CI — skips count as executed, which is what this
# line's arithmetic assumes.
#
# The dual-mode raise (2334 -> 2350; executed 2350) — the mode-routing close
# (`feat/dual-mode/aliz`, 79d3901 + c6a0b6e) grew `ModeRoutingCompositionTests` without a
# ratchet: the record aspect's floor run at close printed `executed 2350 (floor: 2334)`, the
# mismatch surfaced per the plan's edge case 5, and the integrator directed the deliberate
# reviewed ratchet in its own commit — the count taken from the floor script's own parse at
# record time.
#
# The context-provider raise (2449 -> 2463; executed 2463) — the bootstrap-wiring aspect's C12
# tests: `ContextWiringCompositionTests` (8), the additive `AppBootstrapWiringTests` test, the
# `ZeroNetworkTests` PROBE-CONTEXT leg + its guard-the-guard, and `ContextWiringSeamBoundaryTests`
# (4) — the count taken from the floor script's own parse in the ratchet commit.
#
# The wiring-close raise (2463 -> 2475; executed 2475) — the integrator-directed close of the
# C12 must-haves (`feat/context-provider/aliz`, the seven wiring-close commits): the
# VoccaBootstrap→VoccaContext manifest pin (1), the shipped-composition source-scan pins + the
# consent-directory pins + the import lint (3), the kill-row and settings-binding pins (2), the
# Apps-tab consent folds + copy pins + binding pins (6), and the PROBE-CONTEXT shipped-composition
# hand-off (0 new — the guard-the-guard renamed in place) — the count taken from the floor
# script's own parse in the ratchet commit.
#
# The action-seam raise (2475 -> 2500; executed 2500) — the C13 slice-1 seam aspect
# (`feat/action-safety-spine/aliz`): `ActionSeamTests` (8 — the vocabulary, the describe/invoke
# split, and the NullActionProvider default), `ActionSeamBoundaryTests` (10 — the action-family
# lint scanning `Sources/` alone because tests legitimately name the vocabulary, the
# ActionConfirmation forgery guard scanning `Sources/` and `Tests/` both, three planted controls,
# two comment-strip controls, and the scanning-nothing-is-a-failure guard), and
# `ActionProviderStubsTests` (7 — the recording stub that gives the later dry-run and
# reconstruction acceptances a non-empty domain, plus the self-checks that watch its
# fail-if-invoked mode actually fail) — the count taken from the floor script's own parse in the
# ratchet commit.
#
# The confirmation-gate raise (2500 -> 2517; executed 2517) — the C13 slice-1 gate aspect:
# `ActionGateTests` (15 — the without-a-token refusal asserted by attempting the call, the
# read-only direct path, dry-run invoking nothing, per-tool enablement declining before both
# `describe` and `invoke`, per-invocation-only confirmation, refusal-distinguishable-from-failure,
# and the escalate-only rule swept over `BlastRadius.allCases` squared) and two legs added to
# `ActionSeamBoundaryTests` (the widened Family A rows and Family B's middle leg, which stopped
# being vacuous the day `ActionGate.swift` became the tree's first token-minting site) — the count
# taken from the floor script's own parse in the ratchet commit.
#
# The audit-log raise (2517 -> 2541; executed 2541) — the C13 slice-1 audit aspect, which is
# also the unit's first module, manifest and filesystem work: `ActionAuditStoreTests` (19 — the
# reconstruction round trip through a second store over the same directory, ordinals surviving a
# reload, the temp-write/rename pair and `.tmp` invisibility, tolerant decode that never throws,
# cap eviction on write, the byte-level pin and its decode round trip, the 1 KB summary bound at
# the boundary and one byte over, refused-versus-failed, and the loud directory failure),
# `VoccaActionsTargetTests` (4 — the manifest pins, dependencies asserted by equality), and one
# `ZeroNetworkTests` guard-the-guard for the new PROBE-ACTIONS post-condition. The probe drive
# itself was obliged rather than chosen: the manifest-equality assertion refuses to let a shipped
# product target exist undriven — the count taken from the floor script's own parse in the
# ratchet commit.
#
# The transport-prohibition raise (2541 -> 2551; executed 2551) — the C13 slice-1 lint aspect,
# ten tests in `ActionTransportProhibitionTests` and no production code: the empty-permitted-set
# prohibition over `Sources/VoccaActions/` for all seven transport and subprocess families, two
# planted controls that watch every family fire, the comment-strip control over the file's own D2
# rationale (the most transport-naming text in the repository — it must not trip its own lint),
# the `FileSystem`-is-not-`system` trap pinned twice including against the real shipped seam file,
# the deliberate decision that the `Process` prefix family catches prefixed words, and the
# scanning-nothing-throws guard. The lint records why it cannot cover `VoccaCore/Actions/`: that
# module's import allow-list is empty, so every forbidden family is already unreachable there —
# the count taken from the floor script's own parse in the ratchet commit.
#
# The async-seam raise (2551 -> 2553; executed 2553) — the C13 slice-2 contract change. Only two
# tests, because a signature change adds none on its own and the aspect refused to be a pure
# refactor: `testAProviderThatGenuinelySuspendsIsDrivenThroughTheGate` drives an actor-backed
# provider whose conformance was literally unwritable under the synchronous seam (the capability
# the change exists to add, asserted rather than described — both halves count their suspension
# hop, and the configured outcome is a failure so "the outcome survives the suspension" does not
# rest on a plausible default), and `testASuspendingProviderIsStillRefusedWithoutAConfirmation`
# submits eight concurrent destructive invocations with no token and requires all eight refused
# with `invokeCount == 0`, so the refusal did not become a race — the count taken from the floor
# script's own parse in the ratchet commit.
#
# The audit-provider raise (2553 -> 2561; executed 2561) — the C13 slice-2 provider aspect, which
# closes guardrail 7 for the Actions seam: `AuditActionProviderTests` (8 — the two-tool sweep with
# its declared radii, the real count read from disk, the concrete summaries that name it, the
# clear-leaves-its-own-record property with its counterfactual, the without-a-token refusal run
# against a REAL provider rather than a stub for the first time, the byte-identical dry-run, the
# read-only direct path, and the unknown tool). The provider is genuinely real — a real
# FileSystemActionAuditStore over real temp directories, `clear()` removing real files — which is
# what makes closing the guardrail honest rather than clerical. The family lint gained five
# permitted rows naming one file, the structural minimum the seam's signatures force — the count
# taken from the floor script's own parse in the ratchet commit.
#
# The protocol-core raise (2561 -> 2595; executed 2595) — the C13 slice-3 MCP protocol layer,
# built with NO transport that touches the OS (the Q3 decision): `MCPProtocolTests` (13 — JSON-RPC
# framing, id correlation by bounded forward scan, typed failures for malformed frames, and the
# in-memory transport's request recording), `MCPSessionTests` (20 — initialize negotiation,
# tools/list parsing, and the two fail-safe defaults: a tool with no readOnlyHint is NOT read-only
# and a session that failed initialize is unusable, the refusal asserted to happen BEFORE the
# request leaves with a perfectly good reply scripted behind it so the failure cannot be an
# absence of anything to read), and one ZeroNetworkTests guard-the-guard for the new PROBE-MCP
# post-condition. One hazard found and closed in code rather than in prose: JSONSerialization
# collapses booleans and numbers into NSNumber and `as? Bool` accepts 1, so a server sending
# `"readOnlyHint": 1` would have been read as claiming read-only — fail-safe defeated by a parser
# detail rather than a missing check. CFBooleanGetTypeID undoes the collapse in exactly one place
# — the count taken from the floor script's own parse in the ratchet commit.
#
# The mcp-provider raise (2595 -> 2617; executed 2617) — the C13 slice-3 provider aspect:
# `ActionSeamTests` (+5 — `ActionInvocation.arguments` carried by default-nil, the 4096-byte bound
# refused rather than truncated because truncated arguments are a different action, and equality
# including it), `MCPProviderTests` (16 — discovery, concrete sentences quoting argument values,
# server errors mapped to `.failed` rather than trapping, and THE LYING SERVER: a server declaring
# `readOnlyHint: true` for a tool the local policy floors as destructive is confirmed rather than
# auto-run, asserted by attempting the auto-run and requiring refusal BEFORE the wire, with its
# counterfactual in the same test — the same lie under `policy: .none` does auto-run and does send
# `tools/call`), the raw-arguments-absent-from-the-file pin in `ActionAuditStoreTests`, and one
# `ActionSeamBoundaryTests` lint closing the fail-open default that the lying-server counterfactual
# exposed: `ActionGate.submit`'s `policy` parameter no longer has one, so a caller who forgets a
# floor no longer silently gets none. Swift cannot express "no default" in a type — a default is
# not part of a function's type — so the pin is a scan over `Sources/` and `Tests/`, the Family B
# precedent — the count taken from the floor script's own parse in the ratchet commit.
#
# The stdio-transport raise (2617 -> 2629; executed 2629) — the C13 slice-4 transport aspect, the
# second `MCPTransport` implementation and therefore guardrail 7 met for that seam:
# `StdioMCPTransportTests` (12). Four of the seven acceptances concern a HOSTILE child on purpose
# — a spawned peer is less trustworthy than an in-memory one, not more: exit mid-exchange yields a
# typed failure, an unresponsive child hits a bounded injected-clock timeout (asserted with a
# wait-count so a spin loop cannot pass it), a flooding child is bounded, and no orphan survives
# teardown — the last asserted on the real pid with `kill(pid, 0) == -1 && errno == ESRCH`, ESRCH
# specifically because a ZOMBIE answers `kill(pid, 0)` successfully. Two more carry the D2 answer
# as tests rather than prose: nothing under `Sources/` outside the transport file names the type,
# and construction spawns nothing until `start()`. Two defects were found by the acceptances
# rather than by review: `Process.waitUntilExit()` DEADLOCKS here (it spins the calling thread's
# runloop) and hung the suite, so teardown polls `kill(pid, 0)` bounded then SIGKILLs; and the
# frame cap missed a COMPLETE oversize frame whose delimiter arrived in the same read — the count
# taken from the floor script's own parse in the ratchet commit.
#
# The action-surface-wiring raise (2629 -> 2710; executed 2710) — the C13 slice-5 surface
# aspect, the six aspects of the first human-in-the-loop Actions surface:
# `ActionGateSentenceBindingTests` (the additive `approvedSentence` parameter — a granted
# approval whose sentence differs from the gate's render is refused by attempting the call
# with the provider's invoke called zero times, the matching sentence proceeds, `nil` is
# byte-identical to today, and withheld beats mismatch), `ActionConfigStoreTests` (the
# `action-config.json` store — servers + enablement round trips, tolerant decode, unknown
# keys refused, atomic writes, the caps, absent-is-off, and no sentence or arguments can
# reach the file), `ActionExecutorTests` (every gate decision class recorded and
# reconstructable from the entry fields, a recording failure yields `auditRecorded ==
# false` without throwing through, the sentence binding live in the executor's path,
# dry-run reaches invoke zero times), `WidgetConfirmationStateTests` (the card reducer row
# — the sentence verbatim, the card surviving every adoption and every timer, generation-
# stale confirm refusals, one card at a time, no "don't ask again" state anywhere),
# `ActionsTabTests` (the tab enumeration, the reducer's server/discovery/enablement/arm
# rows, default-off, the D2 copy pin), `ActionWiringTests` (the composed default reports
# `servers=0` and `spawnsSubprocess=false`, the arm -> card -> confirm -> invoke -> audit
# round trip, the re-render-after-record card, the mismatch re-prompt, and the declined
# arm and decline both recorded), the `ZeroNetworkTests` PROBE-ACTION-SURFACE
# guard-the-guard and the composed fact lines, and the `ActionWiringSeamBoundaryTests`
# wiring-family lint — the count taken from the floor script's own parse in the ratchet
# commit.
#
# The intent-layer raise (2710 -> 2761; executed 2761) — the C13 slice-6 voice leg, the
# four code aspects of the intent layer:
# `IntentResolverContractTests` (10 — the seam contract: matched/ask/none read through the
# existential, the seeded arguments row, the never-invents-outside-the-catalog guard, the
# null default, determinism), `KeywordIntentResolverTests` (12 — the seeded phrases, stop
# words and camelCase matching, the arguments built over the utterance, the ask naming its
# top candidates in deterministic order with the ≤3 bound, planted wrong-synonym rows in
# both directions that must NOT resolve to the wrong tool, the 4 KB bound refused never
# truncated, the seeded-defaults pin), `IntentSeamBoundaryTests` (8 — the family lint with
# its non-vacuous guards, planted-violation and comment-strip controls, and the seed pin:
# the shipped rows verbatim, the count, the not-confident threshold 0.75 and the
# placeholder), `ConverseIntentStepTests` (6 — the driver's intent step: `.ask` spoken and
# nothing executed, `.toolCall` through the handler, the silent handler's fall-through,
# `.none`/nil byte-identical to the echo, the bounded re-ask and its per-session reset),
# `IntentRoundTripTests` (6 — the voice round trip resolves -> presents -> confirms ->
# reconstructs, the binding-mismatch re-prompt with a fresh generation token and the fresh
# confirm invoking, decline records the refused decision and never invokes, a disabled tool
# is never resolved to nor called, the card-up guard, the recording-failure bounded ack
# with no card), `IntentDriverIntegrationTests` (1 — the end-to-end round trip driving the
# driver through the card and the audit), `EscapeValveTests` (3 — the §8 floor: the
# outward-facing branch point named by name, the approval × policy × mode enumeration
# proving an outward-facing invocation never auto-runs, the raising-floor leg), the
# `ZeroNetworkTests` PROBE-INTENT guard-the-guard pair (the two post-condition readers,
# effect-not-reference: `intentResolved=0` must sit next to a counted `resolves`, `invoked`
# must be counted, `binding` must be matched), and the `ActionWiringSeamBoundaryTests`
# wiring-family growth (three new legs: the composition-files table, the planted intent
# wiring use, and the pinned-dictation-files never-name-intent guard) — the count taken
# from the floor script's own parse in the ratchet commit.
#
# The shell-provider command-registry raise (2761 -> 2780; executed 2780) — the C13 slice-7
# first aspect, the persisted `shell-commands.json` definitions store:
# `ShellCommandRegistryTests` (19 — the well-formed decode with the destructive-by-default
# `readOnly`-absent rule, the tolerant-decode battery: absent/corrupt/unreadable files load
# empty with exactly one loud log each and the bytes never rewritten, the boolean-confusion
# pin (`"readOnly": 1` is refused, never read as a claim of read-only), the never-throwing
# static decoder, the unknown-key refusal at every level of the shape (top-level, row,
# parameter), the atomic temp-write-then-rename pair with the torn-commit and temp-invisible
# recovery acceptances, the two caps (64 commands and 64 KB, both refused loudly with the
# prior file byte-identical), the row-level validation skips (duplicate id, empty argv,
# over-long id, empty id, unnamed parameter — skipped loudly, the rest load), the byte-level
# key-set pin (exactly `version`+`commands` / the row's five fields / `name`, and no
# enablement or argument-value key in populated bytes), the pinned-file round trip, the
# cross-instance and no-file-created conventions, and the default-directory pin beside the
# config store) — the count taken from the floor script's own parse in the ratchet commit.
#
# The transport-permit-widening raise (2780 -> 2783; executed 2783) — the provider-aspect
# step 1, a lint-only REFACTOR that widens the transport prohibition's permitted set from one
# file to two (`VoccaActions/Execution/ShellExecutor.swift` added ahead of its file, recorded
# as pending): `ActionTransportProhibitionTests` grows by 3 — the exact-two-reviewed-entries
# set pin, the pending-shell-executor-entry record (asserts the entry is present and its file
# absent, so the day the file lands the vacuity is retired loudly), and the planted third-file
# control (a real file naming `Process` is written into the module and the real scan must
# still report it — the widening does not weaken leg (a)) — the count taken from the floor
# script's own parse in the ratchet commit.
#
# The shell-provider execution-aspect raise (2783 -> 2792; executed 2792) — the `execution`
# aspect of the C13 slice-7 shell-provider unit, the subprocess engine itself:
# `ShellExecutorTests` (10 — the benign echo run with the exit code read back, the non-zero
# exit mapped to the bounded `shell.exitCode` key, the seeded sleeping child hitting the 30 s
# ceiling over the injected clock without the suite sleeping and with a wait-count proving the
# poll yielded, the frozen-clock acceptance that pins the counted wait (a clock that never
# advances must still cost a bounded wait), the no-orphan contract asserted `kill(pid, 0) ==
# -1 && errno == ESRCH` on the real child after a timed-out run, the `seq` flood capped at the
# 4 KB bound and still terminating normally, the launch-failure returned value, the scrubbed
# environment proving the caller's `PATH`/`HOME` never reach the child, the pure signal/exit
# mapping, and the bounds-pinned-in-one-place) minus the one retired test: the transport
# prohibition's pending-shell-executor record, which the lint itself designed to fail the day
# `Execution/ShellExecutor.swift` landed — the file is live now, so the vacuity it recorded is
# retired and legs (b) and (c) and the count equality apply to the entry. Net +9. The count was
# taken from the floor script's own parse in the ratchet commit.
#
# The shell-provider execution-aspect REFACTOR raise (2792 -> 2793; executed 2793) — the
# reason-key alignment made structural: `ShellExecutionResult` gains `asActionOutcome()` (the
# fold into the `ActionOutcome` vocabulary the audit record persists, carrying each failure key
# unchanged) and `boundedFailureKeys` (the closed set), and `ShellExecutorTests` grows one test
# pinning that the vocabulary is exactly the four `shell.*` keys, each distinct, each mapping
# one-to-one into `ActionOutcome.failed(reasonKey:)`, and success folding to `.succeeded` — the
# count taken from the floor script's own parse in the ratchet commit.
#
# The shell-provider provider-aspect GREEN raise (2793 -> 2814; executed 2814) — the
# `ShellProvider` conformance suite grows 21 tests: the toolIDs contract and the
# registry-loading factory, the argv-derived sentence (planted argv verbatim, a clause that
# cannot hide it, sorted sanitised `key = value` parameter renderings, no control character
# able to forge a dialog line), destructive-by-default and the four refusal shapes that keep
# the radius, unknown-command refusals as values, invoke through a call-logged engine (the
# resolved argv, the substitution, the four bounded keys carried unchanged), the empty-argv
# refusal, the gate-level load-bearing refusal by attempting the call, and the dry-run
# never-invokes row — the count taken from the floor script's own parse in the ratchet commit.
#
# The shell-provider wiring-aspect GREEN raise (2814 -> 2822; executed 2822) — the composed
# shell wiring suite grows 8 tests: `ShellWiringTests` drives the composed round trip over the
# real engine (arm -> the argv-derived card sentence -> confirm -> /bin/echo runs -> the audit
# reconstructs in ordinal order, decisions and the binding match), the decline records the
# refused decision, the dry-run records but never invokes (asserted on the engine's own call
# log), a disabled command is declined before any describe (the bounded key), and the
# composed default reports `commands=0` / `spawnsSubprocess=false`; `ActionsTabTests` grows
# the shell leg's three reducer rows (shell commands fold off by default with enablement
# re-applied, their toggles flip row and set together, and arming an enabled shell command
# yields the confirmation state) — the count taken from the floor script's own parse in the
# ratchet commit.
#
# The shell-provider wiring-aspect REFACTOR raise (2822 -> 2824; executed 2824) — the shell
# D2 copy lands on the surface with its two pins: the copy text itself (exact-in-spirit of
# the server-author copy — configuring a shell command runs that command on your machine,
# and Vocca cannot see inside a program it starts on your behalf) and its placement in the
# shell section, the moment of arm — the count taken from the floor script's own parse in
# the ratchet commit.
#
# The shell-provider probe-aspect RED raise (2824 -> 2825; executed 2825) — the PROBE-SHELL
# post-condition and its guard-the-guard pair grow one test:
# `testTheAssertedShellPostConditionStillDescribesTheComposedDefaultAndARoundTripThroughRealBytes`
# (the verbatim-line additions are constants, not tests; the intent-default guard gains the
# resolver-catalog field's assertion in the same method) — the count taken from the floor
# script's own parse in the ratchet commit.
#
# The phrase-intent-resolver phrase-resolver-aspect RED raise (2825 -> 2836) — the second real
# `IntentResolver`'s contract: ten rows in `PhraseIntentResolverTests` (the exact match, the
# normalization fold, the near miss, the catalog as enablement twice, table order, never asks,
# empty utterances, determinism, the one public normalization) and one shared-contract row in
# `IntentResolverContractTests` (the determinism row widened in place, not counted) — the
# count taken from the floor script's own parse in the ratchet commit.
#
# The phrase-intent-resolver phrase-table-store-aspect RED raise (2836 -> 2852) — the
# `intent-phrases.json` store's sixteen rows in `IntentPhraseStoreTests`: absent is quietly
# empty, unreadable/oversize files are loudly empty and never rewritten, row-level tolerance
# (including the F1 no-coercion row and first-wins duplicates), the shell refusal at load, the
# caps refusing never clamping on load and on save, the round trip, byte stability, the stray
# temp file, the byte-level pin, the store/resolver normalization agreement, and the default
# location — the count taken from the floor script's own parse in the ratchet commit.
#
# The phrase-intent-resolver wiring-aspect RED raise (2852 -> 2858) — the composed phrase
# leg's five rows in `PhraseIntentWiringTests` (composition reads nothing, a file edit takes
# effect next turn, a phrase-resolved destructive call refused by attempting it, no enablement
# row touches nothing, a shell phrase never resolves even with the command enabled) and the
# §8 floor's phrase row in `EscapeValveTests` — the count taken from the floor script's own
# parse in the ratchet commit.
#
# The phrase-intent-resolver probe-aspect RED raise (2858 -> 2859) — the PROBE-INTENT-PHRASE
# post-condition's guard-the-guard:
# `testTheAssertedIntentPhrasePostConditionStillDescribesAPhraseRoundTripAndTheShellRefusal`
# (the verbatim-line assertion joins the existing default-configuration test, not counted) —
# the count taken from the floor script's own parse in the ratchet commit.
#
# The coding-agent-handoff agent-registry RED raise (2859 -> 2882) — the `coding-agents.json`
# store's twenty-three rows in `CodingAgentRegistryTests`: absent is quietly empty and creates
# nothing; unreadable/non-object/wrong-version/oversize files are loudly empty with exactly one
# log each and are never rewritten; unknown keys refused at every level of the shape (a planted
# `readOnly` at the row level, an `enablement` section at the top level); the F1 no-coercion
# rows (a `1` or a `true` for a path, a `"30"` for a timeout); the timeout semantics (absent
# defaults to 30, 0/-5/601 are skipped loudly, 1 and 600 are inclusive); the row caps (argv,
# environment entries, env key/value length, id length — all refused, never truncated); the
# empty or relative (including tilde) executable/project paths; duplicate ids first-wins; the
# save round trip and never-rewrite, the atomic temp-write-then-rename pair, the torn commit,
# the stray temp file's invisibility, cross-instance agreement, the count and byte caps refusing
# never clamping on save; sorted-key byte stability; the byte-level pin (canonical empty
# document, exact populated bytes, key-set pins with no `readOnly` ever); the never-throwing
# static decoder; and the default directory — the count taken from the floor script's own parse
# in the ratchet commit.
#
# The coding-agent-handoff agent-execution raise (2882 -> 2888) — the six rows in
# `CodingAgentExecutionTests` that pin the shipped `ShellExecutor` as the agent engine (no new
# engine ships): an agent-shaped configuration (absolute executable, fixed argv, configured env,
# the 30 s default) runs to completion with the exit code read back; a raised per-row timeout
# (120 s) is honored over the injected clock — the run keeps polling past the 30 s mark and
# resolves only at the configured ceiling, with the 30 s-default counterfactual resolving near
# its own ~35 s deadline; a hung child is terminated and reaped with the no-orphan acceptance
# asserted ESRCH on the real pid via `lastProcessIdentifier`; the child receives exactly the
# configured environment and nothing else (the exact env-set pin); a flooding child is truncated
# at the 4 KB bound, reported, never fatal; and the registry-shaped row flows into
# `ShellExecutor.Configuration` (timeoutSeconds `Int` → `timeout` `.seconds(...)`, optional
# environment → exact environment, absent timeout → the executor's own 30 s default). The
# transport-permit lint stays at exactly two files — the agent child is an executor child — and
# the suite names no forbidden family; the count taken from the floor script's own parse in the
# ratchet commit.
#
# The coding-agent-handoff agent-wiring REFACTOR raise (2903 -> 2915) — the composed agent
# wiring's seven rows in `CodingAgentWiringTests` (the composed default's `agents=0
# spawnsSubprocess=false` with an absent registry; the seeded round trip — arm → the
# argv-derived sentence on the card → confirm → the counting engine runs → the audit
# reconstructs in ordinal order with the binding matched; the in-flight refusal; the
# binding-mismatch re-prompt with a fresh render; the voice leg — a `dev.vocca.agent` phrase
# row resolves `.toolCall` only when enabled, a disabled tool resolves `.none` and is declined
# before any describe, and the intent store refuses only `dev.vocca.shell`, the agent id never;
# the stale-row reconcile — the per-call registry read shows an edit on the tab while the
# provider answers the read-only refusal for the stale id, never a trap) and the Actions-tab
# agent leg's five rows in `ActionsTabTests` (the fold off-by-default with enablement
# re-applied, the row-toggle flipping row and persisted set together, the arm of an enabled
# agent row and the refused arm of a disabled one, the D2 copy pin, and the section carrying
# the D2 copy at the moment of arm); the count taken from the floor script's own parse in the
# ratchet commit.
#
# The coding-agent-handoff agent-probe RED raise (2915 -> 2916; executed 2916) — the
# PROBE-CODING-AGENT post-condition and its guard-the-guard test grow one test:
# `testTheAssertedCodingAgentPostConditionStillDescribesTheComposedDefaultAndARoundTripThroughRealBytes`
# (the verbatim-line additions are constants, not tests) — the count taken from the floor
# script's own parse in the ratchet commit.
#
# The agent-catalog raise (2916 -> 2923; executed 2923) — the known-agents catalog's pin suite
# grows seven tests in `KnownAgentPresetsTests`: the closed set (exactly eight presets, ids and
# display names pinned, ids unique), the argv templates pinned verbatim element by element, the
# planted-wrong-template control (a changed flag, a changed placeholder spelling, a dropped or
# reordered argument must disagree with the shipped catalog), the candidate-name bounds (>=1 per
# preset, non-empty, <=64 chars), the placeholder contract (every template non-empty with exactly
# one `<task>` occurrence, the placeholder spelling pinned) and the pure-data pin (the shipped
# file names no transport family under the `ActionTransportProhibitionTests` detector, no
# `FileManager` spelling, and imports nothing) — the count taken from the floor script's own
# parse in the ratchet commit.
#
# The agent-detection raise (2923 -> 2931; executed 2931) — the detection resolver's contract
# suite grows eight tests in `AgentCLIDetectionTests`: the first-candidate-path resolution (and
# the one-check early exit the recording fake proves), the first-wins ordering across two
# candidate paths, the injected-PATH resolution with the exact check set (candidate paths first,
# then the PATH's absolute components — the relative, `~`-prefixed and empty segments are
# provably never asked about), the name-major candidate-name order, absent-everywhere resolving
# quietly to `.notDetected` with and without an injected PATH, the exact-check-set pin over the
# shipped catalog (8 presets x 1 name x 3 candidate paths = 24 checks, nothing more, with a
# skipped-only PATH widening nothing), the candidate-path constants pinned verbatim (the spec's
# `~` trio kept out of the MVP — the seam exposes no home directory — pinned as never joining
# the list), and the shipped resolver file naming no transport family, no file-system spelling
# and importing nothing — the count taken from the floor script's own parse in the ratchet
# commit.
#
# The agent-authoring raise (2931 -> 2949; executed 2949) — the authoring surface of the
# `agent-presets` unit: `AgentAuthoringTests` (13 — the save round trip through the real
# registry and the shipped root mapping, the stable id minted once with in-place edit and the
# enablement cascade on rename and remove, the duplicate-id and placeholder refusals with the
# loud copy, the invalid-row battery and the caps refusals, the environment-pairs fold, the
# draft kept on failure and cleared on success, the preset pick pre-filling from the detection
# fact, the remembered project directory, and the composed default unchanged) and
# `AgentAuthoringSurfaceTests` (5 — the authoring copy pins, the vocabulary-agreement pin
# between the surface's constants and the action layer's own, the unchanged D2 copy, the
# agents-section shape scan, and the binding defaults claiming nothing) — the count taken from
# the floor script's own parse in the ratchet commit.
#
# The agent-pins raise (2949 -> 2956; executed 2956) — the invariant suite of the
# `agent-presets` unit: `AgentPresetsInvariantTests` (7 — the PROBE-CODING-AGENT line run
# under the interposer and asserted verbatim with the unit's files in the tree, the saved-row
# round trip rendering through the composed wiring with enablement default off, the transport
# permitted set read off the pin file still exactly the two entries, the FileManager seam
# table read off the pin file still exactly the eight seams, the Family A/B tables and the
# policy no-default read off the pin file, the G5 digests recomputed with AppBootstrap at the
# authoring REFACTOR's re-anchored literal, and catalog+detection over a recording seam
# proving exactly the 24 existence checks and nothing else) — the count taken from the floor
# script's own parse in the ratchet commit.
#
# The project-directory RED raise (2956 -> 2958) — the working-directory defect's RED phase,
# the two rows the contract is written as before the field exists (compile-RED):
# `CodingAgentExecutionTests` grows the `/bin/pwd` working-directory row (a real temp
# directory, compared symlink-resolved — `/var` is a symlink on macOS, so the child's
# `getcwd` is physical) and `CodingAgentProviderTests` grows the run-closure row asserting
# `currentDirectoryURL == URL(fileURLWithPath: row.projectDirectory)`.
#
# The working-directory-source raise (2958 -> 2967; executed 2967) — the cwd read's contract
# suite grows nine tests in `WorkingDirectoryReadTests`: the seam returns the injected
# libproc closure's answer unchanged and nil for nil, the recording fake proves the exact
# call shape (the pid in, one call, nothing else), the real adapter's grant-free failure
# path answers nil for a pid that cannot exist, the Secure Input refusal answers nil before
# any pid read (the refusal-first ordering, the pid read never consulted), no focused app
# answers nil without consulting the libproc seam, a libproc failure answers nil quietly,
# the focused pid reaches the libproc seam exactly once, and the cwd read never joins the
# snapshot (resolution byte-identical, the metadata lane separate) — the count taken from
# the floor script's own parse in the ratchet commit.
#
# The invocation-carrier raise (2967 -> 2976; executed 2976) — the resolved-directory
# contract suite of the `active-project-detection` unit grows nine tests in
# `InvocationCarrierTests`: without resolvedDirectory byte-identical to today (the row's
# directory renders and runs, sentence asserted byte-for-byte), with it verbatim in both
# halves (the sentence shows the resolved value, never the row's, and the recording runner
# receives the same value as currentDirectoryURL — one resolution, describe and invoke),
# the both-nil clause-less sentence exercised directly on the shared render (the shipped
# row shape's resolution is never nil — the row's projectDirectory is required — so the
# nil leg of the sentence ships here and the configuration half pins the executor field's
# nil default, the pre-fix fallback), the gap-1 pin holding with arguments AND a resolved
# directory on the same invocation, the signal carrying the field through a reducer round
# trip with the confirm path rebuilding the identical invocation, the additive vocabulary
# (nil default, equality includes the field), and the empty refusal so absence has one
# spelling.
#
# agent-wiring-cwd (2026-10-01) adds seven: the composed round trip over an empty row
# (arm → the resolved directory verbatim on the card → confirm runs in it → the audit
# sentence shows it), the explicit row's zero-calls proof, the one-resolution-per-arm
# count across the whole round trip, the mid-card stability (the fake's answer changed
# after the card, the run stays in the arm-time value), the voice leg's detection
# (phrase → intent leg enrichment → the card carries the resolution → the confirm runs in
# it), the unwired voice leg's clause-less sentence, and the composed-default facts plus
# the R4 caption pin. The floor moves 2976 → 2983.
#
# The agent-pins raise (2983 -> 2991; executed 2991) — the invariant suite of the
# `active-project-detection` unit: `ActiveProjectInvariantTests` (8 — the PROBE-CODING-AGENT
# line run under the interposer and asserted verbatim with the unit's files in the tree, the
# module-coverage cross-check recomputed from the manifest and pinned to the same twelve
# library modules with the cross-check's own equality re-asserted, the transport permitted
# set read off the pin file still exactly the two entries, the FileManager seam table read
# off the pin file still exactly the eight seams, the AX family still the two one-file seams
# with the context seam's entry still AXContextSource.swift plus the new file's own naming
# contract, the Family A/B tables and the policy no-default read off the pin file, the G5
# digests recomputed with AppBootstrap at the wiring REFACTOR's re-anchored literal, and the
# zero-network default drive with the cwd read composed asserting the two zeroes) — the count
# taken from the floor script's own parse in the ratchet commit.
#
# The nil-directory-row raise (2991 -> 2999; executed 2999) — the working-directory defect's
# fix, `projectDirectory` optional end to end: `CodingAgentRegistryTests` grows 3 (a
# nil-directory row round-trips with absence as its one spelling — no key in the bytes, nil
# on reload; a blank or absent projectDirectory key is a valid nil-directory row loading
# quietly; the nil-directory row's canonical bytes pinned whole), `AgentAuthoringTests`
# grows 2 (an empty Project directory field saves and round-trips without the key; a
# whitespace-only field saves as nil), `AgentWiringCwdTests` grows 1 (a nil-directory row
# without detection is clause-less and the confirmed run carries no currentDirectoryURL),
# and `CodingAgentProviderTests` grows 2 (a nil-directory row describes clause-less and
# invokes without a currentDirectoryURL; the unexpected-arguments refusal is clause-less
# for a nil-directory row). The row-shape row was rewritten in place, not counted — the
# blank-project row flipped from skipped to valid. The lints and the G5 digests are
# untouched (AppBootstrap.swift unchanged) — the count taken from the floor script's own
# parse in the ratchet commit.
#
# The concrete-task pre-fill raise (2999 -> 3000; executed 3000) — the agent-authoring
# polish patch (`feat/active-project-detection/aliz`): a preset pick now pre-fills the
# arguments draft with the concrete default task (`ActionsTabCopy.agentDefaultTask` —
# "Summarize the current project"), rendered from the catalog's `<task>` placeholder, so
# a pick-then-save commits immediately; the executable pre-fill, the catalog pins and the
# `<task>`-Save refusal are untouched. `AgentAuthoringTests` grows 1 (the pre-filled row
# saves immediately with no placeholder in the draft or the row); the pre-fill test's two
# assertions and the placeholder-refusal test's first leg were rewritten in place, not
# counted — the count taken from the floor script's own parse in the ratchet commit.
#
# `task-carrier` (the `spoken-task-seeding` unit): +9 — `TaskCarrierTests` (the spoken-task
# substitution contract: no-taskText byte-identity, the single- and two-placeholder
# substitutions, the three loud refusals, the gap-1 pin beside taskText, the additive
# vocabulary legs). The carrier field compiles every pre-existing site unchanged — a field,
# not a file — so Family A/B and the transport lint are untouched — the count taken from the
# floor script's own parse in the ratchet commit.
#
# `utterance-threading` (the `spoken-task-seeding` unit): +6 — `UtteranceThreadingTests` (the
# utterance's path to the invocation: the driver's widened handler passes the full cleaned
# utterance to the action leg and the widened default falls through byte-identically; the
# phrase-armed placeholder row seeds the full utterance through card, confirm and audit; the
# non-placeholder row stays byte-identical with taskText nil; the placeholder row reached
# without an utterance is refused before the card and recorded; the surface arm of a
# placeholder row refuses loudly with the pinned copy, nothing recorded; the composed default
# facts unchanged). The widening was deliberate — the driver's compile pins updated in the
# GREEN commit, the handler's labeled spelling not expressible in a Swift function type
# (recorded there); `AppBootstrap.swift` is untouched, so the G5 pin never moved — the count
# taken from the floor script's own parse in the ratchet commit.
#
# `agent-pins` (the `spoken-task-seeding` unit): +8 — `SpokenTaskInvariantTests` (the
# invariant suite, acceptances 1-5: the PROBE-CODING-AGENT line verbatim-unchanged with the
# unit's files in the tree, agents=0 + spawnsSubprocess=false field-wise; the lint
# immobilities read from the lint suites' own literals — transport set exactly two,
# FileManager seams exactly eight, Family A's seven + Family B's one, the policy no-default;
# the G5 digests with AppBootstrap still 641b6445… — the threading REFACTOR recorded
# AppBootstrap never changed, so no re-anchor; the driver's compile pins — the widened
# handler's signature + silent default, the recipe's passthrough, the utterance-passing call
# site, the constructible pins; the zero-network default-configuration test green and the
# module-coverage cross-check set unchanged at the twelve modules — assertions only, no
# production code, no lint widening; all eight legs green on landing, the honest pins
# result). The count taken from the floor script's own parse in the ratchet commit.
#
# `executor-baseline` (the `agent-auth-baseline` unit): +4 — the env rows in
# `CodingAgentExecutionTests` (the baseline-environment contract: the default `[:]` is
# byte-identical to today — a real run with no baseline still shows the caller's PATH/HOME
# absent; baseline ∪ configured with the configured value winning over the env-printing
# child; an explicitly empty configured `HOME` beating a real baseline one — the intent
# rule; plus the N2 doc pin — the old "never the caller's environment" scrub promise gone
# from ShellExecutor.swift, the honest "never beyond the declared baseline and the row's own
# entries" rule present, a deterministic source scan). A field, not a file — the transport
# lint stays at exactly two permitted files untouched; the existing scrubbed-env row passes
# unchanged. The count taken from the floor script's own parse in the ratchet commit.
#
# `provider-baseline` (the `agent-auth-baseline` unit): +6 — `ProviderBaselineTests`, the
# provider half of the baseline contract (both providers carry the injected baseline into
# every configuration they build): the counting-engine rows asserting the configuration's
# `baselineEnvironment` — the agent's alongside the row's own environment, the shell's
# beside an empty row environment — the default-posture rows (a provider constructed
# without a baseline asks the engine for the empty dictionary, byte-identical to today),
# and the named consequence rows driven over a real `/usr/bin/env` child: a wired baseline
# reaches a shell child exactly as wired (nothing beyond the union), the unwired default
# reaches nothing. Init parameters, not files — the transport lint stays at exactly two
# permitted files untouched, and the Family A-B lints' permitted sets are unchanged. The
# count taken from the floor script's own parse in the ratchet commit.
#
# `wiring-baseline` (the `agent-auth-baseline` unit): +11 — `WiringBaselineTests`, the
# wiring-baseline invariant suite (acceptances 1-5: the HOME baseline wired into both
# provider constructions — the wiring's fact pinned as the exact composition literal and
# the wired value read off the configurations the providers build through the gate — the
# PROBE-CODING-AGENT line verbatim-unchanged under the interposer with the baseline wired
# and the hints on the surface, the auth hint's render under the Environment field and the
# root mapping carrying it across the module boundary, the D2 baseline line pinned and
# placed in the agents section, and the G5 digests with AppBootstrap at the wiring
# REFACTOR's re-anchored literal) plus the two auth-hint rows in `KnownAgentPresetsTests`
# (every hint pinned verbatim, the planted-wrong-hint control) — the count taken from the
# floor script's own parse in the ratchet commit.
#
# `agent-pins` (the `agent-auth-baseline` unit): +8 — `AuthBaselineInvariantTests`, the
# invariant suite (acceptances 1-5: the PROBE-CODING-AGENT line verbatim-unchanged under
# the interposer with the baseline in the tree — agents=0 + spawnsSubprocess=false
# field-wise; the lint immobilities read off the lint suites' own literals — the transport
# permitted set still exactly the two reviewed entries, the FileManager seams still exactly
# the eight, Family A's seven families and Family B's single minting file unchanged, and
# the policy parameter still default-less with all 96 submit call sites supplying it, count
# pinned; the digests — the dictation pair unchanged, AppBootstrap at the wiring REFACTOR's
# re-anchored literal bc2ce1fd… with every one of the five pin sites carrying the same
# value; the module-coverage cross-check green — no new module files; the zero-network
# default-configuration drive green with the baseline wired — a value in the environment of
# a child the default never spawns). Assertions only — no production code, no lint
# widening. The count taken from the floor script's own parse in the ratchet commit.
#
# `reply-carrier` (the `reply-text-rendering` unit): +7 — `ReplyCarrierTests`, the carrier
# suite (acceptances 1-6: the reply emitted once at schedule time — with the sink already
# holding it when the render resolves, the before-audio proof; the ask path's question
# emitted; the barge-in clear; the listening and idle clears; replyFailed keeps the text
# with the suppression not sticking; the unwired default byte-identical). Assertions only —
# the production change is the driver's additive sink plus the recipe's passthrough. The
# AppBootstrap wiring and the G5 re-anchor are deferred until `reply-state`'s
# `presentReply(_:)` exists (the ordering issue, reported). The count taken from the floor
# script's own parse in the ratchet commit.
#
# `reply-state` (the `reply-text-rendering` unit): +5 — `WidgetStateReducerTests`, the
# reply-text reducer rows (the set during conversing; the truncation at the named
# `WidgetTiming.maxReplyCharacters` cap; the barge-in `nil` clear; the converse-only drop
# outside conversing; the dictation/IDLE adoption clear) plus the amended phase-change row
# now carrying the text and the closed-set sweep carrying both `.replyPresented` shapes.
# The two compile pins in `WidgetContextReducerTests`/`WidgetConfirmationStateTests` grew to
# eight cases and the `EgressBadgeReducerTests` enumeration carries the action — renames and
# amendments, no count change there. The store's thin `presentReply(_:)` fold has no row of
# its own. Assertions and the reducer/store change only — no lint widening. The count taken
# from the floor script's own parse in the ratchet commit.
#
# `reply-wiring` (the `reply-text-rendering` unit, the carrier's deferred wiring): +1 —
# `AppBootstrapWiringTests.testTheConverseReplySinkIsWiredIntoTheWidgetStore`, the wiring
# row: the `composeConverseWiring(` call site's `converseReplySink:` closure is extracted
# from the source and asserted to read the root through the weak box, fold
# `root.widgetStore.presentReply(text)` and hop to the main actor — the shipped-composition
# pin shape (`configure` needs an `NSApplication`). The wiring closure itself is the only
# production change; the G5 re-anchor lands in this same REFACTOR (4e50ab8d… → bc2ce1fd…,
# all six pin sites). The count taken from the floor script's own parse in the ratchet
# commit.
#
# `reply-view` (the `reply-text-rendering` unit): +8 — `ReplyBubbleTests`, the bubble suite
# (acceptances 1-5: the show decision and its `WidgetView` source pin reading the pinned
# predicate and label; the verbatim carry; the exact copy pins; the never-a-target scan
# extended to the reply-bubble renderers; the five-cue cross-check) plus the two
# `WidgetCopyTests` rows (the predicate's nil/empty/answer rows and the verbatim label pin).
# The view renders the pill plus the conditional bubble (the card's chrome, the failsafe's
# 48-160 pt scroll, selectable, verbatim); the copy surface gains the predicate and the
# label. The token suite is untouched. The count taken from the floor script's own parse in
# the ratchet commit.
#
# `agent-pins` (the `reply-text-rendering` unit): +10 — `ReplyRenderingInvariantTests`, the
# invariant suite (acceptances 1-5: the PROBE-CODING-AGENT line verbatim-unchanged under the
# interposer with the reply carrier, the bounded state and the bubble in the tree —
# agents=0 + spawnsSubprocess=false field-wise; the lint immobilities read off the pin
# files' own literals and, where the claim is about the tree, re-run over it — the transport
# permitted set still exactly the two reviewed entries, the FileManager seams still exactly
# the eight, Family A's seven families and Family B's single minting file unchanged, the
# policy parameter still default-less with all 96 submit call sites supplying it, the
# ConversePhase family still confined to WidgetProjection.swift in VoccaCore, and the M4a
# no-remember scans still green over the unit's own reply rows; the digests — the dictation
# pair unchanged, AppBootstrap at bc2ce1fd… with all six pin sites carrying the same
# literal; the module-coverage cross-check recomputed from the manifest and pinned to the
# same twelve library modules with the cross-check's own equality re-asserted; and the
# zero-network default-configuration drive green with the reply rendering in the tree).
# Assertions only — no production code, no lint widening. The tree was green on all ten
# legs the day the suite landed (the honest pins result: the composed default did not move,
# the lints did not widen, the digests did not change); nothing was manufactured red. The
# count taken from the floor script's own parse in the ratchet commit.
#
# `composite-intent-resolver` (C13 slice 13, the phrase-then-keyword composite): +31 —
# `KeywordIntentResolverTests` +1 (F-C: every scalar U+0000-U+001F expands to valid JSON —
# `\u00XX`, zero-padded — and round-trips through `JSONSerialization`);
# `IntentPhraseStoreTests` +7 (the `keywordFallback` switch: absent/false off and silent, a
# non-Bool off with one log — the F1 no-coercion rule, `true` on with unknown keys still
# ignored, phrase rows unaffected, the shell row still refused at load with the switch on,
# the encode→decode round trip, and an off file encoding byte-identically to the shape
# before the switch); `CompositeIntentResolverTests` +11 (A1 the phrase hit short-circuits
# with the fallback spy at 0, primary toolCall/ask pass through, the fall-through, A3 the
# sub-threshold ask with at most three candidates, A4 both shell halves independently — the
# filtered catalog and the discarded fallback `.toolCall` naming an excluded provider, with
# its counterfactual — plus the real keyword resolver over an enabled shell row, the empty
# catalog, determinism through the existential); `CompositeIntentWiringTests` +4 (A6: off →
# a bare `PhraseIntentResolver`, on → the composite with the shell provider excluded and no
# shell resolution, re-read per turn without recomposing); `CompositeIntentRoundTripTests` +7
# (A2 a keyword hit on an outward-facing tool through the card — confirm runs, decline
# records the refusal and never invokes; D1 a read-only keyword hit auto-runs and is
# audited without a distinct marker; A3 the sub-threshold ask executes nothing; A4 an
# enabled shell tool never resolves and is never named in a toolCall or an ask; switch off,
# the same utterance resolves nothing); `ZeroNetworkTests` +1 (the PROBE-INTENT-COMPOSITE
# guard-the-guard; the composite line and its `-UNFILTERED` counterfactual are asserted
# inside the existing default-configuration drive). The lint rows in
# `IntentSeamBoundaryTests`/`ConverseWiringSeamBoundaryTests` are reviewed row edits, no
# count change. The G5 pin re-anchored twice, deliberately (bc2ce1fd… → d46fd928… →
# a0dae00b…, the second for the keyword leg's coding-agent exclusion; each computed
# with `shasum -a 256` after the unit's last composition-root edit, never edited-to-match;
# all seven pin sites carry the same literal; the dictation pair 1baeb2de…/ce70ca10…
# unchanged). The shipped default did not move (switch absent → off → phrase-only). The
# count taken from the floor script's own parse in the ratchet commit.
#
# `composite-intent-resolver` final-review fix wave (the coding-agent exclusion): +3 —
# `CompositeIntentWiringTests` +2 (an enabled `vocca.agent` row the bare keyword resolver
# reaches returns `.none` through the switch-on composition, with its counterfactual; a phrase
# row naming the agent still resolves — the exclusion closes the keyword leg only);
# `CompositeIntentRoundTripTests` +1 (an enabled agent row never resolves by keyword through
# the composite — no card, no description, no invocation). The exact-set pin widened to the
# two IDs in place (no count change). G5 re-anchored a second time in the unit
# (d46fd928… → a0dae00b…). The count taken from the floor script's own parse on a clean build.
#
# `converse-intent-wiring` (the shipped voice leg is wired): +20 — `ConverseIntentClosuresTests`
# +9 (B1 a released root and an absent wiring answer nil from both closures, a present
# wiring's resolution returned as-is; B2 a closure built before the wiring is assigned
# resolves through it after; B3 a read-only tool returns the wiring's ack, audited, no card;
# B4 a destructive tool speaks "Confirm on screen." with the card up and nothing invoked; B5 a
# second action while the card is up speaks the line and changes nothing; B6 a nil with no
# card stays nil so the driver echoes; B7 a non-nil result — the failure copy included — is
# returned verbatim even with a card up); `ConverseIntentWiringTests` +10 (B8 through the
# real `ConverseLoopDriver`: a read-only phrase hit speaks "Done.", a destructive hit speaks
# the confirm line and never the echo, an empty table / no enabled tool / no wiring / a
# released root / a miss / a nil-with-no-card hit each speak the echo byte-identical, a
# second destructive request while the card is up speaks the line again, and the turns after
# a confirmed card behave normally); `AppBootstrapWiringTests` +1 (B9 the
# `composeConverseWiring(` call site passes `intentProvider:`/`intentActionHandler:` whose
# values are the static's closures, reaching the root through `rootBox`). No lint rows (the
# static lives in ConverseWiring.swift, already permitted). The G5 pin re-anchored once,
# deliberately (a0dae00b… → bfeed81f…, computed with `shasum -a 256` after the unit's only
# composition-root edit, never edited-to-match; all seven pin sites; the dictation pair
# 1baeb2de…/ce70ca10… unchanged). PROBE-CONVERSE unchanged (it wires nil closures on
# purpose). 3117 + 9 + 10 + 1 = 3137, the count taken from the floor script's own parse.
#
# `intent-provider-routing` (the intent leg routes by providerID): +24 —
# `AuditActionProviderTests` +2 (P1 a foreign providerID with an `audit.*` tool id is not
# served — the "does not serve … Nothing will happen." sentence; a foreign `audit.clear`
# through the real executor with approval deletes nothing); `AgentWiringCwdTests` +1 (P2 an
# audit-provider invocation whose toolID equals an agent id takes no agent path — no cwd
# read, no placeholder refusal, no taskText); `RoutedIntentWiringTests` +9 (R1 `vocca.agent`
# with the agent side composed reaches it, absent falls through to the audit wiring, every
# other providerID — shell and case/whitespace variants included — reaches the audit wiring,
# replies pass through including nil and per branch, resolve/executor/policy are the audit
# wiring's, `spawnsSubprocess` is false even over lying stubs; R2 a router built before the
# agent slot is assigned dispatches to it after, the slot read on every call);
# `AgentProviderRoutingE2ETests` +9 (E1 a phrase reaches the agent card and only Confirm runs
# it, Decline runs nothing, the audit wiring's confirm never runs an agent card, an empty
# utterance on a placeholder row is cancelled with no card, the converse closures speak
# "Confirm on screen." and keep one card; E2 no click across many voice turns never runs, no
# phrase file resolves nothing, the composed default spawns no subprocess; E3 a foreign
# `audit.clear` under the agent provider never deletes); `AppBootstrapWiringTests` +3 (G1
# `configure` assigns the router with the weak lazy agent lookup; the agent launch task stores
# the agent intent wiring over the agent executor; the card's Confirm/Decline route by
# providerID — a swapped agent/audit route fails it, recorded mutation). Lint rows: no lint row
# was needed. The G5 pin re-anchored once, deliberately (bfeed81f… →
# 8110b86e…, computed with `shasum -a 256` after the unit's last composition-root edit, never
# edited-to-match; all seven pin sites; the dictation pair 1baeb2de…/ce70ca10… unchanged).
# PROBE-CONVERSE / PROBE-INTENT-DEFAULT / PROBE-CODING-AGENT unchanged.
# 3137 + 2 + 1 + 9 + 9 + 3 = 3161, the count taken from the floor script's own parse.
#
# `turn-history` (the bounded recent-turns window): +74 —
# `VoccaConversationTargetTests` +5 (the module scaffold, the `VoccaContextTargetTests`
# pattern), `ConversationHistoryStoreTests` +17 (record/round-trip and relaunch, the
# 51st-turn evicts the oldest, truncation at the 2000-character bound, the most-recent-only
# interrupted mark and its empty no-op, clear-deletes, load-over-missing never writes, the
# atomic commit via the injected seam spy, the tolerant decode, the encoded-shape byte pin, the
# `onChange` counts); `InjectionSeamBoundaryTests` +1 (the "conversation" row — the ninth
# FileManager seam — with its planted-identifier control; the exact-set pin widened, the
# Eight→Nine rename); the mirror pins renamed in five suites (net 0);
# `ConversationRecordingDriverTests` +12 (record at commit, awaited before `.speakReply`, the
# barge-in mark, the failed/skip rows, default neutrality through the real driver);
# `ConversationTabCopyTests` +9; `ConversationTabReducerTests` +8; `MenuBarStateTests` +3;
# `SettingsTabTests` +3 (the eight-tab rename plus the conversation page's row tests);
# `ConversationWiringTests` +9 (the composition pins and the temp-store round trip);
# `AppBootstrapWiringTests` +7 (store construction, the recorder passed, the bindings closures,
# the call-site forward of both menu-bar facts). No lint rows. The G5 pin re-anchored once,
# deliberately (8110b86e… → 820ffdb2…, computed with `shasum -a 256` on 2026-10-11 after the
# unit's only composition-root edit, never edited-to-match; all seven pin sites; the dictation
# pair 1baeb2de…/ce70ca10… unchanged). PROBE-CONVERSATION is new (the store's launch-shaped
# round trip over a temp directory); PROBE-CONVERSE / PROBE-INTENT-DEFAULT /
# PROBE-CODING-AGENT unchanged. 3161 + 5 + 17 + 1 + 12 + 9 + 8 + 3 + 3 + 9 + 7 = 3235, the
# count taken from the floor script's own parse.
#
# `intent-and-surface` (the MCP router arm, card routing, prefix exclusion and surface
# discovery): +7 — `MCPIntentAndSurfaceTests` +6 (A1 the phrase→card→confirm round trip over the
# real MCP wiring with the G2 no-click-before-a-click check, A2 the disabled tool refused by
# attempting the call, A3 the foreign providerID never reaching the MCP provider, A4 the
# composite prefix exclusion with its discard and filter counterfactuals, A5 discovery's
# per-server rows and the enablement key they toggle, A6 the discovery failure keys with nothing
# enabled); `CompositeIntentResolverTests` +1 (the prefix half and its counterfactual). No lint
# row was needed — the changes sit in already-permitted files, and no new `BlastRadius`/
# `ActionSummary` identifier is spelled. The G5 pin re-anchored once, deliberately
# (820ffdb2… → d2b8452e…, computed with `shasum -a 256` on 2026-10-12 after the unit's last
# composition-root edit, never edited-to-match; all seven pin sites; the dictation pair
# 1baeb2de…/ce70ca10… unchanged). PROBE-INTENT-DEFAULT / PROBE-INTENT-COMPOSITE /
# PROBE-CODING-AGENT unchanged. 3235 + 11 (the two unraised `mcp-*` units) + 7 = 3253, the
# count taken from the floor script's own parse.
#
# `probe-and-pins` (the PROBE-MCP-VOICE drive and the pinned default): +6 —
# `ZeroNetworkTests` +1 (the guard-the-guard for the new PROBE-MCP-VOICE line: the composed MCP
# default's facts — `servers=0`, `spawnsSubprocess=false`, no launch, no provider — and the
# seeded in-memory round trip, the disabled-tool refusal and the foreign-provider refusal)
# plus the five invariant suites' mirror tests +1 each (`ReplyRenderingInvariantTests`,
# `AuthBaselineInvariantTests`, `ActiveProjectInvariantTests`, `AgentPresetsInvariantTests`,
# `SpokenTaskInvariantTests`) — the PROBE-CODING-AGENT mirror precedent, applied to the new
# line. No new drive test file, no new module: the drive lives in `Sources/VoccaNetworkProbe/
# MCPVoiceDrive.swift` and the witness it mints is the already-covered `VoccaBootstrap` /
# `VoccaActions`. Lint tables widened, no new tests: `ActionSeamBoundaryTests` +1 ActionInvocation
# row (`VoccaNetworkProbe/MCPVoiceDrive.swift`), `IntentSeamBoundaryTests` +1 row each for
# `ToolReference`, `PhraseIntentResolver` and `PhraseIntentRow` (the drive builds the one-tool
# catalog its phrase resolves against and constructs the real classifier — the `IntentDrive`
# precedent). The G5 pin is **not** re-anchored — `AppBootstrap.swift` was not edited, and the
# digest stays `d2b8452e…`; the dictation pair `1baeb2de…`/`ce70ca10…` unchanged. PROBE-MCP is
# unchanged; PROBE-MCP-VOICE is new. 3253 + 6 = 3259, the count taken from the floor script's
# own parse.
#
# `agent-home-detection` (the home-relative detection widening): +7 — `AgentCLIDetectionTests`
# +7 (A1 a home-installed CLI resolves against the injected home — the founder's
# `~/.opencode/bin/opencode`; A2 a nil/empty home widens nothing and is byte-identical to
# today; A3 the resolution order is name-major with a home: absolute trio → home dirs → PATH;
# A4 `homeRelativeCandidatePaths` pinned verbatim and every entry relative; A7 a trailing-slash
# home is normalised by one rule; A6 the composition root's `detectAgents` closure passes
# `homeDirectory: NSHomeDirectory()`). No lint row was needed — a new `AgentCLIDetection`
# parameter and constant and a call-site edit; `AgentCLIDetection.swift` stays Foundation-free
# and names no `FileManager`/transport family (its own file-lint test re-asserts it). The G5 pin
# re-anchored once, deliberately (d2b8452e… → 88172139…, computed with `shasum -a 256` on
# 2026-10-12 after the unit's last composition-root edit, never edited-to-match; all seven pin
# sites; the dictation pair 1baeb2de…/ce70ca10… unchanged). PROBE-* unchanged. 3259 + 7 = 3266,
# the count taken from the floor script's own parse.
#
# `phrase-authoring-ui` (the in-app authoring surface + the F-A audit rows): +40 —
# `IntentPhraseStoreTests` +11 (the save-time refusals: shell/duplicate/empty/long, the
# deterministic order, `save(_:ifUnchangedFrom:)`, the `fileURL` accessor), `AuditEnablementTests`
# +12 (the audit row source, the section fold, the default-off reapply, the D2 copy + the
# `audit.clear` warning, no arm affordance, the binding claims-nothing default), `PhraseAuthoringTests`
# +16 (the round trip, byte preservation, the `keywordFallback` toggle, the refusals, edit/remove,
# the conflict guard, the cross-module agreement pin) and `AppBootstrapWiringTests` +1 (the two
# new bindings at the one construction site). No new module; the transport lint stays two files;
# the FileManager seam table is untouched. The G5 pin re-anchored once, deliberately
# (88172139… → 7cfdd821…, computed with `shasum -a 256` on 2026-10-17 after the unit's
# composition-root edits, never edited-to-match; all seven pin sites; the dictation pair
# 1baeb2de…/ce70ca10… unchanged). PROBE-* unchanged. 3266 + 40 = 3306, the count taken from the
# floor script's own parse.
#
# Raised by the `reply-copy-affordance` unit (issue #64, 2026-10-21): `ReplyBubbleTests` +4 (the
# pinned affordance copy, the view's render pin, the panel's first-mouse + never-key pin, and the
# root's pasteboard-write pin). `VoccaUI` still names no pasteboard; the G5 pin re-anchored once,
# deliberately (7cfdd821… → 58441952…, computed with `shasum -a 256` on 2026-10-21 after the
# composition-root edit, never edited-to-match; all seven pin sites; the dictation pair
# 1baeb2de…/ce70ca10… unchanged). 3306 + 4 = 3310.
#
# Raised by the `intent-probe-isolation` unit (issue #65, 2026-10-21): `ZeroNetworkTests` +1
# (the directory-seam source pin), and the `PROBE-INTENT-DEFAULT` line gains
# `store.location=temporary` with its guard row. The G5 pin re-anchored once, deliberately
# (58441952… → 7acaac37…, computed with `shasum -a 256` on 2026-10-21 after the
# composition-root's one signature/construction edit, never edited-to-match; all seven pin
# sites; the dictation pair 1baeb2de…/ce70ca10… unchanged). 3310 + 1 = 3311.
#
# Raised by the `intent-ask-display-names` unit (issue #66, 2026-10-21):
# `AppBootstrapWiringTests` +2 (the spoken-name table and the two-composition source pin). The
# G5 pin re-anchored once, deliberately (7acaac37… → c8af0f3f…, computed with `shasum -a 256`
# on 2026-10-21 after the composition root's two `displayName:` arguments and the name helper,
# never edited-to-match; all seven pin sites; the dictation pair unchanged). 3311 + 2 = 3313.
#
# Raised by the `action-card-session-guard` unit (issue #67, 2026-10-21):
# `ModeRoutingCompositionTests` +1 (an armed card is cleared when the session ends). The G5 pin
# re-anchored once, deliberately (c8af0f3f… → 22170921…, computed with `shasum -a 256` on
# 2026-10-21 after the one `applyModeEffect` line, never edited-to-match; all seven pin sites;
# the dictation pair unchanged). 3313 + 1 = 3314.
#
# Raised by the 2026-12-28 follow-through: ParakeetCoreTests +1 (partial accumulator),
# ParakeetStreamingWERTests +1 (env-gated tuned-window measurement), CloudDictationWiringTests
# +1 (auth-after-audio notice), FailsafeReasonTests +1 (cloud copy pins), CloudRootWiringTests
# +2 (offer composition and egress precedence), ZeroNetworkTests +1 (PROBE-CLOUD cloud cycle).
# 3357 + 7 = 3364.
#
# Raised by the direct-input-streaming follow-up (2026-12-28): LiveTextStreamingTests +5 (edit
# plan, session streaming/commit, clear, refusals, composition-root wiring pin),
# LiveStreamPipelineTests +3 (field streaming+final commit, cancel clear, gate off clear),
# CloudDictationWiringTests +1 (cloud partials in field), StreamingEngineAdoptionTests +1
# (env-gated real Nemotron manifest/download/engine check). 3364 + 10 = 3374.
#
# Raised by the fast-preview follow-up (2026-12-28): PreviewStreamingEngineTests +5 (preview
# partials + Parakeet batch final, prepare-failure fallback, batch delegation, factory wiring
# pin, env-gated real preview/final check). 3374 + 5 = 3379.
#
# Raised by the frameless floating windows follow-up: FailsafePanelContractTests +1 (panel
# borderless/transparent pin). 3379 + 1 = 3380.
#
# Raised by expanded BYOK providers: CloudSTTProviderTests +9 (resample + 8 provider adapter
# tests), CloudSettingsTests +1 (catalog facts), CloudRootWiringTests +1 (all providers compose
# offers). 3380 + 11 = 3391.
#
# Raised by harness-skill-invocation: HarnessSkillRewriterTests +10, HarnessSkillCatalogReaderTests
# +6, HarnessDetectorTests +8 (tree/detection/resolver/wiring pin), DictationPipelineTests +1,
# LiveStreamPipelineTests +1. 3391 + 26 = 3417.
#
# Raised by the multi-session/home-skill follow-up: HarnessSkillRewriterTests +1 ("use the skill
# <name>"), HarnessSkillCatalogReaderTests +1 (personal home skills), HarnessDetectorTests +2
# (all-session scan + ambiguity precedence). 3417 + 4 = 3421.
#
# Raised by ASR-slip tolerance: HarnessSkillRewriterTests +2 (fuzzy match of "vocal report" to
# vocca-report and threshold negative cases). 3421 + 2 = 3423.
#
# Raised by frontmatter triggers/aliases and empty-arguments handling: HarnessSkillCatalogReaderTests
# +1 ("Run the next scale for this project." -> /vocca-next via trigger/suffix alias + phonetic
# "scale"/"skill" suffix + empty arguments). 3423 + 1 = 3424.
#
# Lowered by the Conversation UI simplification: removed 3 MenuBar mode-row copy tests and 3
# Conversation-tab/SettingsTab pins, added 2 pins (General embeds history; tray has no mode rows).
# 3424 - 4 = 3420.
#
# Raised by own-speech-model M2 (context-vocabulary): DictationContextTests +7 (ranking/dedup/
# canonical round-trip, consent denial, caps/secret exclusion, default + contextual engine
# dispatch, project reader metadata-only/filtering/limit). 3420 + 7 = 3427.
#
# Raised by own-speech-model M4 (experimental-model-engine): ExperimentalModelEngineTests +6
# (manifest pin, absent model fallback, present model context+identity, runner failure fallback,
# selection/copy agreement, WAV encoding). 3427 + 6 = 3433.
#
# Raised by own-speech-model M5 (correction-capture): CorrectionCaptureTests +5 (default-off no
# files, opt-in capture/update/export/delete, clear, wrapper off, wrapper on). 3433 + 5 = 3438;
# cleaned-final-text capture + injector decorator (+4). 3438 + 4 = 3442.
#
# Raised by experimental frozen bridge support: ExperimentalModelEngineTests +1 (frozen
# executable runtime receives model dir and returns text). 3442 + 1 = 3443.
#
# Raise it by hand, in the commit that changes the count, whenever the suite grows on purpose.
MINIMUM_EXECUTED_TESTS=3443

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

log_file="$(mktemp -t vocca-swift-test.XXXXXX)"
trap 'rm -f "$log_file"' EXIT

set +e
(cd "$REPO_ROOT" && swift test "$@") 2>&1 | tee "$log_file"
test_status="${PIPESTATUS[0]}"
set -e

if [ "$test_status" -ne 0 ]; then
    # The suite itself failed. That is a real, loud failure and needs no help from this script;
    # exit with swift test's own status so the reason in the log is the reason in the exit code.
    exit "$test_status"
fi

# XCTest prints "Executed N tests" once per suite and once for the whole run. The largest number
# is the run total, which is what the floor is about. `sort -n | tail -1` rather than parsing the
# "All tests" line specifically, because that line's exact wording is XCTest's, not ours.
executed="$(grep -oE 'Executed [0-9]+ tests' "$log_file" | grep -oE '[0-9]+' | sort -n | tail -1 || true)"
: "${executed:=0}"

if [ "$executed" -lt "$MINIMUM_EXECUTED_TESTS" ]; then
    printf '%s\n' \
        "::error::swift test executed $executed tests (floor: $MINIMUM_EXECUTED_TESTS). swift test exits 0 when it discovers nothing, so a green run proves nothing without this check. Either test discovery broke (methods renamed off the 'test' prefix, the test target dropped from Package.swift, a --filter matching nothing), or the suite genuinely shrank and the floor in Scripts/test-with-floor.sh needs a deliberate, reviewed edit." >&2
    exit 1
fi

printf '%s\n' "swift test executed $executed tests (floor: $MINIMUM_EXECUTED_TESTS)."

# THE MEASUREMENT HARNESS, COMPILED — because `swift test` cannot see it
#
# `Tools/TimerProbe/` is deliberately not a package target (it links AppKit and puts a real
# `NSApplication` on the screen, which nothing in the suite may do), so `swift build` and
# `swift test` never compile it. It is not decoration: it is what measured the run-loop-mode hazard
# and App Nap — the two hazards CI structurally cannot reach — and `SMOKE_CHECKLIST.md` steps 8-11
# send a human to run it before a release.
#
# This ran in CI only, as its own workflow step, and that is exactly how it broke: `hotkey-source`'s
# final-review commit added `stopWithoutAssertingIsolation()` to `RepeatingTimer`, the probe's own
# `DefaultModeTimer` conformer was not updated, and *every local signal stayed green* — the suite,
# the floor, `swift build --build-tests` under strict concurrency, all of them. Master went red on
# merge. The probe's own source predicted this in as many words ("it bit-rots silently the first
# time `RepeatingTimer` ... changes shape") and the prediction was right, because the check that
# would have caught it was not in the path anyone runs.
#
# So it runs here, in the one command the repository documents as *the* way to check the package,
# and the workflow step it duplicated has been deleted rather than left as a step that can no longer
# fail. The cost is a few seconds of incremental compile on a tree `swift test` has just built.
#
# It compiles and stops. Running a measurement needs a window server session and a human, which is
# the whole reason those two hazards are smoke steps.
set +e
"$REPO_ROOT/Scripts/measure-timers.sh" --build-only
harness_status=$?
set -e

if [ "$harness_status" -ne 0 ]; then
    printf '%s\n' \
        "::error::The timer measurement harness (Tools/TimerProbe) does not compile. It is not a package target, so nothing else in a local run or in CI compiles it — this check is the only one. It links the shipped VoccaHotkey, so a change to RepeatingTimer, WatchdogPolicy or TapHealthPolling breaks it here first. Fix the conformance rather than skipping the check: this harness is what measured the run-loop-mode hazard and App Nap, and SMOKE_CHECKLIST.md steps 8-11 tell a human to run it before every release." >&2
    exit "$harness_status"
fi

# THE ENGINE-START HARNESS, COMPILED — for the same reason and by the same rule

#

# `Tools/EngineStartProbe/` opens the microphone, which nothing in `swift test` may do, so it is not

# a package target either and nothing else compiles it. It is what answered `prd.md:280` — the

# engine-start cost the PRD had required since C1 was planned and nobody had taken — and the number

# it produced is what decided that the capture start happens off the tap callback

# (`CaptureStartTiming`). A harness that stops compiling is a number that cannot be re-taken, and the

# doc comments quoting it become unfalsifiable claims.

#

# It does not link the package: at the time it was written there was no adapter to link, because the

# engine graph is the phase after this one. When there is, this is where it should be measured.

set +e

"$REPO_ROOT/Scripts/measure-engine-start.sh" --build-only

engine_harness_status=$?

set -e



if [ "$engine_harness_status" -ne 0 ]; then

    printf '%s\n' \

        "::error::The engine-start measurement harness (Tools/EngineStartProbe) does not compile. It is not a package target, so this check is the only one. It is the instrument behind every engine-start number quoted in CaptureStartTiming, HotkeyEventSink.receive(_:) and SessionAudioSource.beginCapture() — if it cannot be run, those numbers cannot be re-taken and become claims nobody can check. Fix it rather than skipping it." >&2

    exit "$engine_harness_status"

fi





# THE ASR SPIKE PROBE, COMPILED — for the same reason, and because it is the first consumer

# of the repository's first external dependency.

#

# `Tools/ASRSpike/` depends on FluidAudio and is deliberately not a package target: nothing in

# `swift build` or `swift test` would ever compile it, and a FluidAudio API rename would surface

# only at the moment the model is actually needed — months later, mid-implementation. The probe

# is what measured the F1 spike's numbers (build, download, load, transcribe on a hosted

# runner), and `SMOKE_CHECKLIST.md` step 17 and `spike_20260809.md` send a human to it.

#

# The cost is the one the spike was asked to measure: FluidAudio now compiles on every suite

# run. That is a deliberate price for never discovering the dependency is broken at the moment

# of need.

set +e

"$REPO_ROOT/Scripts/measure-asr-spike.sh" --build-only

spike_status=$?

set -e



if [ "$spike_status" -ne 0 ]; then

    printf '%s\n' \

        "::error::The ASR spike probe (Tools/ASRSpike) does not compile. It is the repository's first FluidAudio consumer and is not a package target, so this check is the only thing that compiles it. A FluidAudio API change breaks it here first. Fix the probe rather than skipping the check: it is what the F1 spike and SMOKE_CHECKLIST.md step 17 run." >&2

    exit "$spike_status"

fi


