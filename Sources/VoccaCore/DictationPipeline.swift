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

/// What the dictation pipeline did with one session — the widget-facing answer of the loop
/// wiring's routing half.
///
/// Three cases, and the set is closed for the reason every enum in this module is closed: a
/// fourth thing the pipeline can do must be given a meaning here rather than quietly inheriting
/// one of these. ``idle`` is *not* a failure — it is the honest answer of every path that has
/// nothing for the widget to show (a cancelled session, an empty press, a delivered transcript);
/// ``transcriptHeld`` and ``reasonOnly`` are the two surfaces the FAILSAFE window renders
/// (`prd.md:80-88`, PRD R5).
public enum PipelineSurface: Sendable, Equatable {
    /// Nothing to present: the session was cancelled, captured nothing, delivered its text, or
    /// was not an ended session at all.
    case idle

    /// The ladder fell through to the failsafe, the handoff held the transcript durably (I1 —
    /// `ARCHITECTURE.md:199`), and here it is, verbatim, for the FAILSAFE window to present.
    case transcriptHeld(HeldTranscript)

    /// A reason-only notice: voice processing failed or the failsafe refused custody. **No text
    /// was ever held** — the reason-only window state has nothing to copy and nothing to retry
    /// (`FailsafeState.reasonShown`, the failure-surfaces aspect).
    case reasonOnly(FailsafeReason)
}

/// The outcome of one live-streaming dictation route (`live-partials` M2): the final was routed
/// through the normal decision table, or the route was cancelled before a final arrived and the
/// router owns the terminal's record semantics.
public enum LiveRouteOutcome: Sendable, Equatable {
    /// A final transcript (or a failure/empty row) was routed — the record is already finalized.
    case routed(PipelineSurface)
    /// The task was cancelled before a final transcript; no record or span was touched, nothing
    /// was injected. The router cancels the session's terminal as its existing rules require.
    case cancelled(engine: EngineIdentity)
}

/// The session's live streaming route (M2): consume the session's chunks **while recording**,
/// emit partials to the widget-only sink as the engine produces them, and route the one final
/// once the chunk stream closes at key-up.
///
/// Cancellation before the final is a discard with no pipeline side effects (no ASR span, no
/// recorder finalize, no injector touch): the caller owns whether and how that terminal is
/// recorded, so the existing cancelled-session record shape (`.aborted`, engine nil) is
/// preserved exactly. The ASR span is measured from **key-up** — when the chunk source ends — to
/// the final arriving; pre-key-up streaming work is display/accumulation and carries no latency
/// claim, preserving the closed-span contract's meaning.
public extension DictationPipeline {
    /// The engine this pipeline transcribes through — exposed for the router's cancelled-
    /// transcribing attribution.
    var engineIdentity: EngineIdentity { engine.identity }

    func routeLive(
        chunks: AsyncStream<AudioBuffer>,
        target: @escaping @Sendable () async -> TargetContext,
        sessionID: @escaping @Sendable () async -> SessionRecord.ID?
    ) async -> LiveRouteOutcome {
        guard !Task.isCancelled else { return .cancelled(engine: engine.identity) }
        // Captured once when live streaming is wired: provisional text streams into the context
        // resolved at key-down, and the final reconciles in the same target.
        let liveTarget: TargetContext? = liveText == nil ? nil : await target()
        if let cloudOffer = await cloudOffer?.currentOffer() {
            return await routeCloudLive(
                cloudOffer, chunks: chunks, target: target, liveTarget: liveTarget,
                sessionID: sessionID)
        }
        return await routeLocalLive(
            chunks: chunks, target: target, liveTarget: liveTarget, sessionID: sessionID)
    }

    /// The local engine's live route (the original body of `routeLive`).
    private func routeLocalLive(
        chunks: AsyncStream<AudioBuffer>,
        target: @escaping @Sendable () async -> TargetContext,
        liveTarget: TargetContext? = nil,
        sessionID: @escaping @Sendable () async -> SessionRecord.ID?
    ) async -> LiveRouteOutcome {
        guard !Task.isCancelled else {
            await liveText?.clear()
            return .cancelled(engine: engine.identity)
        }
        let liveStart = clock?.now
        let keyUp = LiveKeyUpClock()
        let observed = AsyncStream<AudioBuffer> { continuation in
            let task = Task {
                for await chunk in chunks {
                    continuation.yield(chunk)
                }
                if let clock {
                    await keyUp.set(clock.now)
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }

        var finalTranscript: Transcript?
        do {
            for try await transcript in engine.stream(observed) {
                if Task.isCancelled {
                    await liveText?.clear()
                    return .cancelled(engine: engine.identity)
                }
                if transcript.isFinal {
                    finalTranscript = transcript
                    break
                }
                partialSink?.presentPartial(transcript.text)
                if let liveText {
                    if liveTextEnabled() {
                        if let liveTarget {
                            await liveText.present(transcript.text, in: liveTarget)
                        }
                    } else {
                        await liveText.clear()
                    }
                }
            }
        } catch is CancellationError {
            await liveText?.clear()
            return .cancelled(engine: engine.identity)
        } catch {
            await liveText?.clear()
            if Task.isCancelled {
                return .cancelled(engine: engine.identity)
            }
            let resolvedID = await sessionID()
            let asrStart = await keyUp.at ?? liveStart
            await recordASRSpan(from: asrStart, sessionID: resolvedID)
            await finalize(sessionID: resolvedID, outcome: .failed, engine: engine.identity)
            return .routed(.reasonOnly(.transcriptionFailed))
        }

        guard let finalTranscript else {
            await liveText?.clear()
            if Task.isCancelled {
                return .cancelled(engine: engine.identity)
            }
            let resolvedID = await sessionID()
            let asrStart = await keyUp.at ?? liveStart
            await recordASRSpan(from: asrStart, sessionID: resolvedID)
            await finalize(sessionID: resolvedID, outcome: .failed, engine: engine.identity)
            return .routed(.reasonOnly(.transcriptionFailed))
        }
        if Task.isCancelled {
            await liveText?.clear()
            return .cancelled(engine: engine.identity)
        }
        let resolvedTarget: TargetContext
        if let liveTarget {
            resolvedTarget = liveTarget
        } else {
            resolvedTarget = await target()
        }
        let resolvedID = await sessionID()
        let asrStart = await keyUp.at ?? liveStart
        await recordASRSpan(from: asrStart, sessionID: resolvedID)
        let surface = await routeFinal(
            finalTranscript, target: resolvedTarget, sessionID: resolvedID, liveText: liveText)
        return .routed(surface)
    }

    /// The cloud BYOK live route (`byok-cloud-stt` M4): stream chunks to the selected provider,
    /// forward its partial snapshots to the same widget sink, route the provider's final through
    /// the shared decision table with a non-local engine identity, and close the session on every
    /// path. A failure to start before any audio is sent falls back to the local engine.
    private func routeCloudLive(
        _ offer: CloudSTTSessionOffer,
        chunks: AsyncStream<AudioBuffer>,
        target: @escaping @Sendable () async -> TargetContext,
        liveTarget: TargetContext? = nil,
        sessionID: @escaping @Sendable () async -> SessionRecord.ID?
    ) async -> LiveRouteOutcome {
        let cloudIdentity = offer.engineIdentity
        guard !Task.isCancelled else {
            await liveText?.clear()
            return .cancelled(engine: cloudIdentity)
        }
        let liveStart = clock?.now
        let session = offer.provider.makeSession(credential: offer.credential)
        let collector = CloudFinalBox()
        let eventsTask = Task { [partialSink, liveText, liveTextEnabled, liveTarget] in
            do {
                for try await event in session.events {
                    if event.isFinal {
                        await collector.setFinal(event.text)
                    } else if !event.text.isEmpty {
                        partialSink?.presentPartial(event.text)
                        if let liveText {
                            if liveTextEnabled() {
                                if let liveTarget {
                                    await liveText.present(event.text, in: liveTarget)
                                }
                            } else {
                                await liveText.clear()
                            }
                        }
                    }
                }
            } catch {
                await collector.setError(error)
            }
        }

        do {
            try await session.start()
        } catch {
            eventsTask.cancel()
            await session.cancel()
            await liveText?.clear()
            if Task.isCancelled { return .cancelled(engine: cloudIdentity) }
            // D7: a failure before any audio is sent runs the session locally.
            onCloudFallback?(error as? CloudSTTError)
            return await routeLocalLive(
                chunks: chunks, target: target, liveTarget: liveTarget, sessionID: sessionID)
        }

        var totalSamples = 0
        do {
            for await chunk in chunks {
                guard !Task.isCancelled else {
                    eventsTask.cancel()
                    await session.cancel()
                    await liveText?.clear()
                    return .cancelled(engine: cloudIdentity)
                }
                guard !chunk.samples.isEmpty else { continue }
                try await session.send(chunk)
                totalSamples += chunk.samples.count
            }
            guard !Task.isCancelled else {
                eventsTask.cancel()
                await session.cancel()
                await liveText?.clear()
                return .cancelled(engine: cloudIdentity)
            }
            try await session.finish()
        } catch {
            eventsTask.cancel()
            await session.cancel()
            await liveText?.clear()
            if Task.isCancelled { return .cancelled(engine: cloudIdentity) }
            let resolvedID = await sessionID()
            let asrStart = clock?.now ?? liveStart
            await recordASRSpan(from: liveStart ?? asrStart, sessionID: resolvedID)
            await finalize(sessionID: resolvedID, outcome: .failed, engine: cloudIdentity)
            return .routed(.reasonOnly(cloudFailureReason(error)))
        }

        let keyUpAt = clock?.now
        let eventError: Error? = await withTaskCancellationHandler {
            await eventsTask.value
            return await collector.error
        } onCancel: {
            eventsTask.cancel()
            Task { await session.cancel() }
        }
        if Task.isCancelled {
            await session.cancel()
            await liveText?.clear()
            return .cancelled(engine: cloudIdentity)
        }
        let resolvedTarget: TargetContext
        if let liveTarget {
            resolvedTarget = liveTarget
        } else {
            resolvedTarget = await target()
        }
        let resolvedID = await sessionID()
        if let eventError {
            await liveText?.clear()
            await recordASRSpan(from: keyUpAt ?? liveStart ?? .zero, sessionID: resolvedID)
            await finalize(sessionID: resolvedID, outcome: .failed, engine: cloudIdentity)
            return .routed(.reasonOnly(cloudFailureReason(eventError)))
        }
        let finalText = await collector.finalText ?? ""
        await recordASRSpan(from: keyUpAt ?? liveStart ?? .zero, sessionID: resolvedID)
        let transcript = Transcript(
            text: finalText, segments: [], engine: cloudIdentity, isFinal: true,
            audioDuration: Double(totalSamples) / Double(AudioBuffer.interchangeSampleRate),
            missingSampleCount: 0)
        let surface = await routeFinal(
            transcript, target: resolvedTarget, sessionID: resolvedID, liveText: liveText)
        return .routed(surface)
    }
}

private func cloudFailureReason(_ error: Error?) -> FailsafeReason {
    if let error = error as? CloudSTTError, error == .unauthorized {
        return .cloudAuthFailed
    }
    return .cloudTranscriptionFailed
}

private actor CloudFinalBox {
    private(set) var finalText: String?
    private(set) var error: Error?

    func setFinal(_ text: String) { finalText = text }
    func setError(_ error: Error) { self.error = error }
}

/// The key-up instant the live route's wrapper stream captures when the chunk source ends.
private actor LiveKeyUpClock {
    private(set) var at: Duration?
    func set(_ instant: Duration) { at = instant }
}

/// The dictation loop's routing half: what an ended session does to the engine, the injector and
/// the holder — decided entirely above the seams, over Core-owned protocols
/// (``ASREngine``, ``TextInjector``, ``TranscriptHolder``).
///
/// The session machine is **untouched**; its ``SessionEffect/ended(_:)`` is the only hand-off
/// point (`SessionEffect.swift:53-59`), and everything this type decides is decided over
/// injected seams so a test drives it headless.
///
/// ## The decision table
///
/// | Input | What happens | Surface |
/// |---|---|---|
/// | `.cancelled` outcome | Discarded — no transcribe, no inject, no holder touch. Esc is an instruction (`PRODUCT_SPEC.md:129`) | `.idle` |
/// | `.completed`, task cancelled | Esc during TRANSCRIBING — the in-flight transcribe task is cancelled (`AppBootstrap`'s router holds the handle), a discard not a failure: never inject, never notice | `.idle` |
/// | `.completed`, empty captured buffer | Decided empty *before* transcribe: the empty-buffer policy makes `samples.isEmpty` and `text == ""` the same fact (`ASREngine.swift:28-32`), so the 20 ms press never asks the engine | `.idle` |
/// | `.completed`, `transcribe` throws | Nothing was ever produced — PRD R5's `.transcriptionFailed` notice ("Nothing was lost — you can try again") | `.reasonOnly(.transcriptionFailed)` |
/// | `.completed`, empty transcript text | An engine that calls the audio silence still must not paste `""` | `.idle` |
/// | `.completed`, delivery rung | The text reached the focused field | `.idle` |
/// | `.completed`, `.widgetFailsafe` | The ladder's handoff already holds (the journal write is part of the hand-off, `FailsafeHandoff.swift:26-34`); the holder is read exactly once and the held transcript is surfaced | `.transcriptHeld(held)` |
/// | Not an ended effect | The widget's projection reads these; the pipeline does not | `.idle` |
///
/// ## Why the pipeline reads the holder instead of holding
///
/// The failsafe hold happens inside the ladder — ``LadderInjector`` is wired with the same
/// ``TranscriptHolder`` as both its `FailsafeHandoff` and this pipeline's holder
/// (`prd.md:80-84`), and the durable write is *part of the hand-off, not after it*. By the time
/// the pipeline sees `.widgetFailsafe`, the transcript is already held; the pipeline's half of
/// the contract is to surface it. It also cannot reconstruct one: ``InjectionResult`` carries the
/// rung and the trace but **not** the reason the ladder gave up, so a pipeline that built its own
/// ``HeldTranscript`` would have to fabricate the cause — exactly the lie `FailsafeReason`'s
/// documentation exists to forbid.
///
/// The one residual this design cannot avoid: a `.widgetFailsafe` result with **nothing** held —
/// the journal refused custody, the one branch `LadderInjector` catches and reports as the
/// failsafe outcome (`LadderInjector.swift:84-88`). No transcript exists to surface, and
/// fabricating one would lie about the cause; the pipeline surfaces
/// ``PipelineSurface/reasonOnly(.exhausted)`` instead, so the failure is *visible* rather than a
/// silent idle that would pretend the transcript was delivered. It is unreachable through the
/// real injector by contract (durable-before-return), and is pinned as the table's residual row.
///
/// ## Isolation
///
/// A plain `Sendable` struct, unlike ``LadderInjector``'s `@MainActor`: every dependency is a
/// `Sendable` protocol, so the pipeline needs no isolation domain of its own and a test can drive
/// it directly. The route is `async` because every seam on it is.
///
/// ## The latency record (loop-wiring Phase 1)
///
/// The pipeline is the closed-set finalizer of the session's latency record: when the router
/// wired a ``LatencyRecorder``, a ``MonotonicClock`` and a minted ``SessionRecord/ID`` in, every
/// row of the table above finalizes its record — `aborted` for the three cancelled rows and the
/// two never-asked skips, `emptySkip` for the empty buffer, `failed` for the transcribe failure,
/// `emptySkip` for the empty text, `delivered(rung:verified:)` off the ``InjectionResult``, and
/// `failsafeHeld`/`failed` for the failsafe's two fates. The ASR span is measured around
/// ``ASREngine/transcribe(_:)`` with the *injected* clock (never a clock read of its own — the
/// ``MonotonicClock`` contract), recorded even on the throwing path; the inject span is the
/// ``InjectionResult/elapsed`` the ladder already measured; attribution is the engine that was
/// asked, nil only on the rows that never asked one. The cleanup span is recorded around the
/// wired cleanup stage with the same injected clock, on every answer — the timed-out and throwing
/// paths included; a pipeline built without a cleanup stage carries the span as `notPresent` by
/// construction (`LatencySpan.swift:27-32`).
///
/// Every one of those rows also carries the pipeline's ``SessionKind`` — the composition it was
/// built as, fixed at construction and read by no route. It is what keeps onboarding's TRY IT,
/// which runs through this same pipeline over the production ledger, separable from real work in
/// the record.
public struct DictationPipeline: Sendable {
    private let engine: any ASREngine
    private let injector: any TextInjector
    private let holder: any TranscriptHolder
    private let recorder: (any LatencyRecorder)?
    private let clock: (any MonotonicClock & Sendable)?
    private let cleanup: (any CleanupProvider)?
    private let partialSink: (any PartialTranscriptSink)?
    private let cloudOffer: (any CloudSTTSessionOffering)?
    private let onCloudFallback: (@Sendable (CloudSTTError?) -> Void)?
    private let liveText: LiveTextStreamingSession?
    private let liveTextEnabled: @Sendable () -> Bool
    private let skillInvocation: (@Sendable (String, TargetContext) -> String)?
    private let sessionKind: SessionKind

    /// - Parameters:
    ///   - engine: The prepared engine, resolved once at launch by the composition root's engine
    ///     lifecycle (``DictationEngineResolver``). Non-optional: an unprepared engine refuses
    ///     *before* the session opens the microphone — the readiness gate lives above the
    ///     machine, so a session that ends can always be transcribed.
    ///   - injector: The injection ladder — ``LadderInjector`` at ship, any ``TextInjector`` in
    ///     a test.
    ///   - holder: The custody seam the ladder's handoff writes and this pipeline reads — the
    ///     ``JournalTranscriptHolder`` at ship.
    ///   - recorder: The latency ledger's seam; `nil` (the default) keeps the pipeline exactly
    ///     as it was before the loop-wiring phase — no span is measured, nothing is recorded.
    ///   - clock: The injected clock the ASR span is measured with; `nil` (the default) with
    ///     the same effect. `Sendable` because the pipeline is a `Sendable` struct and
    ///     ``MonotonicClock`` itself carries no `Sendable` requirement.
    ///   - cleanup: The optional cleanup stage between transcribe and inject; `nil` (the
    ///     default) keeps the pipeline exactly as it was — the raw text is injected, and no
    ///     cleanup span is recorded.
    ///   - partialSink: The widget-only destination for streaming partial transcripts; `nil`
    ///     (the default) keeps the pipeline exactly as it was — no partial is ever presented,
    ///     and ``routeStreaming(chunks:target:sessionID:)``'s final still routes through the
    ///     same decision table.
    ///   - liveText: The session that streams provisional text into the focused field while the
    ///     user speaks and reconciles it with the final cleaned text; `nil` keeps partials
    ///     display-only.
    ///   - liveTextEnabled: Read per partial so the Speech-tab Live words toggle switching off
    ///     mid-session stops streaming and clears what was shown.
    ///   - skillInvocation: Optional local rewrite applied to the final cleaned text (after
    ///     cleanup, before live-text reconciliation or the injection ladder). Returns the text
    ///     unchanged when no harness skill mention matched; `nil` leaves the pipeline byte-
    ///     identical to before.
    ///   - sessionKind: Which composition this pipeline is — ``SessionKind/dictation`` for the
    ///     shipping ladder, ``SessionKind/onboarding`` for the TRY IT sink. Required and not
    ///     defaulted: it is fixed at construction exactly like `recorder` and `clock`, the
    ///     composition root already knows the answer where it chooses the injector, and a
    ///     default would let a new composition record onboarding sessions as real work by
    ///     saying nothing. It changes no route — only what the record says it was.
    public init(
        engine: any ASREngine,
        injector: any TextInjector,
        holder: any TranscriptHolder,
        recorder: (any LatencyRecorder)? = nil,
        clock: (any MonotonicClock & Sendable)? = nil,
        cleanup: (any CleanupProvider)? = nil,
        partialSink: (any PartialTranscriptSink)? = nil,
        cloudOffer: (any CloudSTTSessionOffering)? = nil,
        onCloudFallback: (@Sendable (CloudSTTError?) -> Void)? = nil,
        liveText: LiveTextStreamingSession? = nil,
        liveTextEnabled: @escaping @Sendable () -> Bool = { true },
        skillInvocation: (@Sendable (String, TargetContext) -> String)? = nil,
        sessionKind: SessionKind
    ) {
        self.engine = engine
        self.injector = injector
        self.holder = holder
        self.recorder = recorder
        self.clock = clock
        self.cleanup = cleanup
        self.partialSink = partialSink
        self.cloudOffer = cloudOffer
        self.onCloudFallback = onCloudFallback
        self.liveText = liveText
        self.liveTextEnabled = liveTextEnabled
        self.skillInvocation = skillInvocation
        self.sessionKind = sessionKind
    }

    /// Routes one session effect through the dictation loop and answers what the widget should
    /// present.
    ///
    /// The only value with anything to route is ``SessionEffect/ended(_:)`` — the other four are
    /// the widget projection's news, not the pipeline's. `target` is the context the root
    /// resolved at key-down (S1) and the transcript is injected into that same context at
    /// key-up (`prd.md:136-139`) — the root holds it between the two because a focus change
    /// mid-session must not retarget.
    ///
    /// - Parameters:
    ///   - effect: One effect from the machine's `deliverEffect` stream.
    ///   - target: The focused application as it was at key-down; unused on every path that
    ///     does not inject.
    ///   - sessionID: The record ``LatencyRecorder/beginSession()`` minted for this session,
    ///     `nil` (the default) when no recording is wired — a nil id makes every record call a
    ///     no-op, so a router that forgot to begin records nothing rather than crashing.
    public func route(
        _ effect: SessionEffect<AudioBuffer>, target: TargetContext,
        sessionID: SessionRecord.ID? = nil
    ) async -> PipelineSurface
    {
        switch effect {
        case .unchanged, .started, .opening, .captureUnavailable:
            // Not an ended session: the widget's projection reads these effects; the dictation
            // pipeline has nothing to route, and no session record to close — the router owns
            // the non-ended terminals (`.captureUnavailable` finalizes `failed` itself).
            return .idle
        case .ended(let outcome):
            return await route(outcome, target: target, sessionID: sessionID)
        }
    }

    /// Routes a **stream** of transcripts (C7's streaming shape) through the dictation loop and
    /// answers what the widget should present.
    ///
    /// The seam's ``ASREngine/stream(_:)`` is consumed **unconditionally**: a streaming engine
    /// yields partials (`isFinal == false`) then exactly one final transcript, and a batch
    /// engine's default implementation yields exactly one final — both shapes terminate the
    /// same way, so this route is written once and the degradation is the seam's default, not a
    /// caller branch (`ASREngine.swift:35-38`).
    ///
    /// Every partial's text is emitted to the injected ``partialSink`` (the bubble mirror) and,
    /// when direct input streaming is wired on the live route, to ``LiveTextStreamingSession``;
    /// a partial never reaches the final `TextInjector` ladder, and the guard below is what
    /// makes that true rather than assumed. The one final transcript routes
    /// through the exact decision table of the batch route's ``transcribeAndInject(_:target:sessionID:)``
    /// half — the same cancellation re-checks, the same empty-text guard, the same cleanup
    /// stage and the same failsafe routing (`routeFinal(_:target:sessionID:)`).
    ///
    /// The ASR span wraps the whole stream consumption — measured with the injected clock and
    /// recorded on *every* answer, including the throwing one — and every row of the streaming
    /// table finalizes exactly one record, exactly as the batch route's does.
    ///
    /// - Parameters:
    ///   - chunks: The captured audio as a stream of buffers; the live mic feed is the C7
    ///     capture half, scripted everywhere this route is exercised.
    ///   - target: The focused application as it was at key-down; unused on every path that
    ///     does not inject.
    ///   - sessionID: The record ``LatencyRecorder/beginSession()`` minted for this session,
    ///     `nil` (the default) when no recording is wired.
    public func routeStreaming(
        chunks: AsyncStream<AudioBuffer>, target: TargetContext,
        sessionID: SessionRecord.ID? = nil
    ) async -> PipelineSurface {
        let start = clock?.now
        var finalTranscript: Transcript?
        do {
            for try await transcript in engine.stream(chunks) {
                // A cancellation that landed while the stream was producing (Esc): a discard —
                // the stream is stopped here, the final is never captured and nothing is
                // presented after this point.
                guard !Task.isCancelled else { break }
                if transcript.isFinal {
                    finalTranscript = transcript
                    break
                }
                // Provisional by construction: `isFinal == false` is the boundary the widget
                // renders behind (`Transcript.swift:43-44`); the injector never sees it.
                partialSink?.presentPartial(transcript.text)
            }
            await recordASRSpan(from: start, sessionID: sessionID)
        } catch is CancellationError {
            // The stream observed the route's cancellation and surfaced it as the engine's own
            // CancellationError — a discard, exactly like the batch route's transcribe throwing
            // one (`DictationPipelineTests`' engine-throws-CancellationError row).
            await recordASRSpan(from: start, sessionID: sessionID)
            await finalize(sessionID: sessionID, outcome: .aborted, engine: engine.identity)
            return .idle
        } catch {
            // PRD R5: a failed stream is a reason-only notice — nothing was ever produced, so
            // nothing is held and nothing is lost.
            await recordASRSpan(from: start, sessionID: sessionID)
            await finalize(sessionID: sessionID, outcome: .failed, engine: engine.identity)
            return .reasonOnly(.transcriptionFailed)
        }

        // The seam promises exactly one final. A stream that ended without one and was not
        // cancelled is a broken engine: nothing was produced, so the failure is the whole
        // surface. A cancelled route that broke out of the loop above is a discard.
        guard let finalTranscript else {
            if Task.isCancelled {
                await finalize(sessionID: sessionID, outcome: .aborted, engine: engine.identity)
                return .idle
            }
            await finalize(sessionID: sessionID, outcome: .failed, engine: engine.identity)
            return .reasonOnly(.transcriptionFailed)
        }
        return await routeFinal(finalTranscript, target: target, sessionID: sessionID)
    }

    /// The ended-session half of the table, over the outcome's two fates.
    private func route(
        _ outcome: SessionOutcome<AudioBuffer>, target: TargetContext,
        sessionID: SessionRecord.ID?
    ) async -> PipelineSurface
    {
        switch outcome.content {
        case .cancelled:
            // The user asked to abandon the session. Nothing to hand on, by construction
            // (SessionOutcome.swift:93-101): no transcribe, no inject, no holder touch.
            await finalize(sessionID: sessionID, outcome: .aborted, engine: nil)
            return .idle
        case .completed(_, let audio, _):
            // The empty captured buffer is the empty text, decided before the engine is asked:
            // transcribing silence is a wasted latency-path call, and the empty-buffer policy
            // makes the two readings the same fact.
            if audio.samples.isEmpty {
                await finalize(sessionID: sessionID, outcome: .emptySkip, engine: nil)
                return .idle
            }
            return await transcribeAndInject(audio, target: target, sessionID: sessionID)
        }
    }

    /// Transcribe, then inject — the dictation half of the table.
    private func transcribeAndInject(
        _ audio: AudioBuffer, target: TargetContext, sessionID: SessionRecord.ID?
    ) async -> PipelineSurface
    {
        // A cancellation that landed before the engine was asked (Esc during TRANSCRIBING —
        // `PRODUCT_SPEC.md:129`): a discard, and the engine is not worth asking.
        guard !Task.isCancelled else {
            await finalize(sessionID: sessionID, outcome: .aborted, engine: nil)
            return .idle
        }

        // The ASR span wraps the whole engine call — measured with the injected clock, and
        // recorded on *every* answer, including the throwing one: the transcribe consumed the
        // time, so the failure's latency is real latency.
        let start = clock?.now
        let transcript: Transcript
        do {
            transcript = try await engine.transcribe(audio)
        } catch is CancellationError {
            // The user pressed Escape while the engine was transcribing, and the engine observed
            // the cancellation (the transcribe task is cancellable — the root cancels it through
            // the router). This is a discard, not a failure: no `.transcriptionFailed` notice,
            // nothing held, nothing injected.
            await recordASRSpan(from: start, sessionID: sessionID)
            await finalize(sessionID: sessionID, outcome: .aborted, engine: engine.identity)
            return .idle
        } catch {
            // PRD R5: a failed transcribe is a reason-only notice. Nothing was ever produced,
            // so nothing is held and nothing is lost — the notice is the whole surface.
            await recordASRSpan(from: start, sessionID: sessionID)
            await finalize(sessionID: sessionID, outcome: .failed, engine: engine.identity)
            return .reasonOnly(.transcriptionFailed)
        }
        await recordASRSpan(from: start, sessionID: sessionID)

        return await routeFinal(transcript, target: target, sessionID: sessionID)
    }

    /// Routes a produced transcript through the injection half of the decision table — the
    /// post-transcribe rows both routes share.
    ///
    /// The batch route calls this after ``transcribeAndInject(_:target:sessionID:)`` measured
    /// its ASR span; the streaming route calls it after ``routeStreaming(chunks:target:sessionID:)``
    /// consumed the stream (and captured the one final transcript out of it). What follows is
    /// the same for both: a cancellation that landed after the ASR answered is a discard
    /// (`PRODUCT_SPEC.md:129` — a cancelled transcription must never inject), the engine's own
    /// empty answer is never pasted and never held, the cleanup stage (when wired) degrades but
    /// never blocks or loses, and the delivery rungs and the failsafe surface are decided here,
    /// exactly once per transcript.
    private func routeFinal(
        _ transcript: Transcript, target: TargetContext, sessionID: SessionRecord.ID?,
        liveText: LiveTextStreamingSession? = nil
    ) async -> PipelineSurface
    {
        // A cancellation that landed *after* the transcript was produced: the engine finished,
        // but the user's Escape was earlier than the injection decision. **A cancelled
        // transcription must never inject** (`PRODUCT_SPEC.md:129`).
        guard !Task.isCancelled else {
            await liveText?.clear()
            await finalize(sessionID: sessionID, outcome: .aborted, engine: transcript.engine)
            return .idle
        }

        // The engine's own answer can be empty even for non-empty audio; whatever it called
        // silence, `""` must not be pasted and no failsafe may hold it.
        guard !transcript.text.isEmpty else {
            await liveText?.clear()
            await finalize(sessionID: sessionID, outcome: .emptySkip, engine: transcript.engine)
            return .idle
        }

        // The cleanup stage, between the empty-text guard and the injector: optional, and able to
        // degrade but never to block or lose (I5, `ARCHITECTURE.md:19`). The nil path is the old
        // two statements, byte for byte; the re-check below exists only on the cleanup path.
        let cleanedText: String
        if let cleanup {
            cleanedText = await cleanIfWired(
                cleanup, transcript: transcript, target: target, sessionID: sessionID)
            // A cancellation that landed during cleanup: the cleaned text is discarded, nothing is
            // injected (`PRODUCT_SPEC.md:129`) — the post-transcribe guard's shape (`:228-231`).
            guard !Task.isCancelled else {
                await liveText?.clear()
                await finalize(sessionID: sessionID, outcome: .aborted, engine: transcript.engine)
                return .idle
            }
        } else {
            cleanedText = transcript.text
        }

        // Spoken skill invocation in a local LLM harness (`harness-skill-invocation`): optional,
        // synchronous and fail-open — the closure returns the text unchanged when nothing matched.
        let textToInject = skillInvocation?(cleanedText, target) ?? cleanedText

        // Direct input streaming: when provisional text was streamed into the field, replace it
        // with the final cleaned text through the same streamer instead of injecting again.
        if let liveText {
            let commitStart = clock?.now
            if await liveText.commit(textToInject, in: target) {
                let elapsed: Duration
                if let commitStart, let clock {
                    elapsed = clock.now - commitStart
                } else {
                    elapsed = .zero
                }
                let result = InjectionResult(
                    rung: .keystrokeSynthesis, attempted: [.keystrokeSynthesis], verified: false,
                    elapsed: elapsed)
                await recordInjectSpan(from: result, sessionID: sessionID)
                await finalize(
                    sessionID: sessionID,
                    outcome: .delivered(rung: .keystrokeSynthesis, verified: false),
                    engine: transcript.engine)
                return .idle
            }
            await liveText.clear()
        }

        let result = await injector.inject(textToInject, into: target)
        await recordInjectSpan(from: result, sessionID: sessionID)
        switch result.rung {
        case .widgetFailsafe:
            // The ladder's handoff already holds — the durable write was part of the hand-off
            // itself (FailsafeHandoff.swift:26-34). Surface what it held, reading the holder
            // exactly once; the residual (nothing held — the journal refused custody) surfaces
            // the exhaustion reason rather than pretending the text is somewhere it is not.
            guard let held = await holder.current() else {
                await finalize(sessionID: sessionID, outcome: .lost, engine: transcript.engine)
                return .reasonOnly(.exhausted)
            }
            await finalize(sessionID: sessionID, outcome: .failsafeHeld, engine: transcript.engine)
            return .transcriptHeld(held)
        case .accessibility, .clipboardPaste, .keystrokeSynthesis:
            // Delivered. A successful outcome under I1 — nothing for the widget to present.
            await finalize(
                sessionID: sessionID,
                outcome: .delivered(rung: result.rung, verified: result.verified),
                engine: transcript.engine)
            return .idle
        }
    }

    /// Runs the wired cleanup stage under the caller-enforced budget and returns the text to
    /// inject.
    ///
    /// The budget race lives here, not in the provider: the provider and a deadline-watcher race
    /// in one `withThrowingTaskGroup`. The watcher reads only the injected clock
    /// (`clock.now - start`) and suspends with `Task.yield()` — deliberately not `Task.sleep`,
    /// because the injected clock is the pipeline's only time source: a hand-moved test clock
    /// must be able to fire the deadline instantly. When the deadline passes, the watcher throws
    /// the private expiry marker, the group's scope exit cancels the still-running provider child
    /// and awaits it, and the throw escapes `try?` as `nil` → raw proceeds. Any provider throw —
    /// the expiry, a failure, or a `CancellationError` from the route task being cancelled
    /// (Esc) — lands in the same `nil`; the caller's post-cleanup re-check turns the cancellation
    /// case into the `.aborted` discard.
    ///
    /// The provider is handed ``CleanupContext/budget`` as information only — the deadline lives
    /// here (`ARCHITECTURE.md:509`: enforced by the caller, never the provider). `dictionary` is
    /// the empty array at C5: the pipeline cannot know the rules, the provider owns its dictionary,
    /// and the field stays the advisory channel for future providers — declared, not read, exactly
    /// like ``SessionMode``. Without a clock there is no measurement and no race: a direct call,
    /// raw on throw (the recorder/clock no-op doctrine extended to cleanup).
    private func cleanIfWired(
        _ provider: any CleanupProvider, transcript: Transcript, target: TargetContext,
        sessionID: SessionRecord.ID?
    ) async -> String {
        let start = clock?.now
        let cleaned: String?
        if let clock, let start {
            // `start` is unwrapped here so the group's closures capture a non-optional `Duration`
            // (`clock.now - start` must typecheck) — the `let start` binding is the measured
            // start, and the unwrap is the seam's "no measurement, no race".
            // `budget` is read once, up front, and is the same value both the race and the
            // context carry: the provider's declared deadline, enforced here (caller-enforced,
            // `ARCHITECTURE.md:515`) and handed back as information only.
            let budget = provider.budget
            cleaned = try? await withThrowingTaskGroup(of: String.self) { group in
                group.addTask {
                    try await provider.clean(transcript, context: CleanupContext(
                        target: target, mode: .dictation, dictionary: [],
                        budget: budget))
                }
                group.addTask {
                    // `!Task.isCancelled` is what makes the watcher a cooperative group member:
                    // when the provider wins first (or the route task is cancelled), the group
                    // cancels the remaining children at scope exit and awaits them — a watcher
                    // that only exits on the deadline would spin on `Task.yield()` forever, and
                    // the scope exit would never complete.
                    while (clock.now - start) < budget, !Task.isCancelled {
                        await Task.yield()
                    }
                    throw CleanupBudgetExpired()
                }
                for try await text in group {
                    // The provider won the race. `cancelAll` is explicit, not implied: the
                    // scope's exit-await does not reliably cancel a remaining child that is
                    // spinning in `Task.yield()` when the closure returns a value — without
                    // this, the watcher keeps spinning and the exit never completes (the
                    // plan's "the watcher is cancelled" is a call, not a promise).
                    group.cancelAll()
                    return text
                }
                throw CleanupBudgetExpired()
            }
        } else {
            cleaned = try? await provider.clean(transcript, context: CleanupContext(
                target: target, mode: .dictation, dictionary: [],
                budget: provider.budget))
        }
        await recordCleanupSpan(from: start, sessionID: sessionID)
        // Never-empty: a clean result that is empty or whitespace-only falls back to the raw text.
        // The empty-text guard ran before cleanup, so this is cleanup's own guard — cleanup never
        // injects `""` (stdlib `Character.isWhitespace`, never Foundation).
        guard let cleaned, !cleaned.isEmpty, !cleaned.allSatisfy(\.isWhitespace) else {
            return transcript.text
        }
        return cleaned
    }

    /// Records the cleanup span the caller measured around ``CleanupProvider/clean(_:context:)``.
    ///
    /// A mirror of ``recordASRSpan(from:sessionID:)`` — the same no-op doctrine on absent wiring,
    /// and recorded on **every** answer of the cleanup stage, the timed-out and throwing paths
    /// included: the clean consumed the time, so the degrade's latency is real latency (the
    /// ASR-span precedent). The span's name and the ledger's rendering already exist
    /// (`LatencySpan.swift:27-29`); `cleanupNotPresent()` stays for the nil-cleanup pipeline's
    /// untouched records.
    private func recordCleanupSpan(from start: Duration?, sessionID: SessionRecord.ID?) async {
        guard let sessionID, let recorder, let start, let clock else { return }
        let elapsed = clock.now - start
        _ = await recorder.recordSpan(
            LatencySpan.recorded(name: .cleanup, elapsed: elapsed), for: sessionID)
    }

    /// Records the ASR span the caller measured around ``ASREngine/transcribe(_:)``. A no-op on
    /// every absent wiring: no session id, no recorder or no clock (the measurement itself came
    /// from the clock, so without it there is nothing to record).
    private func recordASRSpan(from start: Duration?, sessionID: SessionRecord.ID?) async {
        guard let sessionID, let recorder, let start, let clock else { return }
        let elapsed = clock.now - start
        _ = await recorder.recordSpan(
            LatencySpan.recorded(name: .asr, elapsed: elapsed), for: sessionID)
    }

    /// Records the inject span from the ladder's own measurement — already-measured deltas only,
    /// the ``LatencyLedger`` contract (spec "Isolation decisions", A7).
    private func recordInjectSpan(from result: InjectionResult, sessionID: SessionRecord.ID?) async {
        guard let sessionID, let recorder else { return }
        _ = await recorder.recordSpan(
            LatencySpan.recorded(name: .inject, elapsed: result.elapsed), for: sessionID)
    }

    /// Closes the session's record with the class from the pipeline's own table, and with the
    /// kind this pipeline was composed as. A no-op when nothing was begun (no session id) or no
    /// recorder is wired.
    ///
    /// Every row of the table finalizes through here, so the kind reaches every record without a
    /// single route being able to disagree about it — the same reason the class labels are
    /// decided in one place.
    private func finalize(
        sessionID: SessionRecord.ID?, outcome: SessionOutcomeClass, engine: EngineIdentity?
    ) async {
        guard let sessionID, let recorder else { return }
        _ = await recorder.finalize(
            id: sessionID, outcome: outcome, engine: engine, kind: sessionKind)
    }
}

/// The deadline-watcher's own expiry marker, fileprivate to the pipeline file: the degrade never
/// leaks the race's mechanism past `try?` — the caller sees `nil`, and `CancellationError` from
/// an Esc stays distinguishable at the post-cleanup re-check.
private struct CleanupBudgetExpired: Error {}
