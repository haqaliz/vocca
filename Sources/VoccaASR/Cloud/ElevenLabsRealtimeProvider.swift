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

/// ElevenLabs Scribe v3 Live adapter (`byok-cloud-stt` expanded providers): 16 kHz mono PCM16
/// over WebSocket, `xi-api-key` auth, manual commit (`input_audio_chunk` JSON frames), cumulative
/// partial/final snapshots from `partial_transcript` / `committed_transcript`, commit on key-up.
public struct ElevenLabsRealtimeProvider: CloudSTTProvider {
    public let id: CloudSTTProviderID = .elevenLabs
    private let transport: any CloudSTTTransport
    private let finishTimeout: Duration

    public init(transport: any CloudSTTTransport, finishTimeout: Duration = .seconds(2)) {
        self.transport = transport
        self.finishTimeout = finishTimeout
    }

    public func makeSession(credential: String) -> any CloudSTTSession {
        ElevenLabsRealtimeSession(
            credential: credential, transport: transport, finishTimeout: finishTimeout)
    }
}

actor ElevenLabsRealtimeSession: CloudSTTSession {
    static let endpoint = "wss://api.elevenlabs.io/v1/speech-to-text/realtime"

    nonisolated let events: AsyncThrowingStream<CloudSTTTranscriptEvent, Error>
    private let continuation: AsyncThrowingStream<CloudSTTTranscriptEvent, Error>.Continuation
    private let credential: String
    private let transport: any CloudSTTTransport
    private let finishTimeout: Duration

    private var connection: (any CloudSTTConnection)?
    private var receiveTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var ended = false
    private var finishing = false
    private var committed = ""
    private var pending = ""

    init(credential: String, transport: any CloudSTTTransport, finishTimeout: Duration) {
        self.credential = credential
        self.transport = transport
        self.finishTimeout = finishTimeout
        (self.events, self.continuation) = AsyncThrowingStream.makeStream()
    }

    static func requestURL() -> URL {
        URL(
            string: endpoint
                + "?model_id=scribe_v3_live&audio_format=pcm_16000&commit_strategy=manual")!
    }

    static func audioMessage(base64: String, commit: Bool) -> String {
        "{\"message_type\":\"input_audio_chunk\",\"audio_base_64\":\"\(base64)\","
            + "\"commit\":\(commit ? "true" : "false"),\"sample_rate\":16000}"
    }

    func start() async throws {
        guard !credential.isEmpty else { throw CloudSTTError.missingCredential }
        do {
            let connection = try await transport.connect(
                url: Self.requestURL(), headers: ["xi-api-key": credential])
            self.connection = connection
            receiveTask = Task { await self.receiveLoop(connection) }
        } catch {
            throw Self.map(error)
        }
    }

    func send(_ audio: AudioBuffer) async throws {
        guard let connection else { throw CloudSTTError.network }
        let base64 = Data(PCM16Encoder.encode(audio)).base64EncodedString()
        do {
            try await connection.sendText(Self.audioMessage(base64: base64, commit: false))
        } catch {
            throw Self.map(error)
        }
    }

    func finish() async throws {
        guard !ended, !finishing else { return }
        finishing = true
        if let connection {
            try? await connection.sendText(Self.audioMessage(base64: "", commit: true))
            timeoutTask = Task {
                try? await Task.sleep(for: self.finishTimeout)
                await self.timeoutReached()
            }
        } else {
            emitFinal()
        }
    }

    func cancel() async {
        guard !ended else { return }
        ended = true
        receiveTask?.cancel()
        timeoutTask?.cancel()
        await connection?.close()
        connection = nil
        continuation.finish()
    }

    private func timeoutReached() async {
        guard !ended else { return }
        await connection?.close()
        emitFinal()
    }

    private func receiveLoop(_ connection: any CloudSTTConnection) async {
        while !Task.isCancelled, !ended {
            do {
                guard let frame = try await connection.receive() else {
                    emitFinal()
                    return
                }
                if case .text(let text) = frame { handle(text) }
            } catch {
                if Task.isCancelled { return }
                fail(Self.map(error))
                return
            }
        }
    }

    private func handle(_ text: String) {
        guard !ended, let data = text.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        guard let messageType = object["message_type"] as? String else {
            if let error = object["error"] as? String { fail(.provider(error)) }
            return
        }
        switch messageType {
        case "session_started":
            return
        case "partial_transcript":
            guard let partial = object["text"] as? String, !partial.isEmpty else { return }
            pending = partial
            let snapshot = Self.join(committed, pending)
            if !snapshot.isEmpty {
                continuation.yield(CloudSTTTranscriptEvent(text: snapshot, isFinal: false))
            }
        case "committed_transcript", "committed_transcript_with_timestamps":
            if let text = object["text"] as? String, !text.isEmpty {
                committed = Self.join(committed, text)
            }
            pending = ""
            if finishing {
                emitFinal()
            } else if !committed.isEmpty {
                continuation.yield(CloudSTTTranscriptEvent(text: committed, isFinal: false))
            }
        case "auth_error":
            fail(.unauthorized)
        case "error", "quota_exceeded", "commit_throttled", "unaccepted_terms", "rate_limited",
            "queue_overflow", "resource_exhausted", "session_time_limit_exceeded", "input_error",
            "invalid_request", "chunk_size_exceeded", "insufficient_audio_activity",
            "transcriber_error":
            fail(.provider((object["error"] as? String) ?? messageType))
        default:
            return
        }
    }

    private func emitFinal() {
        guard !ended else { return }
        ended = true
        timeoutTask?.cancel()
        let final = Self.join(committed, pending)
        continuation.yield(CloudSTTTranscriptEvent(text: final, isFinal: true))
        continuation.finish()
        Task { await self.connection?.close() }
    }

    private func fail(_ error: CloudSTTError) {
        guard !ended else { return }
        ended = true
        timeoutTask?.cancel()
        continuation.finish(throwing: error)
        Task { await self.connection?.close() }
    }

    private static func join(_ first: String, _ second: String) -> String {
        let a = first.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = second.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a + " " + b
    }

    private static func map(_ error: Error) -> CloudSTTError {
        if let error = error as? CloudSTTError { return error }
        return .network
    }
}
