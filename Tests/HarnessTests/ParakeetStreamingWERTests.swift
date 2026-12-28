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
import XCTest

/// The streaming adapter's first real execution: the `clean` fixture through
/// `ParakeetEngine.stream` in 1 s chunks — env-gated exactly like `ParakeetEngineWERTests`,
/// because the model cannot reach a hosted runner (it skips visibly otherwise).
///
/// This row is the adapter's SMOKE half (`docs/SMOKE_CHECKLIST.md` step 124), not a claim: the
/// spec's acceptance is **finish-final text non-empty** — no WER comparison, no equivalence
/// verdict, no latency number. Open question 2 (final-vs-batch equivalence) belongs to the
/// equivalence-measurement aspect; the adapter is the vehicle, not the verdict. A green run here
/// proves one non-empty final on one machine, once — nothing more.
///
/// The partials half of the seam contract is deliberately not asserted here: with the SDK's
/// default window (11 s chunk + 2 s right context), the first update arrives only after ~13 s of
/// audio, and the `clean` fixture is shorter than that. Partials are observed on a long fixture
/// in the SMOKE step, never gated here.
final class ParakeetStreamingWERTests: XCTestCase {

    func testTheStreamingAdapterProducesOneNonEmptyFinalOnTheCleanFixture() async throws {
        guard
            let modelDir = ProcessInfo.processInfo.environment["VOCCA_MODEL_DIR"]
        else {
            throw XCTSkip(
                "set VOCCA_MODEL_DIR to a store-shaped version directory — see Scripts/provision-asr-fixtures.sh")
        }
        let modelDirectory = URL(fileURLWithPath: modelDir)

        // The shipped manifest: engineID/version/sdkDirectory + the digests the store verifies —
        // the `ParakeetEngineWERTests` construction, unchanged.
        let manifestURL = try PackageRootLocator.find(from: #filePath)
            .appendingPathComponent("Sources/VoccaASR/Models/Manifests/parakeet-tdt-0.6b-v3.json")
        let manifest = try ModelManifest.load(from: Data(contentsOf: manifestURL))
        let store = ModelStore(
            rootURL: modelDirectory
                .deletingLastPathComponent()
                .deletingLastPathComponent())
        let engine = ParakeetEngine(
            store: store,
            manifest: manifest,
            transport: DefaultModelTransport(
                baseURL: URL(string: "https://unused.invalid")!),
            clock: ContinuousMonotonicClock())

        try await engine.prepare()

        let fixtures = try ASRFixtureSuite.loadFixtures()
        let clean = try XCTUnwrap(
            fixtures.first { $0.name == "clean" },
            "the fixture suite must contain the clean fixture")
        let samples = clean.buffer.samples

        // 1 s chunks at the interchange rate — the seam's own format, so the chunk builder is a
        // slice, never a conversion.
        let chunkSize = AudioBuffer.interchangeSampleRate
        let chunks = AsyncStream<VoccaCore.AudioBuffer> { continuation in
            var offset = 0
            while offset < samples.count {
                let end = min(offset + chunkSize, samples.count)
                continuation.yield(
                    VoccaCore.AudioBuffer(
                        samples: Array(samples[offset..<end]), sampleRate: 16_000))
                offset = end
            }
            continuation.finish()
        }

        var finals: [Transcript] = []
        for try await transcript in engine.stream(chunks) {
            if transcript.isFinal {
                finals.append(transcript)
            }
        }

        XCTAssertEqual(
            finals.count, 1,
            "the stream must yield exactly one final, got \(finals.count)")
        let final = try XCTUnwrap(finals.first)
        XCTAssertTrue(final.isFinal)
        XCTAssertFalse(
            final.text.isEmpty,
            "the finish-final text must be non-empty on the clean fixture — the spec's acceptance")
        XCTAssertEqual(
            final.engine, ParakeetEngineIdentity.parakeet,
            "the stream's final must be attributed to this engine")
    }

    /// Env-gated tuning record (`live-partials` M4 fail branch): the shipped tuned sliding
    /// window (4 s chunk / 3 s left / 1 s right) over the fixture suite against the Parakeet v3
    /// batch baseline — WER per fixture and real-time first-partial latency on the long fixture.
    /// Prints `STREAM-TUNE` rows; recorded, never gated.
    func testTheTunedSlidingWindowIsMeasuredAgainstTheBatchBaseline() async throws {
        guard let modelDir = ProcessInfo.processInfo.environment["VOCCA_MODEL_DIR"] else {
            throw XCTSkip(
                "set VOCCA_MODEL_DIR to run the tuned sliding-window measurement")
        }
        let modelDirectory = URL(fileURLWithPath: modelDir)
        let manifestURL = try PackageRootLocator.find(from: #filePath)
            .appendingPathComponent("Sources/VoccaASR/Models/Manifests/parakeet-tdt-0.6b-v3.json")
        let manifest = try ModelManifest.load(from: Data(contentsOf: manifestURL))
        let store = ModelStore(
            rootURL: modelDirectory
                .deletingLastPathComponent()
                .deletingLastPathComponent())
        let transport = DefaultModelTransport(baseURL: URL(string: "https://unused.invalid")!)
        let engine = ParakeetEngine(
            store: store, manifest: manifest, transport: transport,
            clock: ContinuousMonotonicClock())
        try await engine.prepare()
        let fixtures = try ASRFixtureSuite.loadFixtures()
        let baselines = try await ASRFixtureSuite.evaluate(engine, fixtures: fixtures)
        let baselineByName = Dictionary(
            uniqueKeysWithValues: baselines.map { ($0.name, $0) })
        let clock = ContinuousMonotonicClock()

        var candidateWERs: [Double] = []
        var baselineWERs: [Double] = []
        var firstPartialMs: Int?

        for fixture in fixtures {
            let samples = fixture.buffer.samples
            let chunks = AsyncStream<VoccaCore.AudioBuffer> { continuation in
                var offset = 0
                while offset < samples.count {
                    let end = min(offset + 800, samples.count)
                    continuation.yield(
                        VoccaCore.AudioBuffer(
                            samples: Array(samples[offset..<end]), sampleRate: 16_000))
                    offset = end
                }
                continuation.finish()
            }
            var finalText = ""
            for try await transcript in engine.stream(chunks) where transcript.isFinal {
                finalText = transcript.text
            }
            let baseline = try XCTUnwrap(baselineByName[fixture.name])
            let wer = WER.compute(reference: fixture.goldenText, hypothesis: finalText)
            candidateWERs.append(wer)
            baselineWERs.append(baseline.wer)
            print(
                "STREAM-TUNE fixture=\(fixture.name) baselineWER=\(baseline.wer) "
                    + "tunedWER=\(wer)")

            if fixture.name == "sixty-second", firstPartialMs == nil {
                // Pace the first 20 s at the live 50 ms cadence and stop at the first partial.
                let paced = AsyncStream<VoccaCore.AudioBuffer> { continuation in
                    let task = Task {
                        var offset = 0
                        var index = 0
                        while offset < samples.count, index < 400 {
                            if index > 0 { try? await Task.sleep(for: .milliseconds(50)) }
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
                for try await transcript in engine.stream(paced) where !transcript.isFinal {
                    guard !transcript.text.isEmpty else { continue }
                    let elapsed = clock.now - start
                    firstPartialMs = Int(
                        Double(elapsed.components.seconds) * 1000
                            + Double(elapsed.components.attoseconds) / 1e15)
                    break
                }
            }
        }
        let baselineMean = baselineWERs.reduce(0, +) / Double(max(1, baselineWERs.count))
        let tunedMean = candidateWERs.reduce(0, +) / Double(max(1, candidateWERs.count))
        print(
            "STREAM-TUNE fixtures=\(fixtures.count) baselineMeanWER=\(baselineMean) "
                + "tunedMeanWER=\(tunedMean) "
                + "firstPartialMs=\(String(describing: firstPartialMs))")
        XCTAssertNotNil(
            firstPartialMs,
            "the tuned window must produce a live partial on the long fixture")
    }
}
