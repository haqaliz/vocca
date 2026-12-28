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

import Foundation
import VoccaCore
import XCTest

/// A manual monotonic clock for deterministic live-route timing assertions.
private final class ManualClock: MonotonicClock, @unchecked Sendable {
    private let lock = NSLock()
    private var current: Duration = .zero

    var now: Duration {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(_ by: Duration) {
        lock.lock()
        current += by
        lock.unlock()
    }
}

/// A live streaming test engine: emits a partial per chunk as chunks arrive, then one final after
/// the chunk stream closes (running an optional hook between key-up and the final so the ASR
/// span's post-key-up start is assertable).
private actor LiveTestEngine: ASREngine {
    let identity = EngineIdentity(
        id: "live-test-engine", displayName: "Live test engine", isLocal: true)
    nonisolated let supportsStreaming = true
    private let beforeFinal: (@Sendable () async -> Void)?
    private let finalText: String?

    init(beforeFinal: (@Sendable () async -> Void)? = nil, finalText: String? = nil) {
        self.beforeFinal = beforeFinal
        self.finalText = finalText
    }

    func prepare() async throws {}

    func transcribe(_ buffer: AudioBuffer) async throws -> Transcript {
        Transcript(
            text: finalText ?? Self.text(for: buffer.samples), segments: [], engine: identity,
            isFinal: true, audioDuration: buffer.audioDuration)
    }

    nonisolated func stream(
        _ chunks: AsyncStream<AudioBuffer>
    ) -> AsyncThrowingStream<Transcript, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { await self.run(chunks, continuation: continuation) }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func run(
        _ chunks: AsyncStream<AudioBuffer>,
        continuation: AsyncThrowingStream<Transcript, Error>.Continuation
    ) async {
        var samples: [Float] = []
        for await chunk in chunks {
            guard !Task.isCancelled else {
                continuation.finish(throwing: CancellationError())
                return
            }
            samples.append(contentsOf: chunk.samples)
            continuation.yield(Transcript(
                text: "partial \(samples.count)", segments: [], engine: identity,
                isFinal: false, audioDuration: 0))
        }
        if let beforeFinal {
            await beforeFinal()
        }
        guard !Task.isCancelled else {
            continuation.finish(throwing: CancellationError())
            return
        }
        let text = finalText ?? Self.text(for: samples)
        continuation.yield(Transcript(
            text: text, segments: [], engine: identity, isFinal: true,
            audioDuration: Double(samples.count) / 16_000))
        continuation.finish()
    }

    private static func text(for samples: [Float]) -> String {
        samples.map { String(Int($0)) }.joined(separator: " ")
    }
}

private struct LiveRouteInjection: Equatable {
    let text: String
    let target: TargetContext
}

private actor LiveRouteInjector: TextInjector {
    private(set) var calls: [LiveRouteInjection] = []
    private let result: InjectionResult

    init(result: InjectionResult) {
        self.result = result
    }

    func inject(_ text: String, into target: TargetContext) async -> InjectionResult {
        calls.append(LiveRouteInjection(text: text, target: target))
        return result
    }
}

private final class LiveRouteSink: PartialTranscriptSink, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var partials: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func presentPartial(_ partial: String) {
        lock.lock()
        recorded.append(partial)
        lock.unlock()
    }
}

private actor EmptyHolder: TranscriptHolder {
    func hold(_ transcript: HeldTranscript) async throws {}
    func current() async -> HeldTranscript? { nil }
    func release() async {}
}

/// `live-partials` M2: `DictationPipeline.routeLive` consumes the chunk stream while recording,
/// emits partials to the sink as they arrive, routes the final once, measures the ASR span from
/// key-up (never from recording start), and leaves cancellation to the router's terminal rules.
final class LiveStreamPipelineTests: XCTestCase {

    private func target() -> TargetContext {
        TargetContext(bundleID: "com.example.Notes", windowTitle: "The Draft", isSecureInput: false)
    }

    private func deliveredResult() -> InjectionResult {
        InjectionResult(
            rung: .clipboardPaste, attempted: [.clipboardPaste], verified: false, elapsed: .zero)
    }

    private func waitUntil(_ condition: @escaping @Sendable () async -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(1))
        }
        XCTFail("condition did not hold within 2 seconds")
    }

    private func buffer(_ samples: [Float]) -> AudioBuffer {
        AudioBuffer(samples: samples, sampleRate: 16_000)
    }

    func testLiveRouteEmitsPartialsDuringRecordingAndMeasuresASRFromKeyUp() async throws {
        let clock = ManualClock()
        let ledger = LatencyLedger()
        let injector = LiveRouteInjector(result: deliveredResult())
        let sink = LiveRouteSink()
        let engine = LiveTestEngine(beforeFinal: { clock.advance(.milliseconds(40)) })
        let pipeline = DictationPipeline(
            engine: engine, injector: injector, holder: EmptyHolder(),
            recorder: ledger, clock: clock, partialSink: sink, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let target = target()

        var source: AsyncStream<AudioBuffer>.Continuation!
        let chunks = AsyncStream<AudioBuffer> { source = $0 }
        let route = Task {
            await pipeline.routeLive(
                chunks: chunks, target: { target }, sessionID: { sessionID })
        }

        source.yield(buffer([1, 2, 3]))
        await waitUntil { sink.partials == ["partial 3"] }
        let callsBeforeFinal = await injector.calls
        XCTAssertEqual(callsBeforeFinal, [], "partials are display-only — never injected")

        // The user keeps talking: recording time advances before key-up.
        clock.advance(.seconds(5))
        source.finish()
        let outcome = await route.value

        XCTAssertEqual(outcome, .routed(.idle))
        let calls = await injector.calls
        XCTAssertEqual(calls.map(\.text), ["1 2 3"])
        XCTAssertEqual(calls.map(\.target), [target])
        XCTAssertEqual(sink.partials, ["partial 3"])

        let records = await ledger.snapshot()
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.outcome, .delivered(rung: .clipboardPaste, verified: false))
        XCTAssertEqual(record.engine, engine.identity)
        let asr = try XCTUnwrap(record.spans.first { $0.name == .asr })
        XCTAssertEqual(
            asr.elapsed, .milliseconds(40),
            "the ASR span starts at key-up — the 5 s of recording time is pre-key-up display work")
    }

    func testCancelledLiveRouteTouchesNothingAndReturnsCancelled() async throws {
        let clock = ManualClock()
        let ledger = LatencyLedger()
        let injector = LiveRouteInjector(result: deliveredResult())
        let sink = LiveRouteSink()
        let engine = LiveTestEngine()
        let pipeline = DictationPipeline(
            engine: engine, injector: injector, holder: EmptyHolder(),
            recorder: ledger, clock: clock, partialSink: sink, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let target = target()

        var source: AsyncStream<AudioBuffer>.Continuation!
        let chunks = AsyncStream<AudioBuffer> { source = $0 }
        let route = Task {
            await pipeline.routeLive(
                chunks: chunks, target: { target }, sessionID: { sessionID })
        }
        source.yield(buffer([1, 2, 3]))
        await waitUntil { sink.partials == ["partial 3"] }

        route.cancel()
        source.finish()
        let outcome = await route.value

        XCTAssertEqual(outcome, .cancelled(engine: engine.identity))
        let calls = await injector.calls
        XCTAssertEqual(calls, [], "a cancelled live route never injects")
        let records = await ledger.snapshot()
        XCTAssertTrue(records.isEmpty, "the router owns the cancelled terminal's record semantics")
    }

    func testBatchEngineThroughLiveRouteYieldsNoPartialsAndOneFinal() async throws {
        let ledger = LatencyLedger()
        let injector = LiveRouteInjector(result: deliveredResult())
        let sink = LiveRouteSink()
        let pipeline = DictationPipeline(
            engine: StubEngine.parakeet(), injector: injector, holder: EmptyHolder(),
            recorder: ledger, partialSink: sink, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let target = target()

        let chunks = AsyncStream<AudioBuffer> { continuation in
            continuation.yield(buffer([1, 2, 3]))
            continuation.finish()
        }
        let outcome = await pipeline.routeLive(
            chunks: chunks, target: { target }, sessionID: { sessionID })

        XCTAssertEqual(outcome, .routed(.idle))
        XCTAssertEqual(sink.partials, [], "the batch default emits one final and no partials")
        let calls = await injector.calls
        XCTAssertEqual(calls.map(\.text), ["1 2 3"])
    }

    func testLiveRouteWithoutFinalSurfacesTranscriptionFailed() async throws {
        let ledger = LatencyLedger()
        let injector = LiveRouteInjector(result: deliveredResult())
        let sink = LiveRouteSink()
        let engine = LiveTestEngine()
        let pipeline = DictationPipeline(
            engine: StubEngine.parakeet(), injector: injector, holder: EmptyHolder(),
            recorder: ledger, partialSink: sink, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let target = target()

        // An engine whose stream ends without a final violates the seam; routeLive surfaces the
        // reason-only failure and never injects.
        let broken = BrokenStreamEngine()
        let brokenPipeline = DictationPipeline(
            engine: broken, injector: injector, holder: EmptyHolder(),
            recorder: ledger, partialSink: sink, sessionKind: .dictation)
        let chunks = AsyncStream<AudioBuffer> { continuation in
            continuation.yield(buffer([1, 2, 3]))
            continuation.finish()
        }
        let outcome = await brokenPipeline.routeLive(
            chunks: chunks, target: { target }, sessionID: { sessionID })

        XCTAssertEqual(outcome, .routed(.reasonOnly(.transcriptionFailed)))
        let calls = await injector.calls
        XCTAssertEqual(calls, [])
        let records = await ledger.snapshot()
        XCTAssertEqual(records.first?.outcome, .failed)
        XCTAssertEqual(records.first?.engine, broken.identity)
        _ = engine
        _ = pipeline
    }
    // MARK: - Direct input streaming (`live-partials` follow-up)

    func testLiveRouteStreamsPartialsIntoTheFocusedFieldAndCommitsTheFinalThere() async throws {
        let ledger = LatencyLedger()
        let injector = LiveRouteInjector(result: deliveredResult())
        let sink = LiveRouteSink()
        let output = RecordingLiveTextOutput()
        let liveText = LiveTextStreamingSession(output: output)
        let engine = LiveTestEngine(finalText: "hello world")
        let pipeline = DictationPipeline(
            engine: engine, injector: injector, holder: EmptyHolder(),
            recorder: ledger, partialSink: sink, liveText: liveText, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let target = target()
        var field = ""

        var source: AsyncStream<AudioBuffer>.Continuation!
        let chunks = AsyncStream<AudioBuffer> { source = $0 }
        let route = Task {
            await pipeline.routeLive(
                chunks: chunks, target: { target }, sessionID: { sessionID })
        }
        source.yield(buffer([1, 2, 3]))
        let partialDeadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < partialDeadline {
            let edits = await output.edits
            if !edits.isEmpty { break }
            try? await Task.sleep(for: .milliseconds(1))
        }
        var firstEditCount = 0
        for edit in await output.edits {
            edit.applying(to: &field)
            firstEditCount += 1
        }
        XCTAssertEqual(field, "partial 3", "the provisional words are in the focused field while recording")

        source.yield(buffer([4, 5, 6]))
        source.finish()
        let outcome = await route.value

        XCTAssertEqual(outcome, .routed(.idle))
        let edits = await output.edits
        for edit in edits.dropFirst(firstEditCount) { edit.applying(to: &field) }
        XCTAssertEqual(field, "hello world", "the final replaced the provisional text in place")
        XCTAssertTrue(edits.allSatisfy { $0.target == target })
        let calls = await injector.calls
        XCTAssertEqual(calls, [], "the ladder is not called again after direct streaming")
        XCTAssertEqual(sink.partials, ["partial 3", "partial 6"])
        let records = await ledger.snapshot()
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(
            record.outcome, .delivered(rung: .keystrokeSynthesis, verified: false))
        XCTAssertEqual(record.engine, engine.identity)
    }

    func testCancellingLiveRouteClearsProvisionalTextFromTheField() async throws {
        let ledger = LatencyLedger()
        let injector = LiveRouteInjector(result: deliveredResult())
        let sink = LiveRouteSink()
        let output = RecordingLiveTextOutput()
        let liveText = LiveTextStreamingSession(output: output)
        let pipeline = DictationPipeline(
            engine: LiveTestEngine(), injector: injector, holder: EmptyHolder(),
            recorder: ledger, partialSink: sink, liveText: liveText, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let target = target()
        var field = ""

        var source: AsyncStream<AudioBuffer>.Continuation!
        let chunks = AsyncStream<AudioBuffer> { source = $0 }
        let route = Task {
            await pipeline.routeLive(
                chunks: chunks, target: { target }, sessionID: { sessionID })
        }
        source.yield(buffer([1, 2, 3]))
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < deadline {
            if !(await output.edits).isEmpty { break }
            try? await Task.sleep(for: .milliseconds(1))
        }
        route.cancel()
        source.finish()
        let outcome = await route.value

        XCTAssertEqual(outcome, .cancelled(engine: EngineIdentity(
            id: "live-test-engine", displayName: "Live test engine", isLocal: true)))
        let edits = await output.edits
        for edit in edits { edit.applying(to: &field) }
        XCTAssertEqual(field, "", "cancel removes the provisional words from the input")
        let cancelledCalls = await injector.calls
        XCTAssertEqual(cancelledCalls, [])
    }

    func testLiveTextGateOffStopsStreamingAndClearsTheShownText() async throws {
        let ledger = LatencyLedger()
        let injector = LiveRouteInjector(result: deliveredResult())
        let sink = LiveRouteSink()
        let output = RecordingLiveTextOutput()
        let liveText = LiveTextStreamingSession(output: output)
        let gate = LiveTextGateFlag(true)
        let pipeline = DictationPipeline(
            engine: LiveTestEngine(finalText: "hello world"), injector: injector,
            holder: EmptyHolder(), recorder: ledger, partialSink: sink, liveText: liveText,
            liveTextEnabled: { gate.isEnabled }, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let target = target()
        var field = ""

        var source: AsyncStream<AudioBuffer>.Continuation!
        let chunks = AsyncStream<AudioBuffer> { source = $0 }
        let route = Task {
            await pipeline.routeLive(
                chunks: chunks, target: { target }, sessionID: { sessionID })
        }
        source.yield(buffer([1, 2, 3]))
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < deadline {
            if !(await output.edits).isEmpty { break }
            try? await Task.sleep(for: .milliseconds(1))
        }
        gate.set(false)
        source.yield(buffer([4, 5, 6]))
        source.finish()
        let outcome = await route.value

        XCTAssertEqual(outcome, .routed(.idle))
        let edits = await output.edits
        for edit in edits { edit.applying(to: &field) }
        XCTAssertEqual(field, "", "turning live words off cleared the provisional field text")
        XCTAssertEqual(
            edits.map(\.insertion), ["partial 3", ""],
            "turning live words off clears the field; the final then uses the normal ladder")
        let calls = await injector.calls
        XCTAssertEqual(calls.map(\.text), ["hello world"])
    }

    // MARK: - Harness skill invocation (`harness-skill-invocation`)

    func testLiveRouteReconcilesPartialsWithTheSkillRewrittenFinal() async throws {
        let ledger = LatencyLedger()
        let injector = LiveRouteInjector(result: deliveredResult())
        let sink = LiveRouteSink()
        let output = RecordingLiveTextOutput()
        let liveText = LiveTextStreamingSession(output: output)
        let engine = LiveTestEngine(finalText: "use the vocca report skill bug 12")
        let pipeline = DictationPipeline(
            engine: engine, injector: injector, holder: EmptyHolder(), recorder: ledger,
            partialSink: sink, liveText: liveText,
            skillInvocation: { text, _ in
                text == "use the vocca report skill bug 12" ? "/vocca-report bug 12" : text
            },
            sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let target = target()
        var field = ""

        var source: AsyncStream<AudioBuffer>.Continuation!
        let chunks = AsyncStream<AudioBuffer> { source = $0 }
        let route = Task {
            await pipeline.routeLive(
                chunks: chunks, target: { target }, sessionID: { sessionID })
        }
        source.yield(buffer([1, 2, 3]))
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < deadline {
            if !(await output.edits).isEmpty { break }
            try? await Task.sleep(for: .milliseconds(1))
        }
        source.finish()
        let outcome = await route.value

        XCTAssertEqual(outcome, .routed(.idle))
        let edits = await output.edits
        for edit in edits { edit.applying(to: &field) }
        XCTAssertEqual(field, "/vocca-report bug 12")
        let calls = await injector.calls
        XCTAssertEqual(calls, [], "the rewritten final reconciles through live text, not the ladder")
    }
}

/// A broken engine: ends its stream cleanly with no final.
private actor BrokenStreamEngine: ASREngine {
    let identity = EngineIdentity(
        id: "broken-stream-engine", displayName: "Broken stream engine", isLocal: true)
    nonisolated let supportsStreaming = true

    func prepare() async throws {}
    func transcribe(_ buffer: AudioBuffer) async throws -> Transcript {
        Transcript(
            text: "", segments: [], engine: identity, isFinal: true,
            audioDuration: buffer.audioDuration)
    }

    nonisolated func stream(
        _ chunks: AsyncStream<AudioBuffer>
    ) -> AsyncThrowingStream<Transcript, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                for await _ in chunks {}
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }
}

private final class LiveTextGateFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled: Bool
    init(_ enabled: Bool) { self.enabled = enabled }
    var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return enabled
    }
    func set(_ enabled: Bool) {
        lock.lock()
        self.enabled = enabled
        lock.unlock()
    }
}

