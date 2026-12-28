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
import VoccaASR
import VoccaCore
import VoccaBootstrap
import VoccaUI
import XCTest

private actor PreviewFakeEngine: ASREngine {
    enum Mode {
        case stream(partials: [String], final: String)
        case transcribe(final: String)
    }

    let identity: EngineIdentity
    nonisolated let supportsStreaming = true
    private let mode: Mode
    private let prepareError: Error?
    private(set) var prepareCount = 0
    private(set) var streamCount = 0
    private(set) var transcribeCount = 0
    private(set) var transcribedSamples: [Float] = []
    private(set) var transcribedMissing = -1

    init(identity: EngineIdentity, mode: Mode, prepareError: Error? = nil) {
        self.identity = identity
        self.mode = mode
        self.prepareError = prepareError
    }

    func prepare() async throws {
        prepareCount += 1
        if let prepareError { throw prepareError }
    }

    func transcribe(_ buffer: AudioBuffer) async throws -> Transcript {
        transcribeCount += 1
        transcribedSamples = buffer.samples
        transcribedMissing = buffer.missingSampleCount
        switch mode {
        case .stream(_, let final), .transcribe(let final):
            return Transcript(
                text: final, segments: [], engine: identity, isFinal: true,
                audioDuration: buffer.audioDuration,
                missingSampleCount: buffer.missingSampleCount)
        }
    }

    nonisolated func stream(
        _ chunks: AsyncStream<AudioBuffer>
    ) -> AsyncThrowingStream<Transcript, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { await self.runStream(chunks, continuation: continuation) }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func runStream(
        _ chunks: AsyncStream<AudioBuffer>,
        continuation: AsyncThrowingStream<Transcript, Error>.Continuation
    ) async {
        streamCount += 1
        for await _ in chunks {}
        switch mode {
        case .stream(let partials, let final):
            for partial in partials {
                continuation.yield(Transcript(
                    text: partial, segments: [], engine: identity, isFinal: false,
                    audioDuration: 0))
            }
            continuation.yield(Transcript(
                text: final, segments: [], engine: identity, isFinal: true, audioDuration: 0))
        case .transcribe(let final):
            continuation.yield(Transcript(
                text: final, segments: [], engine: identity, isFinal: true, audioDuration: 0))
        }
        continuation.finish()
    }
}

private struct PreviewFakeError: Error {}

private actor ChunkFeed {
    private let continuation: AsyncStream<AudioBuffer>.Continuation
    init(_ continuation: AsyncStream<AudioBuffer>.Continuation) {
        self.continuation = continuation
    }
    func finish() { continuation.finish() }
}

final class PreviewStreamingEngineTests: XCTestCase {

    private func identity(_ id: String) -> EngineIdentity {
        EngineIdentity(id: id, displayName: id, isLocal: true)
    }

    private func chunks(_ buffers: [AudioBuffer]) -> AsyncStream<AudioBuffer> {
        AsyncStream { continuation in
            for buffer in buffers { continuation.yield(buffer) }
            continuation.finish()
        }
    }

    func testPreviewPartialsStreamFastAndTheFinalComesFromTheSelectedEngineBatch() async throws {
        let finalFake = PreviewFakeEngine(
            identity: identity("parakeet-final"), mode: .transcribe(final: "hello world"))
        let previewFake = PreviewFakeEngine(
            identity: identity("nemotron-preview"),
            mode: .stream(partials: ["hello", "hello world"], final: "ignored preview final"))
        let engine = PreviewStreamingEngine(finalEngine: finalFake, previewEngine: previewFake)
        try await engine.prepare()

        var partials: [String] = []
        var finals: [Transcript] = []
        let input = chunks([
            AudioBuffer(samples: [1, 2, 3], sampleRate: 16_000, missingSampleCount: 2),
            AudioBuffer(samples: [4, 5], sampleRate: 16_000, missingSampleCount: 1),
        ])
        for try await transcript in engine.stream(input) {
            if transcript.isFinal {
                finals.append(transcript)
            } else {
                partials.append(transcript.text)
            }
        }

        XCTAssertEqual(partials, ["hello", "hello world"], "partials are the fast preview engine's")
        XCTAssertEqual(finals.count, 1)
        XCTAssertEqual(finals.first?.text, "hello world")
        XCTAssertEqual(finals.first?.engine.id, "parakeet-final")
        let finalTranscribeCount = await finalFake.transcribeCount
        let finalStreamCount = await finalFake.streamCount
        XCTAssertEqual(finalTranscribeCount, 1, "the final comes from the selected engine's batch")
        XCTAssertEqual(finalStreamCount, 0, "the selected engine's slow stream is not consumed")
        let samples = await finalFake.transcribedSamples
        let missing = await finalFake.transcribedMissing
        XCTAssertEqual(samples, [1, 2, 3, 4, 5])
        XCTAssertEqual(missing, 1, "the final buffer carries the last chunk's completeness count")
        let previewPrepareCount = await previewFake.prepareCount
        XCTAssertEqual(previewPrepareCount, 1)
    }

    func testPreviewPrepareFailureFallsBackToTheSelectedEnginesOwnStream() async throws {
        let finalFake = PreviewFakeEngine(
            identity: identity("parakeet-final"),
            mode: .stream(partials: ["slow partial"], final: "slow final"))
        let previewFake = PreviewFakeEngine(
            identity: identity("nemotron-preview"),
            mode: .stream(partials: ["unused"], final: "unused"),
            prepareError: PreviewFakeError())
        let engine = PreviewStreamingEngine(finalEngine: finalFake, previewEngine: previewFake)
        try await engine.prepare()

        var texts: [String] = []
        var isFinalFlags: [Bool] = []
        let input = chunks([AudioBuffer(samples: [1], sampleRate: 16_000)])
        for try await transcript in engine.stream(input) {
            texts.append(transcript.text)
            isFinalFlags.append(transcript.isFinal)
        }

        XCTAssertEqual(texts, ["slow partial", "slow final"])
        XCTAssertEqual(isFinalFlags, [false, true])
        let previewStreamCount = await previewFake.streamCount
        let finalStreamCount = await finalFake.streamCount
        let finalTranscribeCount = await finalFake.transcribeCount
        XCTAssertEqual(previewStreamCount, 0)
        XCTAssertEqual(finalStreamCount, 1)
        XCTAssertEqual(finalTranscribeCount, 0)
    }

    func testBatchTranscribeDelegatesToTheSelectedEngine() async throws {
        let finalFake = PreviewFakeEngine(
            identity: identity("parakeet-final"), mode: .transcribe(final: "batch answer"))
        let previewFake = PreviewFakeEngine(
            identity: identity("nemotron-preview"), mode: .transcribe(final: "unused"))
        let engine = PreviewStreamingEngine(finalEngine: finalFake, previewEngine: previewFake)
        try await engine.prepare()

        let transcript = try await engine.transcribe(
            AudioBuffer(samples: [7, 8], sampleRate: 16_000))

        XCTAssertEqual(transcript.text, "batch answer")
        XCTAssertEqual(transcript.engine.id, "parakeet-final")
        let previewTranscribes = await previewFake.transcribeCount
        XCTAssertEqual(previewTranscribes, 0)
    }

    func testTheParakeetFactoryWrapsWithNemotronOnlyWhenItsModelIsInstalled() throws {
        let root = try PackageRootLocator.find(from: #filePath)
        let source = SwiftSourceScanner.stripComments(
            from: try String(
                contentsOf: root.appendingPathComponent("Sources/VoccaBootstrap/AppBootstrap.swift"),
                encoding: .utf8))
        for needle in [
            "PreviewStreamingEngine(finalEngine: parakeet, previewEngine: preview)",
            "await store.isPresent(",
            "engineID: nemotronManifest.engineID, version: nemotronManifest.version",
        ] {
            XCTAssertTrue(source.contains(needle), "AppBootstrap missing \(needle)")
        }
    }

    /// Local real-model check (`VOCCA_PREVIEW_EVAL=1`, visible skip in CI): the production
    /// Parakeet factory wraps with the installed Nemotron preview, streams fast partials, and
    /// returns the final from Parakeet's batch transcription with Parakeet attribution.
    func testRealParakeetUsesInstalledNemotronForFastPreviewAndParakeetForTheFinal() async throws {
        guard ProcessInfo.processInfo.environment["VOCCA_PREVIEW_EVAL"] != nil else {
            throw XCTSkip("set VOCCA_PREVIEW_EVAL=1 to run the real preview/final check")
        }
        let engine = try await AppBootstrap.engine(
            for: EngineSelection(tier: .parakeetV3), store: ModelStore(),
            clock: ContinuousMonotonicClock())
        try await engine.prepare()
        XCTAssertEqual(engine.identity.id, EngineCandidate.parakeetV3.id)

        let fixtures = try ASRFixtureSuite.loadFixtures()
        let clean = try XCTUnwrap(fixtures.first { $0.name == "clean" })
        let samples = clean.buffer.samples
        let clock = ContinuousMonotonicClock()
        let chunks = AsyncStream<VoccaCore.AudioBuffer> { continuation in
            let task = Task {
                var offset = 0
                var index = 0
                while offset < samples.count {
                    if index > 0, index < 40 {
                        try? await Task.sleep(for: .milliseconds(50))
                    }
                    guard !Task.isCancelled else { break }
                    let end = min(offset + 800, samples.count)
                    continuation.yield(
                        VoccaCore.AudioBuffer(
                            samples: Array(samples[offset..<end]), sampleRate: 16_000))
                    offset = end
                    index += 1
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
        let start = clock.now
        var partials: [String] = []
        var firstPartialMs: Int?
        var final: Transcript?
        for try await transcript in engine.stream(chunks) {
            if transcript.isFinal {
                final = transcript
            } else if !transcript.text.isEmpty {
                partials.append(transcript.text)
                if firstPartialMs == nil {
                    let elapsed = clock.now - start
                    firstPartialMs = Int(
                        Double(elapsed.components.seconds) * 1000
                            + Double(elapsed.components.attoseconds) / 1e15)
                }
            }
        }
        let finalTranscript = try XCTUnwrap(final)
        XCTAssertEqual(finalTranscript.engine.id, EngineCandidate.parakeetV3.id)
        XCTAssertGreaterThan(partials.count, 3, "preview emits word-level partials")
        let first = try XCTUnwrap(firstPartialMs)
        XCTAssertLessThan(first, 2000, "preview first partial arrives well before 2 s")
        let wer = WER.compute(reference: clean.goldenText, hypothesis: finalTranscript.text)
        XCTAssertLessThan(wer, 0.2)
        print(
            "PREVIEW-EVAL partials=\(partials.count) firstPartialMs=\(first) wer=\(wer) "
                + "final=\(finalTranscript.text)")
    }
}
