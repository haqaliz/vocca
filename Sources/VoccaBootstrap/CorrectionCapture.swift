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

/// One local, opt-in correction capture record (`own-speech-model` M5/C20).
public struct CorrectionCaptureRecord: Sendable, Codable, Equatable, Identifiable {
    public let id: String
    public let createdAt: Double
    public let engineID: String
    public let rawTranscript: String
    public var correctedText: String
    public var cleanedTranscript: String?
    public let audioFile: String?

    public init(
        id: String, createdAt: Double, engineID: String, rawTranscript: String,
        correctedText: String, cleanedTranscript: String? = nil, audioFile: String?
    ) {
        self.id = id
        self.createdAt = createdAt
        self.engineID = engineID
        self.rawTranscript = rawTranscript
        self.correctedText = correctedText
        self.cleanedTranscript = cleanedTranscript
        self.audioFile = audioFile
    }
}

/// UI-facing summary of a captured record.
public struct CorrectionCaptureSummary: Sendable, Equatable, Identifiable {
    public let id: String
    public let createdAt: Double
    public let engineID: String
    public let rawTranscript: String
    public let correctedText: String
    public let audioByteCount: Int

    public var hasAudio: Bool { audioByteCount > 0 }
}

/// Default-off, local-only, opt-in correction capture store (`own-speech-model` M5/C20).
///
/// Consent is a file (`consent.json`) in `rootDirectory`; a fresh install has no directory and
/// `isEnabled()` is false without creating anything. When off no audio/transcript file is written;
/// there is no network code in this type. Export is an explicit call returning a JSONL bundle;
/// the app saves it only on the user's button press.
public actor CorrectionCaptureStore {
    public static let maximumRecords = 200
    public static let recordsFileName = "records.json"
    public static let consentFileName = "consent.json"
    public static let audioDirectoryName = "recordings"

    private struct ConsentFile: Codable {
        let enabled: Bool
    }

    private let rootDirectory: URL
    private let now: @Sendable () -> Double
    private var latestRecordID: String?

    public init(
        rootDirectory: URL? = nil,
        now: @escaping @Sendable () -> Double = { Date().timeIntervalSince1970 }
    ) {
        if let rootDirectory {
            self.rootDirectory = rootDirectory
        } else {
            let applicationSupport =
                FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
                .first!
            self.rootDirectory = applicationSupport
                .appendingPathComponent("Vocca", isDirectory: true)
                .appendingPathComponent("corrections", isDirectory: true)
        }
        self.now = now
    }

    private var consentURL: URL { rootDirectory.appendingPathComponent(Self.consentFileName) }
    private var recordsURL: URL { rootDirectory.appendingPathComponent(Self.recordsFileName) }
    private var audioDirectory: URL {
        rootDirectory.appendingPathComponent(Self.audioDirectoryName, isDirectory: true)
    }

    public func isEnabled() -> Bool {
        guard let data = try? Data(contentsOf: consentURL),
            let consent = try? JSONDecoder().decode(ConsentFile.self, from: data)
        else { return false }
        return consent.enabled
    }

    public func setEnabled(_ enabled: Bool) throws {
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(ConsentFile(enabled: enabled))
        try data.write(to: consentURL, options: .atomic)
        if !enabled { latestRecordID = nil }
    }

    /// Capture one final transcript + optional audio samples, only when consent is on.
    /// Returns `nil` when disabled/empty/capped — never writes anything while disabled.
    @discardableResult
    public func capture(
        engineID: String,
        rawTranscript: String,
        samples: [Float]
    ) throws -> CorrectionCaptureRecord? {
        guard isEnabled() else {
            latestRecordID = nil
            return nil
        }
        let transcript = rawTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !transcript.isEmpty else {
            latestRecordID = nil
            return nil
        }
        var records = self.loadRecords()
        guard records.count < Self.maximumRecords else {
            latestRecordID = nil
            return nil
        }
        let id = UUID().uuidString
        let durationSamples = min(samples.count, 120 * AudioBuffer.interchangeSampleRate)
        let audioFile: String?
        if durationSamples > 0 {
            try FileManager.default.createDirectory(
                at: audioDirectory, withIntermediateDirectories: true)
            let wav = ExperimentalModelEngine.wavData(from: Array(samples.prefix(durationSamples)))
            let name = "\(id).wav"
            try wav.write(to: audioDirectory.appendingPathComponent(name), options: .atomic)
            audioFile = name
        } else {
            audioFile = nil
        }
        let record = CorrectionCaptureRecord(
            id: id, createdAt: now(), engineID: engineID, rawTranscript: transcript,
            correctedText: transcript, audioFile: audioFile)
        records.append(record)
        try writeRecords(records)
        latestRecordID = record.id
        return record
    }

    /// Attach the final cleaned text the app actually delivered to the most recent capture.
    /// Called by the composition root's injector decorator; a no-op when capture is off or no
    /// record was captured for this session. Raw ASR text is preserved; a manual correction
    /// already present in `correctedText` is never overwritten.
    public func recordDeliveredFinalText(_ text: String) {
        let finalText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !finalText.isEmpty, let id = latestRecordID else { return }
        var records = loadRecords()
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].cleanedTranscript = finalText
        if records[index].correctedText == records[index].rawTranscript {
            records[index].correctedText = finalText
        }
        try? writeRecords(records)
    }

    public func summaries() -> [CorrectionCaptureSummary] {
        loadRecords()
            .sorted { $0.createdAt > $1.createdAt }
            .map { record in
                let size = record.audioFile.flatMap {
                    try? FileManager.default.attributesOfItem(
                        atPath: audioDirectory.appendingPathComponent($0).path)[.size] as? NSNumber
                }?.intValue ?? 0
                return CorrectionCaptureSummary(
                    id: record.id, createdAt: record.createdAt, engineID: record.engineID,
                    rawTranscript: record.rawTranscript, correctedText: record.correctedText,
                    audioByteCount: size)
            }
    }

    public func updateCorrectedText(id: String, text: String) throws {
        var records = loadRecords()
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        records[index].correctedText = text
        try writeRecords(records)
    }

    public func delete(id: String) throws {
        var records = loadRecords()
        guard let index = records.firstIndex(where: { $0.id == id }) else { return }
        let removed = records.remove(at: index)
        if let audioFile = removed.audioFile {
            try? FileManager.default.removeItem(
                at: audioDirectory.appendingPathComponent(audioFile))
        }
        if removed.id == latestRecordID { latestRecordID = nil }
        try writeRecords(records)
    }

    public func clear() throws {
        let records = loadRecords()
        for record in records {
            if let audioFile = record.audioFile {
                try? FileManager.default.removeItem(
                    at: audioDirectory.appendingPathComponent(audioFile))
            }
        }
        if FileManager.default.fileExists(atPath: recordsURL.path) {
            try FileManager.default.removeItem(at: recordsURL)
        }
        latestRecordID = nil
    }

    /// Explicit local export bundle: JSONL with corrected text + base64 audio. Never called
    /// automatically; the caller writes it to disk only on the user's action.
    public func exportJSONL() throws -> Data {
        let records = loadRecords()
        var lines: [String] = []
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        for record in records {
            var object: [String: Any] = [
                "id": record.id,
                "created_at": record.createdAt,
                "engine_id": record.engineID,
                "raw_transcript": record.rawTranscript,
                "corrected_text": record.correctedText,
            ]
            if let cleaned = record.cleanedTranscript {
                object["cleaned_transcript"] = cleaned
            }
            if let audioFile = record.audioFile,
                let audio = try? Data(
                    contentsOf: audioDirectory.appendingPathComponent(audioFile))
            {
                object["audio_wav_base64"] = audio.base64EncodedString()
            }
            let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
            lines.append(String(data: data, encoding: .utf8) ?? "{}")
        }
        return Data((lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n")).utf8)
    }

    private func loadRecords() -> [CorrectionCaptureRecord] {
        guard let data = try? Data(contentsOf: recordsURL),
            let records = try? JSONDecoder().decode([CorrectionCaptureRecord].self, from: data)
        else { return [] }
        return records
    }

    private func writeRecords(_ records: [CorrectionCaptureRecord]) throws {
        try FileManager.default.createDirectory(at: rootDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        try encoder.encode(records).write(to: recordsURL, options: .atomic)
    }
}

/// Decorates any `ASREngine` with opt-in local capture: observes the final transcript and the
/// audio buffer/chunks, writes only when `CorrectionCaptureStore.isEnabled()` is true, and always
/// forwards the engine's result unchanged (capture failure never breaks dictation).
public actor CorrectionCaptureEngine: ASREngine {
    private let inner: any ASREngine
    private let store: CorrectionCaptureStore

    public nonisolated var identity: EngineIdentity { inner.identity }
    public nonisolated var supportsStreaming: Bool { inner.supportsStreaming }

    public init(inner: any ASREngine, store: CorrectionCaptureStore) {
        self.inner = inner
        self.store = store
    }

    public func prepare() async throws {
        try await inner.prepare()
    }

    public func transcribe(_ buffer: AudioBuffer) async throws -> Transcript {
        try await transcribe(buffer, context: .empty)
    }

    public func transcribe(_ buffer: AudioBuffer, context: DictationContext) async throws
        -> Transcript
    {
        let transcript = try await inner.transcribe(buffer, context: context)
        _ = try? await store.capture(
            engineID: transcript.engine.id, rawTranscript: transcript.text,
            samples: buffer.samples)
        return transcript
    }

    public nonisolated func stream(
        _ chunks: AsyncStream<AudioBuffer>
    ) -> AsyncThrowingStream<Transcript, Error> {
        let inner = self.inner
        let store = self.store
        return AsyncThrowingStream { continuation in
            let task = Task {
                let buffer = CorrectionSampleBuffer()
                let observed = AsyncStream<AudioBuffer> { input in
                    let pump = Task {
                        for await chunk in chunks {
                            await buffer.append(chunk.samples)
                            input.yield(chunk)
                        }
                        input.finish()
                    }
                    input.onTermination = { @Sendable _ in pump.cancel() }
                }
                do {
                    for try await transcript in inner.stream(observed) {
                        if transcript.isFinal {
                            let samples = await buffer.snapshot()
                            _ = try? await store.capture(
                                engineID: transcript.engine.id, rawTranscript: transcript.text,
                                samples: samples)
                        }
                        continuation.yield(transcript)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }
}

private actor CorrectionSampleBuffer {
    private var samples: [Float] = []

    func append(_ chunk: [Float]) {
        samples.append(contentsOf: chunk)
    }

    func snapshot() -> [Float] {
        samples
    }
}
