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
import VoccaBootstrap
import VoccaCore
import VoccaUI
import XCTest

/// `live-partials` M4 (gate-pending conservative branch): Nemotron Speech Streaming EN 0.6B at
/// 560 ms ships as an **opt-in** selectable engine/tier with a digest-pinned manifest and the
/// existing defaults untouched (`EngineSelection.defaultSelection` stays Parakeet v3 until the
/// M1 fixture gate passes).
@MainActor
final class StreamingEngineAdoptionTests: XCTestCase {

    func testTheDefaultStaysParakeetV3AndNemotronIsAnOptInTier() {
        XCTAssertEqual(
            EngineSelection.defaultSelection,
            EngineSelection(tier: .parakeetV3),
            "the D8 gate has not passed — the default must not swap")
        XCTAssertEqual(
            EngineSelection(tier: .nemotronStreaming560).engine, .nemotronStreaming)
        XCTAssertEqual(
            validTiers(for: .nemotronStreaming), [.nemotronStreaming560])
        XCTAssertEqual(
            EngineCandidate.nemotronStreaming.identity,
            EngineIdentity(
                id: "nemotron-streaming-en-0.6b", displayName: "Nemotron Streaming",
                isLocal: true))
    }

    func testTheNemotronManifestIsShippedWithTheStreamingBundleFiles() throws {
        let manifest = try ShippedModelManifest.load(for: .nemotronStreaming560)
        XCTAssertEqual(manifest.engineID, EngineTier.nemotronStreaming560.storageID)
        XCTAssertEqual(manifest.engineID, "nemotron-streaming-en-0.6b-560ms")
        XCTAssertEqual(manifest.version, "1")
        XCTAssertEqual(manifest.sdkDirectory, "nemotron-streaming-560ms")
        let names = Set(manifest.files.map(\.name))
        for required in [
            "metadata.json", "tokenizer.json",
            "encoder/encoder_int8.mlmodelc/model.mil",
            "encoder/encoder_int8.mlmodelc/weights/weight.bin",
            "decoder.mlmodelc/weights/weight.bin",
            "joint.mlmodelc/weights/weight.bin",
        ] {
            XCTAssertTrue(names.contains(required), "manifest missing \(required)")
        }
        XCTAssertGreaterThan(manifest.files.map(\.byteCount).reduce(0, +), 500_000_000)
        for file in manifest.files {
            XCTAssertEqual(file.sha256.count, 64)
            XCTAssertGreaterThan(file.byteCount, 0)
        }
    }

    func testTheEngineBuilderConstructsTheStreamingCandidateWithoutPreparing() async throws {
        let store = ModelStore(
            rootURL: FileManager.default.temporaryDirectory
                .appendingPathComponent("vocca-adoption-tests-\(UUID().uuidString)"))
        let engine = try await AppBootstrap.engine(
            for: EngineSelection(tier: .nemotronStreaming560),
            store: store,
            clock: ContinuousMonotonicClock())
        XCTAssertEqual(engine.identity, EngineCandidate.nemotronStreaming.identity)
        XCTAssertTrue(engine.supportsStreaming)
    }

    func testThePickerCopyAndUnmeasuredStatusForNemotronAreHonest() {
        XCTAssertEqual(EnginePickerCopy.nemotronName, "Nemotron Streaming")
        XCTAssertEqual(EngineCandidate.nemotronStreaming.displayName, EnginePickerCopy.nemotronName)
        XCTAssertEqual(EnginePickerCopy.tierLabel(for: .nemotronStreaming560), "560 ms")
        XCTAssertTrue(SpeechTabCopy.engineStatus(for: .nemotronStreaming).contains("Not yet measured"))
        XCTAssertFalse(SpeechTabCopy.engineStatus(for: .nemotronStreaming).contains(where: \.isNumber))
    }

    /// Env-gated real-model acceptance for the opt-in Nemotron tier: downloads through the
    /// shipped manifest + real repository transport into a fresh `ModelStore` (verifying every
    /// sha256/size), prepares via the production `AppBootstrap.engine` factory, then runs both
    /// batch `transcribe` and live `stream` on a real fixture. Recorded, never gated:
    /// set `VOCCA_NEMOTRON_EVAL=1` to run.
    func testTheRealNemotronTierDownloadsPreparesAndTranscribes() async throws {
        guard ProcessInfo.processInfo.environment["VOCCA_NEMOTRON_EVAL"] != nil else {
            throw XCTSkip("set VOCCA_NEMOTRON_EVAL=1 to run the real Nemotron download/engine check")
        }
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-nemotron-eval-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ModelStore(rootURL: root)
        let selection = EngineSelection(tier: .nemotronStreaming560)
        let engine = try await AppBootstrap.engine(
            for: selection, store: store, clock: ContinuousMonotonicClock())
        try await engine.prepare()
        let manifest = try ShippedModelManifest.load(for: .nemotronStreaming560)
        let present = await store.isPresent(engineID: manifest.engineID, version: manifest.version)
        XCTAssertTrue(present, "the shipped manifest's files verified into the store")

        let fixtures = try ASRFixtureSuite.loadFixtures()
        let clean = try XCTUnwrap(fixtures.first { $0.name == "clean" })
        let batch = try await engine.transcribe(clean.buffer)
        XCTAssertEqual(batch.engine, EngineCandidate.nemotronStreaming.identity)
        XCTAssertFalse(batch.text.isEmpty, "batch transcribe returns text on the clean fixture")

        let samples = clean.buffer.samples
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
        var partials: [String] = []
        var final: Transcript?
        for try await transcript in engine.stream(chunks) {
            if transcript.isFinal {
                final = transcript
            } else if !transcript.text.isEmpty {
                partials.append(transcript.text)
            }
        }
        XCTAssertFalse(partials.isEmpty, "Nemotron streams partial text during the utterance")
        let finalTranscript = try XCTUnwrap(final, "stream yields exactly one final")
        XCTAssertEqual(finalTranscript.engine, EngineCandidate.nemotronStreaming.identity)
        XCTAssertFalse(finalTranscript.text.isEmpty, "the streaming final is non-empty")
        let wer = WER.compute(reference: clean.goldenText, hypothesis: finalTranscript.text)
        print(
            "NEMOTRON-EVAL batch=\(batch.text) final=\(finalTranscript.text) "
                + "partials=\(partials.count) wer=\(wer)")
        XCTAssertLessThan(wer, 0.5, "sanity bound on the real model's clean-fixture WER")
    }
}
