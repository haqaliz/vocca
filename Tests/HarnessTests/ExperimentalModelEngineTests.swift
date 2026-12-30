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
import VoccaUI
import XCTest

private actor FallbackEngine: ASREngine {
    nonisolated let identity = EngineIdentity(
        id: "fallback-parakeet", displayName: "Fallback", isLocal: true)
    nonisolated var supportsStreaming: Bool { false }
    private(set) var prepareCount = 0
    private(set) var transcribeCount = 0

    func prepare() async throws {
        prepareCount += 1
    }

    func transcribe(_ buffer: AudioBuffer) async throws -> Transcript {
        _ = buffer
        transcribeCount += 1
        return Transcript(
            text: "fallback transcript", segments: [], engine: identity, isFinal: true,
            audioDuration: 0.5)
    }
}

private actor FakeRunner: ExperimentalASRRunner {
    private(set) var calls: [(context: String, modelDirectory: URL, wavBytes: Int)] = []
    var result: Result<String, Error> = .success("experimental transcript")

    func setResult(_ result: Result<String, Error>) {
        self.result = result
    }

    func transcribe(wavData: Data, context: String, modelDirectory: URL) async throws -> String {
        calls.append((context, modelDirectory, wavData.count))
        return try result.get()
    }
}

private struct RunnerFailure: Error {}

final class ExperimentalModelEngineTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-experimental-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot { try? FileManager.default.removeItem(at: tempRoot) }
    }

    private func loadManifest() throws -> ModelManifest {
        let manifestURL = try PackageRootLocator.find(from: #filePath)
            .appendingPathComponent(
                "Sources/VoccaASR/Models/Manifests/qwen3-asr-contextual-0.6b-lora.json")
        return try ModelManifest.load(from: Data(contentsOf: manifestURL))
    }

    private func provisionDummyModel(manifest: ModelManifest) throws -> ModelStore {
        let store = ModelStore(rootURL: tempRoot)
        let versionDir = tempRoot
            .appendingPathComponent(manifest.engineID, isDirectory: true)
            .appendingPathComponent(manifest.version, isDirectory: true)
        try FileManager.default.createDirectory(at: versionDir, withIntermediateDirectories: true)
        try Data().write(to: versionDir.appendingPathComponent(ModelStore.markerFileName))
        return store
    }

    func testShippedManifestIsPinnedAndAgreesWithTier() throws {
        let manifest = try loadManifest()
        XCTAssertEqual(manifest.engineID, EngineTier.experimentalQwenContextual.storageID)
        XCTAssertEqual(manifest.version, "1")
        let modelFile = manifest.files.first { $0.name == "model.safetensors" }
        XCTAssertEqual(
            modelFile?.sha256,
            "fba93b670a77ce0fc04e6760ec1afffedae9ed689fb792e320f63832ebd02c71")
        XCTAssertEqual(modelFile?.byteCount, 3_129_778_392)
        XCTAssertEqual(
            try ShippedModelManifest.load(for: .experimentalQwenContextual).engineID,
            manifest.engineID)
    }

    func testAbsentModelFallsBackAndDeliversTranscript() async throws {
        let manifest = try loadManifest()
        let store = ModelStore(rootURL: tempRoot)
        let fallback = FallbackEngine()
        let runner = FakeRunner()
        let engine: any ASREngine = ExperimentalModelEngine(
            store: store, manifest: manifest, fallback: fallback, runner: runner)
        try await engine.prepare()
        let buffer = AudioBuffer(samples: [0.1, -0.1], sampleRate: 16_000)
        let context = DictationContext(entries: [
            .init(phrase: "Maya", source: .dictionary)
        ])
        let transcript = try await engine.transcribe(buffer, context: context)
        XCTAssertEqual(transcript.text, "fallback transcript")
        XCTAssertEqual(transcript.engine.id, fallback.identity.id)
        let fallbackPrepare = await fallback.prepareCount
        let fallbackTranscribe = await fallback.transcribeCount
        let runnerCalls = await runner.calls
        XCTAssertEqual(fallbackPrepare, 1)
        XCTAssertEqual(fallbackTranscribe, 1)
        XCTAssertTrue(runnerCalls.isEmpty)
    }

    func testPresentModelUsesRunnerWithContextAndExperimentalIdentity() async throws {
        let manifest = try loadManifest()
        let store = try provisionDummyModel(manifest: manifest)
        let fallback = FallbackEngine()
        let runner = FakeRunner()
        let engine: any ASREngine = ExperimentalModelEngine(
            store: store, manifest: manifest, fallback: fallback, runner: runner)
        try await engine.prepare()
        let buffer = AudioBuffer(samples: [0.25, -0.25, 0.5], sampleRate: 16_000)
        let context = DictationContext(entries: [
            .init(phrase: "Maya", source: .dictionary),
            .init(phrase: "vocca-report", source: .harnessSkill),
        ])
        let transcript = try await engine.transcribe(buffer, context: context)
        XCTAssertEqual(transcript.text, "experimental transcript")
        XCTAssertEqual(transcript.engine.id, EngineCandidate.experimentalQwen.id)
        let calls = await runner.calls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls[0].context, "Maya vocca-report")
        XCTAssertEqual(calls[0].modelDirectory.lastPathComponent, manifest.version)
        XCTAssertGreaterThan(calls[0].wavBytes, 44)
        let fallbackCalls = await fallback.transcribeCount
        XCTAssertEqual(fallbackCalls, 0)
    }

    func testRunnerFailureFallsBackAndDeliversTranscript() async throws {
        let manifest = try loadManifest()
        let store = try provisionDummyModel(manifest: manifest)
        let fallback = FallbackEngine()
        let runner = FakeRunner()
        await runner.setResult(.failure(RunnerFailure()))
        let engine: any ASREngine = ExperimentalModelEngine(
            store: store, manifest: manifest, fallback: fallback, runner: runner)
        try await engine.prepare()
        let buffer = AudioBuffer(samples: [0.1], sampleRate: 16_000)
        let transcript = try await engine.transcribe(
            buffer, context: DictationContext(entries: [.init(phrase: "Maya", source: .dictionary)]))
        XCTAssertEqual(transcript.text, "fallback transcript")
        XCTAssertEqual(transcript.engine.id, fallback.identity.id)
        let calls = await runner.calls
        XCTAssertEqual(calls.count, 1)
    }

    func testExperimentalSelectionIsSelectableButNeverDefaultAndNamesAgree() {
        XCTAssertEqual(EngineSelection.defaultSelection.tier, .parakeetV3)
        let selection = EngineSelection(tier: .experimentalQwenContextual)
        XCTAssertEqual(selection.engine, .experimentalQwen)
        XCTAssertEqual(validTiers(for: .experimentalQwen), [.experimentalQwenContextual])
        XCTAssertEqual(
            EngineSessionStart.resolve(selection: selection),
            EngineCandidate.experimentalQwen.identity)
        XCTAssertEqual(
            EnginePickerCopy.tierLabel(for: .experimentalQwenContextual), "LoRA v1")
        XCTAssertEqual(
            EngineCandidate.experimentalQwen.persistedIdentifier,
            "experimental-qwen-contextual")
        XCTAssertFalse(SpeechTabCopy.engineStatus(for: .experimentalQwen).isEmpty)
        XCTAssertTrue(
            SpeechTabCopy.engineStatus(for: .experimentalQwen).contains("Experimental"))
    }

    func testFrozenExecutableRuntimeReceivesModelDirectoryAndReturnsText() async throws {
        let script = tempRoot.appendingPathComponent("vocca-bridge-stub.sh")
        let scriptText = """
            #!/bin/sh
            printf '%s' "$*" > "${0}.args"
            cat >/dev/null
            printf '{"text":"frozen transcript"}'
            """
        try scriptText.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: script.path)
        let runner = PythonMLXExperimentalRunner(
            environment: ["VOCCA_EXPERIMENTAL_ASR_EXECUTABLE": script.path])
        let text = try await runner.transcribe(
            wavData: Data([1, 2, 3]), context: "Maya", modelDirectory: tempRoot)
        XCTAssertEqual(text, "frozen transcript")
        let arguments = try String(contentsOfFile: script.path + ".args", encoding: .utf8)
        XCTAssertEqual(arguments, "--model-dir \(tempRoot.path)")
    }

    func testWAVEncodingIs16kMonoPCM() {
        let samples: [Float] = [0, 0.5, -0.5, 1.0, -1.0]
        let data = ExperimentalModelEngine.wavData(from: samples)
        XCTAssertEqual(data.count, 44 + samples.count * 2)
        XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: data.subdata(in: 8..<12), encoding: .ascii), "WAVE")
    }
}

private extension EngineCandidate {
    var persistedIdentifier: String { defaultTier.persistedIdentifier }
}
