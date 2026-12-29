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
import VoccaBootstrap
import VoccaCore
import XCTest

private actor EchoEngine: ASREngine {
    nonisolated let identity = EngineIdentity(id: "echo", displayName: "Echo", isLocal: true)
    nonisolated var supportsStreaming: Bool { false }

    func prepare() async throws {}

    func transcribe(_ buffer: AudioBuffer) async throws -> Transcript {
        _ = buffer
        return Transcript(
            text: "raw words", segments: [], engine: identity, isFinal: true,
            audioDuration: 0.1)
    }
}

final class CorrectionCaptureTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-corrections-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func testDefaultOffCreatesNoFilesAndCapturesNothing() async throws {
        let store = CorrectionCaptureStore(rootDirectory: root)
        let enabled = await store.isEnabled()
        XCTAssertFalse(enabled)
        let captured = try await store.capture(
            engineID: "echo", rawTranscript: "hello", samples: [0.1, 0.2])
        XCTAssertNil(captured)
        let summaries = await store.summaries()
        XCTAssertEqual(summaries, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func testOptInCaptureUpdateExportDeleteRoundTrip() async throws {
        let store = CorrectionCaptureStore(rootDirectory: root, now: { 1_700_000_000 })
        try await store.setEnabled(true)
        let enabled = await store.isEnabled()
        XCTAssertTrue(enabled)
        let captured = try await store.capture(
            engineID: "echo", rawTranscript: "hello wrld", samples: [0.0, 0.25, -0.25, 0.5])
        let record = try XCTUnwrap(captured)
        XCTAssertEqual(record.correctedText, "hello wrld")
        XCTAssertNotNil(record.audioFile)

        let summaries = await store.summaries()
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].rawTranscript, "hello wrld")
        XCTAssertTrue(summaries[0].hasAudio)
        XCTAssertGreaterThan(summaries[0].audioByteCount, 44)

        try await store.updateCorrectedText(id: record.id, text: "hello world")
        let updated = await store.summaries()
        XCTAssertEqual(updated[0].correctedText, "hello world")

        let exported = try await store.exportJSONL()
        let text = try XCTUnwrap(String(data: exported, encoding: .utf8))
        XCTAssertTrue(text.contains("\"corrected_text\":\"hello world\""))
        XCTAssertTrue(text.contains("\"audio_wav_base64\":"))

        try await store.delete(id: record.id)
        let afterDelete = await store.summaries()
        XCTAssertEqual(afterDelete, [])
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: root.appendingPathComponent("recordings").appendingPathComponent(
                    record.audioFile!).path))

        // Disable: further captures write nothing.
        try await store.setEnabled(false)
        let afterDisable = try await store.capture(
            engineID: "echo", rawTranscript: "ignored", samples: [0.1])
        XCTAssertNil(afterDisable)
    }

    func testClearRemovesRecordsAndAudio() async throws {
        let store = CorrectionCaptureStore(rootDirectory: root)
        try await store.setEnabled(true)
        _ = try await store.capture(engineID: "echo", rawTranscript: "one", samples: [0.1])
        _ = try await store.capture(engineID: "echo", rawTranscript: "two", samples: [0.2])
        let captured = await store.summaries()
        XCTAssertEqual(captured.count, 2)
        try await store.clear()
        let summaries = await store.summaries()
        XCTAssertEqual(summaries, [])
        let audioFiles = try FileManager.default.contentsOfDirectory(
            atPath: root.appendingPathComponent("recordings").path)
        XCTAssertTrue(audioFiles.isEmpty)
    }

    func testEngineWrapperDoesNotCaptureWhenOff() async throws {
        let store = CorrectionCaptureStore(rootDirectory: root)
        let wrapped = CorrectionCaptureEngine(inner: EchoEngine(), store: store)
        try await wrapped.prepare()
        let buffer = AudioBuffer(samples: [0.0, 0.1], sampleRate: 16_000)
        let transcript = try await wrapped.transcribe(buffer)
        XCTAssertEqual(transcript.text, "raw words")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    func testEngineWrapperCapturesRawTextAndAudioWhenOn() async throws {
        let store = CorrectionCaptureStore(rootDirectory: root)
        try await store.setEnabled(true)
        let wrapped = CorrectionCaptureEngine(inner: EchoEngine(), store: store)
        try await wrapped.prepare()
        let buffer = AudioBuffer(samples: [0.0, 0.1, -0.1], sampleRate: 16_000)
        let transcript = try await wrapped.transcribe(buffer)
        XCTAssertEqual(transcript.text, "raw words")
        let summaries = await store.summaries()
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].rawTranscript, "raw words")
        XCTAssertEqual(summaries[0].engineID, "echo")
        XCTAssertGreaterThan(summaries[0].audioByteCount, 44)
    }

    func testDeliveredFinalTextUpdatesCleanedTextAndPreservesRaw() async throws {
        let store = CorrectionCaptureStore(rootDirectory: root)
        try await store.setEnabled(true)
        let wrapped = CorrectionCaptureEngine(inner: EchoEngine(), store: store)
        try await wrapped.prepare()
        _ = try await wrapped.transcribe(
            AudioBuffer(samples: [0.0, 0.1], sampleRate: 16_000))
        await store.recordDeliveredFinalText("Raw words.")
        let summaries = await store.summaries()
        XCTAssertEqual(summaries.count, 1)
        XCTAssertEqual(summaries[0].rawTranscript, "raw words")
        XCTAssertEqual(summaries[0].correctedText, "Raw words.")
        let exported = try await store.exportJSONL()
        let text = try XCTUnwrap(String(data: exported, encoding: .utf8))
        XCTAssertTrue(text.contains("\"cleaned_transcript\":\"Raw words.\""))
        XCTAssertTrue(text.contains("\"raw_transcript\":\"raw words\""))
    }

    func testDeliveredFinalTextDoesNotOverwriteManualCorrection() async throws {
        let store = CorrectionCaptureStore(rootDirectory: root)
        try await store.setEnabled(true)
        let wrapped = CorrectionCaptureEngine(inner: EchoEngine(), store: store)
        _ = try await wrapped.transcribe(
            AudioBuffer(samples: [0.0, 0.1], sampleRate: 16_000))
        let summariesBefore = await store.summaries()
        let id = try XCTUnwrap(summariesBefore.first?.id)
        try await store.updateCorrectedText(id: id, text: "manual words")
        await store.recordDeliveredFinalText("Raw words.")
        let summaries = await store.summaries()
        XCTAssertEqual(summaries[0].correctedText, "manual words")
        XCTAssertEqual(summaries[0].rawTranscript, "raw words")
    }

    func testInjectorAttachesDeliveredTextToLatestCapture() async throws {
        let store = CorrectionCaptureStore(rootDirectory: root)
        try await store.setEnabled(true)
        let wrapped = CorrectionCaptureEngine(inner: EchoEngine(), store: store)
        _ = try await wrapped.transcribe(
            AudioBuffer(samples: [0.0, 0.1], sampleRate: 16_000))
        let injector = CorrectionCaptureInjector(inner: FixedInjector(), store: store)
        let result = await injector.inject(
            "Raw words.", into: TargetContext(bundleID: nil, windowTitle: nil, isSecureInput: false))
        XCTAssertEqual(result.rung, .accessibility)
        let summaries = await store.summaries()
        XCTAssertEqual(summaries[0].correctedText, "Raw words.")
    }

    func testDeliveredTextIsNotRecordedWhenCaptureOff() async throws {
        let store = CorrectionCaptureStore(rootDirectory: root)
        let wrapped = CorrectionCaptureEngine(inner: EchoEngine(), store: store)
        _ = try await wrapped.transcribe(
            AudioBuffer(samples: [0.0, 0.1], sampleRate: 16_000))
        await store.recordDeliveredFinalText("Raw words.")
        let summaries = await store.summaries()
        XCTAssertTrue(summaries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }
}

private struct FixedInjector: TextInjector {
    func inject(_ text: String, into target: TargetContext) async -> InjectionResult {
        InjectionResult(
            rung: .accessibility, attempted: [.accessibility], verified: true,
            elapsed: .milliseconds(1))
    }
}
