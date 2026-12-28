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
@testable import VoccaASR
import VoccaCore
import XCTest

/// A scripted streaming manager driver for `live-partials` M1's seam-contract tests. It lets the
/// candidate adapter's stream loop run headlessly: no CoreML model, no network, no AVFoundation.
private actor ScriptedStreamingDriver: StreamingCandidateDriver {
    private let partialsByProcess: [[String]]
    private let finalText: String
    private let finishError: Error?
    private let processError: Error?

    private(set) var resetCount = 0
    private(set) var finishCount = 0
    private(set) var processCallCount = 0
    private(set) var appendedSampleCounts: [Int] = []
    private(set) var callbackWasSet = false

    private var callback: (@Sendable (String) -> Void)?
    private var processIndex = 0

    init(
        partialsByProcess: [[String]] = [],
        finalText: String = "final text",
        finishError: Error? = nil,
        processError: Error? = nil
    ) {
        self.partialsByProcess = partialsByProcess
        self.finalText = finalText
        self.finishError = finishError
        self.processError = processError
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {
        callbackWasSet = true
        self.callback = callback
    }

    func reset() async throws {
        resetCount += 1
        processIndex = 0
    }

    func appendAudio(_ buffer: VoccaCore.AudioBuffer) async throws {
        appendedSampleCounts.append(buffer.samples.count)
    }

    func processBufferedAudio() async throws {
        processCallCount += 1
        if let processError { throw processError }
        guard processIndex < partialsByProcess.count else {
            processIndex += 1
            return
        }
        for partial in partialsByProcess[processIndex] {
            callback?(partial)
        }
        processIndex += 1
    }

    func finish() async throws -> String {
        finishCount += 1
        if let finishError { throw finishError }
        return finalText
    }
}

private struct ScriptedDriverError: Error, Equatable {
    let name: String
}

/// `live-partials` M1: the candidate streaming engine's seam contract, the D8 gate decision, and
/// the env-gated real-engine evaluation harness.
final class StreamingEngineEvaluationTests: XCTestCase {

    // MARK: - Candidate catalog

    func testCandidateCatalogNamesTheNativeStreamingVariants() {
        XCTAssertEqual(
            StreamingCandidate.allCases,
            [.nemotron560, .parakeetUnified320, .parakeetUnified640, .parakeetUnified1120])
        XCTAssertEqual(
            StreamingCandidate.nemotron560.modelID, "nemotron-streaming-en-0.6b")
        XCTAssertEqual(
            StreamingCandidate.parakeetUnified320.modelID, "parakeet-unified-en-0.6b")
        for candidate in StreamingCandidate.allCases {
            XCTAssertTrue(candidate.identity.isLocal)
            XCTAssertFalse(candidate.displayName.isEmpty)
        }
    }

    // MARK: - D8 gate

    private func measurement(
        fixtureCount: Int = 6,
        baseline: Double = 0.05,
        candidate: Double = 0.05,
        firstPartial: Int? = 500,
        revisions: Int? = 2
    ) -> StreamingEngineGate.Measurement {
        StreamingEngineGate.Measurement(
            candidate: .nemotron560,
            fixtureCount: fixtureCount,
            baselineMeanWER: baseline,
            candidateMeanWER: candidate,
            firstPartialLatencyMs: firstPartial,
            revisionCount: revisions)
    }

    func testGatePassesAtWERParityAndLatencyBoundary() {
        XCTAssertEqual(StreamingEngineGate.decide(measurement()), .pass)
        XCTAssertEqual(
            StreamingEngineGate.decide(measurement(candidate: 0.04, firstPartial: 320)), .pass,
            "better WER and faster partials pass")
        XCTAssertEqual(
            StreamingEngineGate.decide(measurement(revisions: 99)), .pass,
            "revision count is recorded, never gated")
    }

    func testGateFailsWhenCandidateWERIsWorseThanBaseline() {
        XCTAssertEqual(
            StreamingEngineGate.decide(measurement(candidate: 0.051)),
            .fail([.worseThanBaseline(candidate: 0.051, baseline: 0.05)]))
    }

    func testGateFailsWhenFirstPartialIsMissingOrOver500ms() {
        XCTAssertEqual(
            StreamingEngineGate.decide(measurement(firstPartial: nil)),
            .fail([.missingFirstPartialLatency]))
        XCTAssertEqual(
            StreamingEngineGate.decide(measurement(firstPartial: 501)),
            .fail([.firstPartialTooSlow(milliseconds: 501, limitMs: 500)]))
    }

    func testGateFailsWithNoMeasurementsOrInvalidValues() {
        XCTAssertEqual(StreamingEngineGate.decide(measurement(fixtureCount: 0)), .fail([.noMeasurements]))
        XCTAssertEqual(
            StreamingEngineGate.decide(measurement(baseline: -1)),
            .fail([.invalidWER(candidate: 0.05, baseline: -1)]))
        if case .fail(let failures) = StreamingEngineGate.decide(measurement(candidate: .nan)),
            failures.count == 1, case .invalidWER(let candidate, let baseline) = failures[0]
        {
            XCTAssertTrue(candidate.isNaN)
            XCTAssertEqual(baseline, 0.05)
        } else {
            XCTFail("a NaN WER must fail with invalidWER")
        }
    }

    // MARK: - Seam contract over a scripted driver

    private func makeEngine(
        candidate: StreamingCandidate = .nemotron560,
        driver: ScriptedStreamingDriver
    ) -> StreamingCandidateEngine {
        StreamingCandidateEngine(
            candidate: candidate,
            loadDirectory: URL(fileURLWithPath: "/nonexistent/evaluation-model"),
            clock: ContinuousMonotonicClock(),
            timing: EngineTiming(),
            driverLoader: { _, _ in driver })
    }

    private actor LoaderCounter {
        private(set) var value = 0
        func bump() { value += 1 }
    }

    private func chunks(_ sizes: [Int], missing: Int = 0) -> AsyncStream<VoccaCore.AudioBuffer> {
        AsyncStream { continuation in
            for (index, size) in sizes.enumerated() {
                continuation.yield(
                    VoccaCore.AudioBuffer(
                        samples: Array(repeating: 0.1, count: size),
                        sampleRate: 16_000,
                        missingSampleCount: index == sizes.count - 1 ? missing : 0))
            }
            continuation.finish()
        }
    }

    func testStreamYieldsPartialsThenExactlyOneFinalAttributedToCandidate() async throws {
        let driver = ScriptedStreamingDriver(
            partialsByProcess: [["hel"], ["hello"]],
            finalText: "hello world")
        let engine = makeEngine(candidate: .parakeetUnified640, driver: driver)
        try await engine.prepare()

        var transcripts: [Transcript] = []
        for try await transcript in engine.stream(chunks([1600, 1600, 1600], missing: 2)) {
            transcripts.append(transcript)
        }

        XCTAssertEqual(transcripts.map(\.text), ["hel", "hello", "hello world"])
        XCTAssertEqual(transcripts.map(\.isFinal), [false, false, true])
        XCTAssertTrue(
            transcripts.allSatisfy { $0.engine == StreamingCandidate.parakeetUnified640.identity })
        let final = try XCTUnwrap(transcripts.last)
        XCTAssertEqual(final.audioDuration, 4800.0 / 16_000.0, accuracy: 0.0001)
        XCTAssertEqual(final.missingSampleCount, 2)

        let observedDriver = driver
        let sampleCounts = await observedDriver.appendedSampleCounts
        XCTAssertEqual(sampleCounts, [1600, 1600, 1600])
        let finishCount = await observedDriver.finishCount
        XCTAssertEqual(finishCount, 1)
        let callbackSet = await observedDriver.callbackWasSet
        XCTAssertTrue(callbackSet)
    }

    func testStreamBelowTheMinimumYieldsOneEmptyFinalWithoutFinishing() async throws {
        let driver = ScriptedStreamingDriver(partialsByProcess: [], finalText: "should not finish")
        let engine = makeEngine(driver: driver)
        try await engine.prepare()

        var transcripts: [Transcript] = []
        for try await transcript in engine.stream(chunks([1000])) {
            transcripts.append(transcript)
        }

        XCTAssertEqual(transcripts.count, 1)
        let final = try XCTUnwrap(transcripts.first)
        XCTAssertTrue(final.isFinal)
        XCTAssertEqual(final.text, "")
        let finishCount = await driver.finishCount
        XCTAssertEqual(finishCount, 0, "below-minimum audio must not ask the manager to finish")
    }

    func testStreamErrorIsWrappedWithEngineIdentity() async throws {
        let driver = ScriptedStreamingDriver(
            finalText: "unused",
            finishError: ScriptedDriverError(name: "decode failed"))
        let engine = makeEngine(driver: driver)
        try await engine.prepare()

        do {
            for try await _ in engine.stream(chunks([1600, 1600, 1600])) {}
            XCTFail("the stream must surface the driver failure")
        } catch let VoccaError.transcriptionFailed(identity, underlying) {
            XCTAssertEqual(identity, StreamingCandidate.nemotron560.identity)
            XCTAssertEqual(underlying as? ScriptedDriverError, ScriptedDriverError(name: "decode failed"))
        } catch {
            XCTFail("expected transcriptionFailed, got \(error)")
        }
    }

    func testPrepareLoadsOnceAndRewarmReloadsTheDriver() async throws {
        let counter = LoaderCounter()
        let driver = ScriptedStreamingDriver(finalText: "hello")
        let engine = StreamingCandidateEngine(
            candidate: .nemotron560,
            loadDirectory: URL(fileURLWithPath: "/nonexistent/evaluation-model"),
            clock: ContinuousMonotonicClock(),
            timing: EngineTiming(),
            driverLoader: { _, _ in
                await counter.bump()
                return driver
            })
        try await engine.prepare()
        try await engine.prepare()
        var loads = await counter.value
        XCTAssertEqual(loads, 1, "prepare is load-once")

        try await engine.rewarm()
        loads = await counter.value
        XCTAssertEqual(loads, 2, "rewarm loads a fresh driver")

        let transcript = try await engine.transcribe(
            VoccaCore.AudioBuffer(
                samples: Array(repeating: 0.2, count: 16_000), sampleRate: 16_000))
        XCTAssertEqual(transcript.text, "hello")
        XCTAssertEqual(transcript.engine, StreamingCandidate.nemotron560.identity)
        XCTAssertTrue(transcript.isFinal)
    }

    func testTranscribeBelowMinimumAnswersEmptyWithoutTouchingTheDriver() async throws {
        let driver = ScriptedStreamingDriver(finalText: "never")
        let engine = makeEngine(driver: driver)
        try await engine.prepare()

        let transcript = try await engine.transcribe(
            VoccaCore.AudioBuffer(samples: [0.1, 0.2], sampleRate: 16_000))
        XCTAssertEqual(transcript.text, "")
        XCTAssertTrue(transcript.isFinal)
        let resets = await driver.resetCount
        let finishes = await driver.finishCount
        XCTAssertEqual(resets, 0)
        XCTAssertEqual(finishes, 0)
    }

    func testPrepareFailureSurfacesModelUnavailableWithIdentity() async throws {
        let engine = StreamingCandidateEngine(
            candidate: .nemotron560,
            loadDirectory: URL(fileURLWithPath: "/nonexistent/evaluation-model"),
            clock: ContinuousMonotonicClock(),
            timing: EngineTiming(),
            driverLoader: { _, _ in throw ScriptedDriverError(name: "missing bundle") })
        do {
            try await engine.prepare()
            XCTFail("prepare must throw on a load failure")
        } catch let VoccaError.modelUnavailable(identity, reason) {
            XCTAssertEqual(identity, StreamingCandidate.nemotron560.identity)
            XCTAssertTrue(reason.contains("missing bundle"))
        } catch {
            XCTFail("expected modelUnavailable, got \(error)")
        }
    }

    // MARK: - Env-gated real-engine evaluation harness

    /// Env-gated evaluation (visible skip in CI). Set `VOCCA_STREAMING_EVAL=1`,
    /// `VOCCA_MODEL_DIR` (Parakeet v3 store-shaped directory), `VOCCA_STREAMING_MODEL_DIR`
    /// (the candidate's FluidAudio bundle directory), and optionally
    /// `VOCCA_STREAMING_CANDIDATE` (default `nemotron-560`). Prints per-fixture rows and the D8
    /// gate verdict — recorded, never gated.
    func testTheRealCandidateEvaluationRecordsItsVerdictShape() async throws {
        guard ProcessInfo.processInfo.environment["VOCCA_STREAMING_EVAL"] != nil else {
            throw XCTSkip(
                "set VOCCA_STREAMING_EVAL=1 with VOCCA_MODEL_DIR and VOCCA_STREAMING_MODEL_DIR to run the streaming candidate evaluation")
        }
        guard
            let baselineDir = ProcessInfo.processInfo.environment["VOCCA_MODEL_DIR"],
            let streamingDir = ProcessInfo.processInfo.environment["VOCCA_STREAMING_MODEL_DIR"]
        else {
            throw XCTSkip(
                "set VOCCA_MODEL_DIR and VOCCA_STREAMING_MODEL_DIR to run the evaluation")
        }
        let candidate = ProcessInfo.processInfo.environment["VOCCA_STREAMING_CANDIDATE"]
            .flatMap(StreamingCandidate.init(rawValue:)) ?? .nemotron560

        // Baseline: current Parakeet v3 batch engine, the existing WER construction.
        let manifestURL = try PackageRootLocator.find(from: #filePath)
            .appendingPathComponent("Sources/VoccaASR/Models/Manifests/parakeet-tdt-0.6b-v3.json")
        let manifest = try ModelManifest.load(from: Data(contentsOf: manifestURL))
        let baselineModelDir = URL(fileURLWithPath: baselineDir)
        let store = ModelStore(
            rootURL: baselineModelDir
                .deletingLastPathComponent()
                .deletingLastPathComponent())
        let baselineEngine = ParakeetEngine(
            store: store,
            manifest: manifest,
            transport: DefaultModelTransport(
                baseURL: URL(string: "https://unused.invalid")!),
            clock: ContinuousMonotonicClock(),
            timing: EngineTiming())
        try await baselineEngine.prepare()

        let candidateEngine = StreamingCandidateEngine(
            candidate: candidate,
            loadDirectory: URL(fileURLWithPath: streamingDir),
            clock: ContinuousMonotonicClock(),
            timing: EngineTiming())
        try await candidateEngine.prepare()

        let fixtures = try ASRFixtureSuite.loadFixtures()
        let baselineResults = try await ASRFixtureSuite.evaluate(baselineEngine, fixtures: fixtures)
        let baselineByFixture = Dictionary(
            uniqueKeysWithValues: baselineResults.map { ($0.name, $0) })

        var candidateWERs: [Double] = []
        var baselineWERs: [Double] = []
        var firstPartialMs: Int?
        var revisions = 0
        var exactFixtures = 0
        let clock = ContinuousMonotonicClock()

        for fixture in fixtures {
            let baseline = try XCTUnwrap(baselineByFixture[fixture.name])
            // Feed at the live 50 ms cadence for the first ~2 s so the first-partial reading is a
            // real mic-to-display latency rather than an offline burst; then stream the rest fast
            // (WER/revision counts are identical either way).
            let chunkSize = 800
            let pacedChunks = 40
            let chunkStream = AsyncStream<VoccaCore.AudioBuffer> { continuation in
                let task = Task {
                    var offset = 0
                    var index = 0
                    while offset < fixture.buffer.samples.count {
                        if index > 0 && index < pacedChunks {
                            try? await Task.sleep(for: .milliseconds(50))
                        }
                        guard !Task.isCancelled else { break }
                        let end = min(offset + chunkSize, fixture.buffer.samples.count)
                        continuation.yield(
                            VoccaCore.AudioBuffer(
                                samples: Array(fixture.buffer.samples[offset..<end]),
                                sampleRate: 16_000))
                        offset = end
                        index += 1
                    }
                    continuation.finish()
                }
                continuation.onTermination = { @Sendable _ in task.cancel() }
            }
            let streamedStart = clock.now
            var candidateFinal = ""
            var previousPartial: String?
            var fixtureFirstPartialMs: Int?
            for try await transcript in candidateEngine.stream(chunkStream) {
                if transcript.isFinal {
                    candidateFinal = transcript.text
                } else {
                    if !transcript.text.isEmpty {
                        let elapsed = clock.now - streamedStart
                        let ms = Int(
                            Double(elapsed.components.seconds) * 1000
                                + Double(elapsed.components.attoseconds) / 1e15)
                        if fixtureFirstPartialMs == nil {
                            fixtureFirstPartialMs = ms
                        }
                        if firstPartialMs == nil {
                            firstPartialMs = ms
                        }
                    }
                    if let previous = previousPartial, previous != transcript.text {
                        revisions += 1
                    }
                    if !transcript.text.isEmpty {
                        previousPartial = transcript.text
                    }
                }
            }
            let candidateWER = WER.compute(
                reference: fixture.goldenText, hypothesis: candidateFinal)
            candidateWERs.append(candidateWER)
            baselineWERs.append(baseline.wer)
            if candidateFinal == baseline.transcript { exactFixtures += 1 }
            print(
                "STREAM-EVAL candidate=\(candidate.rawValue) fixture=\(fixture.name) "
                    + "baselineWER=\(baseline.wer) candidateWER=\(candidateWER) "
                    + "firstPartialMs=\(String(describing: fixtureFirstPartialMs)) "
                    + "exact=\(candidateFinal == baseline.transcript)")
        }

        let baselineMean = baselineWERs.reduce(0, +) / Double(max(1, baselineWERs.count))
        let candidateMean = candidateWERs.reduce(0, +) / Double(max(1, candidateWERs.count))
        let measurement = StreamingEngineGate.Measurement(
            candidate: candidate,
            fixtureCount: fixtures.count,
            baselineMeanWER: baselineMean,
            candidateMeanWER: candidateMean,
            firstPartialLatencyMs: firstPartialMs,
            revisionCount: revisions)
        let verdict = StreamingEngineGate.decide(measurement)
        print(
            "STREAM-EVAL candidate=\(candidate.rawValue) fixtures=\(fixtures.count) "
                + "baselineMeanWER=\(baselineMean) candidateMeanWER=\(candidateMean) "
                + "firstPartialMs=\(String(describing: firstPartialMs)) revisions=\(revisions) "
                + "exactFixtures=\(exactFixtures) verdict=\(verdict)")

        XCTAssertEqual(
            baselineResults.count, fixtures.count,
            "every discovered fixture has a baseline row")
        XCTAssertNotNil(
            measurement.firstPartialLatencyMs,
            "a streaming run must observe at least one non-empty partial — otherwise the gate "
                + "cannot pass and the recorded measurement names why")
    }
}
