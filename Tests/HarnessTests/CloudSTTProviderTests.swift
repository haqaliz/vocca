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

/// The scripted cloud connection: records what the session sends and delivers queued incoming
/// frames to `receive()`. No real network is ever touched.
actor ScriptedCloudConnection: CloudSTTConnection {
    private var pending: [CloudSTTIncoming] = []
    private var closed = false
    private var waiter: CheckedContinuation<CloudSTTIncoming?, Error>?
    private(set) var sentTexts: [String] = []
    private(set) var sentBinaries: [Data] = []
    private(set) var closeCount = 0
    private var receiveError: Error?

    func push(_ frame: CloudSTTIncoming) {
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: frame)
        } else {
            pending.append(frame)
        }
    }

    func finishIncoming() {
        closed = true
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: nil)
        }
    }

    func setReceiveError(_ error: Error) {
        receiveError = error
        if let waiter {
            self.waiter = nil
            waiter.resume(throwing: error)
        }
    }

    func sendText(_ text: String) async throws { sentTexts.append(text) }
    func sendBinary(_ data: Data) async throws { sentBinaries.append(data) }

    func receive() async throws -> CloudSTTIncoming? {
        if let receiveError { throw receiveError }
        if !pending.isEmpty { return pending.removeFirst() }
        if closed { return nil }
        return try await withCheckedThrowingContinuation { continuation in
            waiter = continuation
        }
    }

    func close() async { closeCount += 1 }
}

actor ScriptedCloudTransport: CloudSTTTransport {
    let connection = ScriptedCloudConnection()
    private(set) var connectedURL: URL?
    private(set) var connectedHeaders: [String: String] = [:]
    private(set) var connectCount = 0
    var connectError: Error?

    init(connectError: Error? = nil) {
        self.connectError = connectError
    }

    func connect(url: URL, headers: [String: String]) async throws -> any CloudSTTConnection {
        connectCount += 1
        if let connectError { throw connectError }
        connectedURL = url
        connectedHeaders = headers
        return connection
    }
}

final class CloudSTTProviderTests: XCTestCase {

    private func audio(_ samples: [Float]) -> AudioBuffer {
        AudioBuffer(samples: samples, sampleRate: 16_000)
    }

    private static func collectUntilFinal(
        _ stream: AsyncThrowingStream<CloudSTTTranscriptEvent, Error>, limit: Int = 20
    ) async throws -> [CloudSTTTranscriptEvent] {
        var events: [CloudSTTTranscriptEvent] = []
        for try await event in stream {
            events.append(event)
            if event.isFinal || events.count >= limit { break }
        }
        return events
    }

    private func waitUntil(_ condition: @escaping @Sendable () async -> Bool) async {
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(1))
        }
        XCTFail("condition did not hold within 2 seconds")
    }

    // MARK: - PCM16 codec

    func testPCM16EncoderWritesLittleEndianAndClamps() {
        let bytes = PCM16Encoder.encode(audio([0, 0.5, -1, 1, 2, -2]))
        // 0 -> 0x0000; 0.5 -> 16383 (0x3FFF); -1 -> -32767 (0x8001); 1 -> 32767 (0x7FFF)
        XCTAssertEqual(Array(bytes.prefix(8)), [0x00, 0x00, 0xFF, 0x3F, 0x01, 0x80, 0xFF, 0x7F])
        XCTAssertEqual(Array(bytes.suffix(4)), [0xFF, 0x7F, 0x01, 0x80])
        XCTAssertEqual(PCM16Encoder.encode(audio([])), [])
    }

    // MARK: - Deepgram

    func testDeepgramSessionPinsRequestAudioAndFinalisation() async throws {
        let transport = ScriptedCloudTransport()
        let provider = DeepgramNova3Provider(
            transport: transport, finishTimeout: .seconds(1))
        let session = provider.makeSession(credential: "dg-secret")

        try await session.start()
        let url = await transport.connectedURL?.absoluteString ?? ""
        XCTAssertTrue(url.hasPrefix("wss://api.deepgram.com/v1/listen?"))
        for pair in [
            "model=nova-3", "encoding=linear16", "sample_rate=16000", "channels=1",
            "interim_results=true", "mip_opt_out=true",
        ] {
            XCTAssertTrue(url.contains(pair), "Deepgram URL must include \(pair): \(url)")
        }
        let headers = await transport.connectedHeaders
        XCTAssertEqual(headers["Authorization"], "Token dg-secret")

        let samples: [Float] = [0.25, -0.25]
        try await session.send(audio(samples))
        let connection = transport.connection
        await waitUntil { await connection.sentBinaries.count == 1 }
        let sent = await connection.sentBinaries[0]
        XCTAssertEqual(Array(sent), PCM16Encoder.encode(audio(samples)))

        await connection.push(
            .text(
                "{\"type\":\"Results\",\"is_final\":false,\"channel\":{\"alternatives\":[{\"transcript\":\"hel\"}]}}"))
        await connection.push(
            .text(
                "{\"type\":\"Results\",\"is_final\":true,\"speech_final\":false,\"channel\":{\"alternatives\":[{\"transcript\":\"hello\"}]}}"))

        var events: [CloudSTTTranscriptEvent] = []
        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream) }

        try await session.finish()
        await waitUntil { await connection.sentTexts.contains("{\"type\":\"CloseStream\"}") }
        await connection.push(
            .text(
                "{\"type\":\"Results\",\"is_final\":true,\"speech_final\":true,\"channel\":{\"alternatives\":[{\"transcript\":\"world\"}]}}"))
        events = try await collection.value
        XCTAssertEqual(events.last?.isFinal, true)
        XCTAssertEqual(events.last?.text, "hello world")
        XCTAssertTrue(events.contains { $0.text == "hel" && !$0.isFinal })
    }

    func testDeepgramEmptyCredentialFailsBeforeConnecting() async {
        let transport = ScriptedCloudTransport()
        let session = DeepgramNova3Provider(transport: transport).makeSession(credential: "")
        do {
            try await session.start()
            XCTFail("empty credential must fail")
        } catch {
            XCTAssertEqual(error as? CloudSTTError, .missingCredential)
        }
        let count = await transport.connectCount
        XCTAssertEqual(count, 0)
    }

    func testDeepgramFinishTimeoutStillEmitsFinalAndCloses() async throws {
        let transport = ScriptedCloudTransport()
        let session = DeepgramNova3Provider(
            transport: transport, finishTimeout: .milliseconds(20)
        ).makeSession(credential: "dg-secret")
        try await session.start()
        let connection = transport.connection
        await connection.push(
            .text(
                "{\"type\":\"Results\",\"is_final\":false,\"channel\":{\"alternatives\":[{\"transcript\":\"hi\"}]}}"))
        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream) }
        try await session.finish()
        let events = try await collection.value
        XCTAssertEqual(events.last?.text, "hi")
        XCTAssertEqual(events.last?.isFinal, true)
        await waitUntil { await connection.closeCount >= 1 }
    }

    func testDeepgramAuthFailureIsMappedToUnauthorized() async throws {
        let transport = ScriptedCloudTransport()
        let session = DeepgramNova3Provider(
            transport: transport, finishTimeout: .milliseconds(20)
        ).makeSession(credential: "bad")
        try await session.start()
        await transport.connection.setReceiveError(CloudSTTError.unauthorized)
        do {
            for try await _ in session.events {}
            XCTFail("expected unauthorized")
        } catch {
            XCTAssertEqual(error as? CloudSTTError, .unauthorized)
        }
    }

    // MARK: - AssemblyAI

    func testAssemblyAISessionPinsRequestAudioTerminateAndFinal() async throws {
        let transport = ScriptedCloudTransport()
        let provider = AssemblyAIRealtimeProvider(
            transport: transport, finishTimeout: .seconds(1))
        let session = provider.makeSession(credential: "aai-secret")
        try await session.start()
        let url = await transport.connectedURL?.absoluteString ?? ""
        XCTAssertEqual(url, "wss://streaming.assemblyai.com/v3/ws?sample_rate=16000")
        let headers = await transport.connectedHeaders
        XCTAssertEqual(headers["Authorization"], "aai-secret", "raw key header, no Bearer")

        let samples: [Float] = [0.5, -0.5]
        try await session.send(audio(samples))
        let connection = transport.connection
        await waitUntil { await connection.sentBinaries.count == 1 }
        let sent = await connection.sentBinaries[0]
        XCTAssertEqual(Array(sent), PCM16Encoder.encode(audio(samples)))

        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream) }
        await connection.push(
            .text(
                "{\"type\":\"Turn\",\"turn_order\":0,\"end_of_turn\":false,\"transcript\":\"hel\"}"))
        await connection.push(
            .text(
                "{\"type\":\"Turn\",\"turn_order\":0,\"end_of_turn\":true,\"transcript\":\"hello\"}"))
        try await session.finish()
        await waitUntil { await connection.sentTexts.contains("{\"type\":\"Terminate\"}") }
        await connection.push(
            .text(
                "{\"type\":\"Turn\",\"turn_order\":1,\"end_of_turn\":true,\"transcript\":\"world\"}"))
        await connection.finishIncoming()
        let events = try await collection.value
        XCTAssertEqual(events.last?.text, "hello world")
        XCTAssertEqual(events.last?.isFinal, true)
        await waitUntil { await connection.closeCount >= 1 }
    }

    func testAssemblyAIFinishTimeoutEmitsFinalAndCloses() async throws {
        let transport = ScriptedCloudTransport()
        let session = AssemblyAIRealtimeProvider(
            transport: transport, finishTimeout: .milliseconds(20)
        ).makeSession(credential: "aai-secret")
        try await session.start()
        await transport.connection.push(
            .text(
                "{\"type\":\"Turn\",\"turn_order\":0,\"end_of_turn\":false,\"transcript\":\"hey\"}"))
        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream) }
        try await session.finish()
        let events = try await collection.value
        XCTAssertEqual(events.last?.text, "hey")
        XCTAssertEqual(events.last?.isFinal, true)
        await waitUntil { await transport.connection.closeCount >= 1 }
    }

    // MARK: - Resampling helper (OpenAI 24 kHz)

    func testPCM16EncoderResampleProduces24kFrom16kAndKeeps16kByteIdentical() {
        let buffer = audio([0, 0.5, -0.5, 1])
        XCTAssertEqual(PCM16Encoder.encode(buffer, resampledTo: 16_000), PCM16Encoder.encode(buffer))
        XCTAssertTrue(PCM16Encoder.encode(audio([]), resampledTo: 24_000).isEmpty)
        let resampled = PCM16Encoder.encode(audio([0, 1, 0]), resampledTo: 24_000)
        // 3 input samples at 16 kHz -> ceil(4.5) = 5 output samples at 24 kHz, 2 bytes each.
        XCTAssertEqual(resampled.count, 10)
        let values = stride(from: 0, to: resampled.count, by: 2).map { i -> Int16 in
            Int16(bitPattern: UInt16(resampled[i]) | (UInt16(resampled[i + 1]) << 8))
        }
        XCTAssertEqual(values.first, 0)
        XCTAssertGreaterThan(values[1], 0)
    }

    // MARK: - ElevenLabs

    func testElevenLabsSessionPinsRequestAudioCommitAndFinal() async throws {
        let transport = ScriptedCloudTransport()
        let session = ElevenLabsRealtimeProvider(
            transport: transport, finishTimeout: .seconds(1)).makeSession(credential: "el-secret")
        try await session.start()
        let url = await transport.connectedURL?.absoluteString ?? ""
        XCTAssertEqual(
            url,
            "wss://api.elevenlabs.io/v1/speech-to-text/realtime?model_id=scribe_v3_live&audio_format=pcm_16000&commit_strategy=manual")
        let headers = await transport.connectedHeaders
        XCTAssertEqual(headers["xi-api-key"], "el-secret")

        let samples: [Float] = [0.25, -0.25]
        try await session.send(audio(samples))
        let connection = transport.connection
        await waitUntil { await connection.sentTexts.count == 1 }
        let first = try JSONSerialization.jsonObject(
            with: Data((await connection.sentTexts[0]).utf8)) as? [String: Any]
        XCTAssertEqual(first?["message_type"] as? String, "input_audio_chunk")
        XCTAssertEqual(first?["audio_base_64"] as? String, Data(PCM16Encoder.encode(audio(samples))).base64EncodedString())
        XCTAssertEqual(first?["commit"] as? Bool, false)
        XCTAssertEqual(first?["sample_rate"] as? Int, 16_000)

        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream, limit: 30) }
        await connection.push(.text("{\"message_type\":\"session_started\",\"session_id\":\"s\"}"))
        await connection.push(.text("{\"message_type\":\"partial_transcript\",\"text\":\"hel\"}"))
        await connection.push(.text("{\"message_type\":\"committed_transcript\",\"text\":\"hello\"}"))
        try await Task.sleep(for: .milliseconds(20))
        try await session.finish()
        await waitUntil { await connection.sentTexts.count == 2 }
        let commit = try JSONSerialization.jsonObject(
            with: Data((await connection.sentTexts[1]).utf8)) as? [String: Any]
        XCTAssertEqual(commit?["message_type"] as? String, "input_audio_chunk")
        XCTAssertEqual(commit?["audio_base_64"] as? String, "")
        XCTAssertEqual(commit?["commit"] as? Bool, true)
        await connection.push(.text("{\"message_type\":\"committed_transcript\",\"text\":\"world\"}"))
        let events = try await collection.value
        XCTAssertTrue(events.contains { $0.text == "hel" && !$0.isFinal })
        XCTAssertEqual(events.last?.text, "hello world")
        XCTAssertEqual(events.last?.isFinal, true)
        await waitUntil { await connection.closeCount >= 1 }
    }

    func testElevenLabsAuthErrorMapsToUnauthorized() async throws {
        let transport = ScriptedCloudTransport()
        let session = ElevenLabsRealtimeProvider(
            transport: transport, finishTimeout: .milliseconds(20)).makeSession(credential: "bad")
        try await session.start()
        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream) }
        await transport.connection.push(
            .text("{\"message_type\":\"auth_error\",\"error\":\"invalid key\"}"))
        do {
            _ = try await collection.value
            XCTFail("expected unauthorized")
        } catch {
            XCTAssertEqual(error as? CloudSTTError, .unauthorized)
        }
    }

    // MARK: - Soniox

    func testSonioxSessionPinsConfigTokensBinaryAudioAndFinish() async throws {
        let transport = ScriptedCloudTransport()
        let session = SonioxRealtimeProvider(
            transport: transport, finishTimeout: .seconds(1)).makeSession(credential: "sx-secret")
        try await session.start()
        let url = await transport.connectedURL?.absoluteString ?? ""
        XCTAssertEqual(url, "wss://stt-rt.soniox.com/transcribe-websocket")
        let headers = await transport.connectedHeaders
        XCTAssertEqual(headers["Authorization"], "Bearer sx-secret")
        let connection = transport.connection
        await waitUntil { await connection.sentTexts.count == 1 }
        let config = try JSONSerialization.jsonObject(
            with: Data((await connection.sentTexts[0]).utf8)) as? [String: Any]
        XCTAssertEqual(config?["model"] as? String, "stt-rt-v6")
        XCTAssertEqual(config?["audio_format"] as? String, "pcm_s16le")
        XCTAssertEqual(config?["sample_rate"] as? Int, 16_000)
        XCTAssertEqual(config?["num_channels"] as? Int, 1)
        XCTAssertNil(config?["api_key"], "key travels in the Authorization header only")

        let samples: [Float] = [0.5, -0.5]
        try await session.send(audio(samples))
        await waitUntil { await connection.sentBinaries.count == 1 }
        let sentBinary = await connection.sentBinaries[0]
        XCTAssertEqual(Array(sentBinary), PCM16Encoder.encode(audio(samples)))

        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream, limit: 30) }
        await connection.push(.text("{\"tokens\":[{\"text\":\"hel\",\"is_final\":false}]}"))
        await connection.push(.text("{\"tokens\":[{\"text\":\"hello\",\"is_final\":true}]}"))
        try await session.finish()
        await waitUntil { await connection.sentTexts.count == 2 }
        let endFrame = await connection.sentTexts[1]
        XCTAssertEqual(endFrame, "", "graceful end is an empty text frame")
        await connection.push(
            .text("{\"tokens\":[{\"text\":\" world\",\"is_final\":true}],\"finished\":true}"))
        let events = try await collection.value
        XCTAssertTrue(events.contains { $0.text == "hel" && !$0.isFinal })
        XCTAssertEqual(events.last?.text, "hello world")
        XCTAssertEqual(events.last?.isFinal, true)
        await waitUntil { await connection.closeCount >= 1 }
    }

    func testSonioxErrorFrame401MapsToUnauthorized() async throws {
        let transport = ScriptedCloudTransport()
        let session = SonioxRealtimeProvider(
            transport: transport, finishTimeout: .milliseconds(20)).makeSession(credential: "bad")
        try await session.start()
        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream) }
        await transport.connection.push(
            .text("{\"error_code\":401,\"error_type\":\"unauthenticated\",\"error_message\":\"bad key\"}"))
        do {
            _ = try await collection.value
            XCTFail("expected unauthorized")
        } catch {
            XCTAssertEqual(error as? CloudSTTError, .unauthorized)
        }
    }

    // MARK: - xAI

    func testXAISessionWaitsForCreatedPinsRequestAudioDoneAndFinal() async throws {
        let transport = ScriptedCloudTransport()
        let session = XAIRealtimeProvider(
            transport: transport, finishTimeout: .seconds(1)).makeSession(credential: "xai-secret")
        let startTask = Task { try await session.start() }
        await waitUntil { await transport.connectedURL != nil }
        let url = await transport.connectedURL?.absoluteString ?? ""
        XCTAssertTrue(url.hasPrefix("wss://api.grok.com/v1/stt?"))
        for pair in ["model=grok-voice-transcribe-2.0", "sample_rate=16000", "encoding=pcm", "interim_results=true"] {
            XCTAssertTrue(url.contains(pair), "xAI URL missing \(pair): \(url)")
        }
        let headers = await transport.connectedHeaders
        XCTAssertEqual(headers["Authorization"], "Bearer xai-secret")
        let connection = transport.connection
        await connection.push(.text("{\"type\":\"transcript.created\"}"))
        try await startTask.value

        let samples: [Float] = [0.25, -0.25]
        try await session.send(audio(samples))
        await waitUntil { await connection.sentBinaries.count == 1 }
        let sentBinary = await connection.sentBinaries[0]
        XCTAssertEqual(Array(sentBinary), PCM16Encoder.encode(audio(samples)))

        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream, limit: 30) }
        await connection.push(
            .text("{\"type\":\"transcript.partial\",\"text\":\"hel\",\"is_final\":false,\"speech_final\":false}"))
        await connection.push(
            .text("{\"type\":\"transcript.partial\",\"text\":\"hello\",\"is_final\":true,\"speech_final\":false}"))
        try await session.finish()
        await waitUntil { await connection.sentTexts.contains("{\"type\":\"audio.done\"}") }
        await connection.push(
            .text("{\"type\":\"transcript.done\",\"text\":\"hello world\",\"duration\":1.5}"))
        let events = try await collection.value
        XCTAssertTrue(events.contains { $0.text == "hel" && !$0.isFinal })
        XCTAssertEqual(events.last?.text, "hello world")
        XCTAssertEqual(events.last?.isFinal, true)
        await waitUntil { await connection.closeCount >= 1 }
    }

    func testXAIErrorBeforeCreatedFailsStartAsTypedError() async throws {
        let transport = ScriptedCloudTransport()
        let session = XAIRealtimeProvider(
            transport: transport, finishTimeout: .milliseconds(20)).makeSession(credential: "bad")
        let startTask = Task { try await session.start() }
        await waitUntil { await transport.connectedURL != nil }
        await transport.connection.push(
            .text("{\"type\":\"error\",\"message\":\"invalid api key\"}"))
        do {
            try await startTask.value
            XCTFail("expected provider error")
        } catch let error as CloudSTTError {
            guard case .provider(let message) = error else {
                return XCTFail("expected provider error, got \(error)")
            }
            XCTAssertTrue(message.contains("invalid api key"))
        }
    }

    // MARK: - OpenAI

    func testOpenAISessionPinsRealtimeRequestResampleDeltaCommitAndFinal() async throws {
        let transport = ScriptedCloudTransport()
        let session = OpenAIRealtimeProvider(
            transport: transport, finishTimeout: .seconds(1)).makeSession(credential: "oa-secret")
        try await session.start()
        let url = await transport.connectedURL?.absoluteString ?? ""
        XCTAssertEqual(url, "wss://api.openai.com/v1/realtime?intent=transcription")
        let headers = await transport.connectedHeaders
        XCTAssertEqual(headers["Authorization"], "Bearer oa-secret")
        let connection = transport.connection
        await waitUntil { await connection.sentTexts.count == 1 }
        let setup = try JSONSerialization.jsonObject(
            with: Data((await connection.sentTexts[0]).utf8)) as? [String: Any]
        XCTAssertEqual(setup?["type"] as? String, "session.update")
        let sessionObject = setup?["session"] as? [String: Any]
        XCTAssertEqual(sessionObject?["type"] as? String, "transcription")
        let input = ((sessionObject?["audio"] as? [String: Any])?["input"] as? [String: Any])
        let format = input?["format"] as? [String: Any]
        XCTAssertEqual(format?["type"] as? String, "audio/pcm")
        XCTAssertEqual(format?["rate"] as? Int, 24_000)
        let transcription = input?["transcription"] as? [String: Any]
        XCTAssertEqual(transcription?["model"] as? String, "gpt-live-transcribe")
        XCTAssertTrue(input?["turn_detection"] is NSNull)

        let samples: [Float] = [0.25, -0.25]
        try await session.send(audio(samples))
        await waitUntil { await connection.sentTexts.count == 2 }
        let append = try JSONSerialization.jsonObject(
            with: Data((await connection.sentTexts[1]).utf8)) as? [String: Any]
        XCTAssertEqual(append?["type"] as? String, "input_audio_buffer.append")
        let expectedBytes = PCM16Encoder.encode(audio(samples), resampledTo: 24_000)
        XCTAssertEqual(append?["audio"] as? String, Data(expectedBytes).base64EncodedString())

        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream, limit: 30) }
        await connection.push(.text("{\"type\":\"input_audio_buffer.committed\",\"item_id\":\"item_1\"}"))
        await connection.push(
            .text("{\"type\":\"conversation.item.input_audio_transcription.delta\",\"item_id\":\"item_1\",\"delta\":\"Hel\"}"))
        await connection.push(
            .text("{\"type\":\"conversation.item.input_audio_transcription.delta\",\"item_id\":\"item_1\",\"delta\":\"lo\"}"))
        try await session.finish()
        await waitUntil { await connection.sentTexts.contains("{\"type\":\"input_audio_buffer.commit\"}") }
        await connection.push(
            .text("{\"type\":\"conversation.item.input_audio_transcription.completed\",\"item_id\":\"item_1\",\"transcript\":\"Hello world\"}"))
        let events = try await collection.value
        XCTAssertTrue(events.contains { $0.text == "Hel" && !$0.isFinal })
        XCTAssertTrue(events.contains { $0.text == "Hello" && !$0.isFinal })
        XCTAssertEqual(events.last?.text, "Hello world")
        XCTAssertEqual(events.last?.isFinal, true)
        await waitUntil { await connection.closeCount >= 1 }
    }

    // MARK: - Google Gemini

    func testGeminiSessionPinsSetupAudioActivityAndFinal() async throws {
        let transport = ScriptedCloudTransport()
        let session = GoogleGeminiLiveProvider(
            transport: transport, finishTimeout: .seconds(1)).makeSession(credential: "gm-secret")
        let startTask = Task { try await session.start() }
        await waitUntil { await transport.connectedURL != nil }
        let url = await transport.connectedURL?.absoluteString ?? ""
        XCTAssertEqual(
            url,
            "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")
        let headers = await transport.connectedHeaders
        XCTAssertEqual(headers["x-goog-api-key"], "gm-secret")
        let connection = transport.connection
        await waitUntil { await connection.sentTexts.count == 1 }
        let setup = try JSONSerialization.jsonObject(
            with: Data((await connection.sentTexts[0]).utf8)) as? [String: Any]
        let setupBody = setup?["setup"] as? [String: Any]
        XCTAssertEqual(setupBody?["model"] as? String, "models/gemini-transcribe-live-1")
        let vad = (setupBody?["realtimeInputConfig"] as? [String: Any])?["automaticActivityDetection"] as? [String: Any]
        XCTAssertEqual(vad?["disabled"] as? Bool, true)
        await connection.push(.text("{\"setupComplete\":{}}"))
        try await startTask.value
        await waitUntil { await connection.sentTexts.count == 2 }
        let activityStart = try JSONSerialization.jsonObject(
            with: Data((await connection.sentTexts[1]).utf8)) as? [String: Any]
        XCTAssertNotNil(activityStart?["realtimeInput"])

        let samples: [Float] = [0.25, -0.25]
        try await session.send(audio(samples))
        await waitUntil { await connection.sentTexts.count == 3 }
        let audioMessage = try JSONSerialization.jsonObject(
            with: Data((await connection.sentTexts[2]).utf8)) as? [String: Any]
        let realtime = audioMessage?["realtimeInput"] as? [String: Any]
        let audioObject = realtime?["audio"] as? [String: Any]
        XCTAssertEqual(audioObject?["mimeType"] as? String, "audio/pcm;rate=16000")
        XCTAssertEqual(
            audioObject?["data"] as? String,
            Data(PCM16Encoder.encode(audio(samples))).base64EncodedString())

        let stream = session.events
        let collection = Task { try await Self.collectUntilFinal(stream, limit: 30) }
        await connection.push(
            .text("{\"serverContent\":{\"interimInputTranscription\":{\"text\":\"hel\"}}}"))
        await connection.push(
            .text("{\"serverContent\":{\"inputTranscription\":{\"text\":\"hello\"}}}"))
        try await session.finish()
        await waitUntil { await connection.sentTexts.count == 4 }
        let activityEnd = try JSONSerialization.jsonObject(
            with: Data((await connection.sentTexts[3]).utf8)) as? [String: Any]
        XCTAssertNotNil(activityEnd?["realtimeInput"])
        await connection.push(
            .text("{\"serverContent\":{\"inputTranscription\":{\"text\":\"world\"},\"turnComplete\":true}}"))
        let events = try await collection.value
        XCTAssertTrue(events.contains { $0.text == "hel" && !$0.isFinal })
        XCTAssertEqual(events.last?.text, "hello world")
        XCTAssertEqual(events.last?.isFinal, true)
        await waitUntil { await connection.closeCount >= 1 }
    }
}
