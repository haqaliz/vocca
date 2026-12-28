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

/// Scripted cloud session: optional start/send failures, a partial per sent chunk, a final on
/// finish, and cancel accounting. No network.
actor ScriptedCloudSession: CloudSTTSession {
    nonisolated let events: AsyncThrowingStream<CloudSTTTranscriptEvent, Error>
    private let continuation: AsyncThrowingStream<CloudSTTTranscriptEvent, Error>.Continuation
    private let finalText: String
    private let startError: Error?
    private let sendError: Error?
    private let finishError: Error?
    private(set) var started = false
    private(set) var sentCount = 0
    private(set) var sentSamples = 0
    private(set) var finished = false
    private(set) var cancelled = false

    init(
        finalText: String,
        startError: Error? = nil,
        sendError: Error? = nil,
        finishError: Error? = nil
    ) {
        self.finalText = finalText
        self.startError = startError
        self.sendError = sendError
        self.finishError = finishError
        (self.events, self.continuation) = AsyncThrowingStream.makeStream()
    }

    func start() async throws {
        if let startError { throw startError }
        started = true
    }

    func send(_ audio: AudioBuffer) async throws {
        if let sendError { throw sendError }
        sentCount += 1
        sentSamples += audio.samples.count
        continuation.yield(
            CloudSTTTranscriptEvent(text: "partial \(sentSamples)", isFinal: false))
    }

    func finish() async throws {
        if let finishError { throw finishError }
        finished = true
        continuation.yield(CloudSTTTranscriptEvent(text: finalText, isFinal: true))
        continuation.finish()
    }

    func cancel() async {
        cancelled = true
        continuation.finish()
    }
}

struct ScriptedCloudProvider: CloudSTTProvider {
    let id: CloudSTTProviderID = .deepgram
    let session: ScriptedCloudSession
    func makeSession(credential: String) -> any CloudSTTSession { session }
}

actor ScriptedOffer: CloudSTTSessionOffering {
    let offer: CloudSTTSessionOffer?
    init(_ offer: CloudSTTSessionOffer? = nil) { self.offer = offer }
    func currentOffer() async -> CloudSTTSessionOffer? { offer }
}

private actor CloudRecordingInjector: TextInjector {
    private(set) var texts: [String] = []
    func inject(_ text: String, into target: TargetContext) async -> InjectionResult {
        texts.append(text)
        return InjectionResult(
            rung: .clipboardPaste, attempted: [.clipboardPaste], verified: false, elapsed: .zero)
    }
}

private final class CloudRecordingSink: PartialTranscriptSink, @unchecked Sendable {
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

private actor CloudEmptyHolder: TranscriptHolder {
    func hold(_ transcript: HeldTranscript) async throws {}
    func current() async -> HeldTranscript? { nil }
    func release() async {}
}

private actor FallbackFlag {
    private(set) var count = 0
    private(set) var error: CloudSTTError?
    func bump(_ error: CloudSTTError?) {
        count += 1
        self.error = error
    }
}

final class CloudDictationWiringTests: XCTestCase {

    private func target() -> TargetContext {
        TargetContext(bundleID: "com.example.Notes", windowTitle: "Draft", isSecureInput: false)
    }

    private func chunks(_ sizes: [Int]) -> AsyncStream<AudioBuffer> {
        AsyncStream { continuation in
            for size in sizes {
                continuation.yield(
                    AudioBuffer(
                        samples: Array(repeating: 0.1, count: size), sampleRate: 16_000))
            }
            continuation.finish()
        }
    }

    func testCloudSessionStreamsPartialsAndRoutesFinalWithNonLocalAttribution() async throws {
        let session = ScriptedCloudSession(finalText: "cloud final")
        let offer = CloudSTTSessionOffer(
            providerID: .deepgram, provider: ScriptedCloudProvider(session: session),
            credential: "dg-key")
        let offerBox = ScriptedOffer(offer)
        let injector = CloudRecordingInjector()
        let sink = CloudRecordingSink()
        let ledger = LatencyLedger()
        let engine = StubEngine.parakeet()
        let pipeline = DictationPipeline(
            engine: engine, injector: injector, holder: CloudEmptyHolder(),
            recorder: ledger, partialSink: sink,
            cloudOffer: offerBox, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let cappedTarget = target()

        let outcome = await pipeline.routeLive(
            chunks: chunks([3, 4]), target: { cappedTarget }, sessionID: { sessionID })

        XCTAssertEqual(outcome, .routed(.idle))
        XCTAssertEqual(sink.partials, ["partial 3", "partial 7"])
        let texts = await injector.texts
        XCTAssertEqual(texts, ["cloud final"])
        let records = await ledger.snapshot()
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(record.outcome, .delivered(rung: .clipboardPaste, verified: false))
        XCTAssertEqual(record.engine, offer.engineIdentity)
        XCTAssertEqual(record.engine?.isLocal, false)
        XCTAssertEqual(record.engine?.id, "cloud.deepgram-nova-3")
        let finished = await session.finished
        XCTAssertTrue(finished)
        let sent = await session.sentCount
        XCTAssertEqual(sent, 2)
    }

    func testCloudStartFailureBeforeAudioFallsBackToLocalEngine() async throws {
        let session = ScriptedCloudSession(
            finalText: "unused", startError: CloudSTTError.unauthorized)
        let offer = CloudSTTSessionOffer(
            providerID: .deepgram, provider: ScriptedCloudProvider(session: session),
            credential: "bad-key")
        let offerBox = ScriptedOffer(offer)
        let injector = CloudRecordingInjector()
        let ledger = LatencyLedger()
        let engine = StubEngine.parakeet()
        let fallback = FallbackFlag()
        let pipeline = DictationPipeline(
            engine: engine, injector: injector, holder: CloudEmptyHolder(),
            recorder: ledger, cloudOffer: offerBox,
            onCloudFallback: { error in Task { await fallback.bump(error) } },
            sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let cappedTarget = target()

        let localChunks = AsyncStream<AudioBuffer> { continuation in
            continuation.yield(AudioBuffer(samples: [1, 2, 3], sampleRate: 16_000))
            continuation.finish()
        }
        let outcome = await pipeline.routeLive(
            chunks: localChunks, target: { cappedTarget }, sessionID: { sessionID })

        XCTAssertEqual(outcome, .routed(.idle))
        let texts = await injector.texts
        XCTAssertEqual(texts, ["1 2 3"], "the local engine ran the same session")
        let records = await ledger.snapshot()
        XCTAssertEqual(records.first?.engine, engine.identity, "attributed to the local engine")
        let sent = await session.sentCount
        XCTAssertEqual(sent, 0, "no audio reached the failed cloud session")
        let bumps = await fallback.count
        XCTAssertEqual(bumps, 1)
        let fallbackError = await fallback.error
        XCTAssertEqual(
            fallbackError, .unauthorized,
            "the fallback callback carries the provider error so the root can name the key hint")
    }

    func testCloudFailureAfterAudioSentSurfacesFailureNoticeAndNeverInjects() async throws {
        let session = ScriptedCloudSession(
            finalText: "unused", sendError: CloudSTTError.network)
        let offer = CloudSTTSessionOffer(
            providerID: .assemblyAI, provider: ScriptedCloudProvider(session: session),
            credential: "aai-key")
        let offerBox = ScriptedOffer(offer)
        let injector = CloudRecordingInjector()
        let ledger = LatencyLedger()
        let pipeline = DictationPipeline(
            engine: StubEngine.parakeet(), injector: injector, holder: CloudEmptyHolder(),
            recorder: ledger, cloudOffer: offerBox, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let cappedTarget = target()

        let outcome = await pipeline.routeLive(
            chunks: chunks([4]), target: { cappedTarget }, sessionID: { sessionID })

        XCTAssertEqual(outcome, .routed(.reasonOnly(.cloudTranscriptionFailed)))
        let texts = await injector.texts
        XCTAssertEqual(texts, [])
        let records = await ledger.snapshot()
        XCTAssertEqual(records.first?.outcome, .failed)
        XCTAssertEqual(records.first?.engine, offer.engineIdentity)
    }

    func testCloudUnauthorizedAfterAudioSentMapsToTheAuthFailureNotice() async throws {
        let session = ScriptedCloudSession(
            finalText: "unused", sendError: CloudSTTError.unauthorized)
        let offer = CloudSTTSessionOffer(
            providerID: .deepgram, provider: ScriptedCloudProvider(session: session),
            credential: "bad-key")
        let offerBox = ScriptedOffer(offer)
        let injector = CloudRecordingInjector()
        let ledger = LatencyLedger()
        let pipeline = DictationPipeline(
            engine: StubEngine.parakeet(), injector: injector, holder: CloudEmptyHolder(),
            recorder: ledger, cloudOffer: offerBox, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let cappedTarget = target()

        let outcome = await pipeline.routeLive(
            chunks: chunks([5]), target: { cappedTarget }, sessionID: { sessionID })

        XCTAssertEqual(outcome, .routed(.reasonOnly(.cloudAuthFailed)))
        let texts = await injector.texts
        XCTAssertEqual(texts, [])
        let records = await ledger.snapshot()
        XCTAssertEqual(records.first?.outcome, .failed)
        XCTAssertEqual(records.first?.engine, offer.engineIdentity)
    }

    func testCancellingCloudRouteClosesSessionAndTouchesNoRecord() async throws {
        let session = ScriptedCloudSession(finalText: "unused")
        let offer = CloudSTTSessionOffer(
            providerID: .deepgram, provider: ScriptedCloudProvider(session: session),
            credential: "dg-key")
        let offerBox = ScriptedOffer(offer)
        let injector = CloudRecordingInjector()
        let ledger = LatencyLedger()
        let pipeline = DictationPipeline(
            engine: StubEngine.parakeet(), injector: injector, holder: CloudEmptyHolder(),
            recorder: ledger, cloudOffer: offerBox, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let cappedTarget = target()

        var source: AsyncStream<AudioBuffer>.Continuation!
        let stream = AsyncStream<AudioBuffer> { source = $0 }
        let route = Task {
            await pipeline.routeLive(
                chunks: stream, target: { cappedTarget }, sessionID: { sessionID })
        }
        source.yield(AudioBuffer(samples: [0.1, 0.2], sampleRate: 16_000))
        for _ in 0..<10_000 {
            if await session.sentCount >= 1 { break }
            await Task.yield()
        }
        route.cancel()
        source.finish()
        let outcome = await route.value

        XCTAssertEqual(outcome, .cancelled(engine: offer.engineIdentity))
        let texts = await injector.texts
        XCTAssertEqual(texts, [])
        let records = await ledger.snapshot()
        XCTAssertTrue(records.isEmpty, "the router owns the cancelled terminal's record")
        let cancelled = await session.cancelled
        XCTAssertTrue(cancelled, "cancellation closes the cloud session")
    }

    func testCloudPartialsStreamIntoTheFocusedFieldAndTheFinalReplacesThem() async throws {
        let session = ScriptedCloudSession(finalText: "cloud final")
        let offer = CloudSTTSessionOffer(
            providerID: .deepgram, provider: ScriptedCloudProvider(session: session),
            credential: "dg-key")
        let offerBox = ScriptedOffer(offer)
        let injector = CloudRecordingInjector()
        let ledger = LatencyLedger()
        let output = RecordingLiveTextOutput()
        let liveText = LiveTextStreamingSession(output: output)
        let pipeline = DictationPipeline(
            engine: StubEngine.parakeet(), injector: injector, holder: CloudEmptyHolder(),
            recorder: ledger, cloudOffer: offerBox, liveText: liveText, sessionKind: .dictation)
        let sessionID = await ledger.beginSession()
        let cappedTarget = target()

        let outcome = await pipeline.routeLive(
            chunks: chunks([3, 4]), target: { cappedTarget }, sessionID: { sessionID })

        XCTAssertEqual(outcome, .routed(.idle))
        let edits = await output.edits
        var field = ""
        for edit in edits { edit.applying(to: &field) }
        XCTAssertEqual(field, "cloud final", "cloud partials stream in the field and final replaces them")
        let texts = await injector.texts
        XCTAssertEqual(texts, [], "the ladder is not called twice after direct streaming")
        let records = await ledger.snapshot()
        let record = try XCTUnwrap(records.first)
        XCTAssertEqual(
            record.outcome, .delivered(rung: .keystrokeSynthesis, verified: false))
        XCTAssertEqual(record.engine, offer.engineIdentity)
    }
}
