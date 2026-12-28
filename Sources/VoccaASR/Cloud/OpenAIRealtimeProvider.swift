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

/// OpenAI `gpt-live-transcribe` adapter (`byok-cloud-stt` expanded providers): Realtime
/// transcription WebSocket at 24 kHz PCM16 (resampled from Vocca's 16 kHz buffer), manual
/// `input_audio_buffer.append` + `commit`, Bearer auth, delta/completed transcript mapping.
public struct OpenAIRealtimeProvider: CloudSTTProvider {
    public let id: CloudSTTProviderID = .openAI
    private let transport: any CloudSTTTransport
    private let finishTimeout: Duration

    public init(transport: any CloudSTTTransport, finishTimeout: Duration = .seconds(2)) {
        self.transport = transport
        self.finishTimeout = finishTimeout
    }

    public func makeSession(credential: String) -> any CloudSTTSession {
        OpenAIRealtimeSession(
            credential: credential, transport: transport, finishTimeout: finishTimeout)
    }
}

actor OpenAIRealtimeSession: CloudSTTSession {
    static let endpoint = "wss://api.openai.com/v1/realtime?intent=transcription"
    static let sessionUpdateMessage =
        "{\"type\":\"session.update\",\"session\":{\"type\":\"transcription\",\"audio\":"
        + "{\"input\":{\"format\":{\"type\":\"audio/pcm\",\"rate\":24000},"
        + "\"transcription\":{\"model\":\"gpt-live-transcribe\"},\"turn_detection\":null}}}}"
    static let commitMessage = "{\"type\":\"input_audio_buffer.commit\"}"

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
    private var activeItemID: String?
    private var finalText: String?
    private var deltasByItem: [String: String] = [:]

    init(credential: String, transport: any CloudSTTTransport, finishTimeout: Duration) {
        self.credential = credential
        self.transport = transport
        self.finishTimeout = finishTimeout
        (self.events, self.continuation) = AsyncThrowingStream.makeStream()
    }

    static func requestURL() -> URL {
        URL(string: endpoint)!
    }

    static func appendMessage(base64: String) -> String {
        "{\"type\":\"input_audio_buffer.append\",\"audio\":\"\(base64)\"}"
    }

    func start() async throws {
        guard !credential.isEmpty else { throw CloudSTTError.missingCredential }
        do {
            let connection = try await transport.connect(
                url: Self.requestURL(), headers: ["Authorization": "Bearer \(credential)"])
            self.connection = connection
            receiveTask = Task { await self.receiveLoop(connection) }
            try await connection.sendText(Self.sessionUpdateMessage)
        } catch {
            throw Self.map(error)
        }
    }

    func send(_ audio: AudioBuffer) async throws {
        guard let connection else { throw CloudSTTError.network }
        let bytes = PCM16Encoder.encode(audio, resampledTo: 24_000)
        let base64 = Data(bytes).base64EncodedString()
        do {
            try await connection.sendText(Self.appendMessage(base64: base64))
        } catch {
            throw Self.map(error)
        }
    }

    func finish() async throws {
        guard !ended, !finishing else { return }
        finishing = true
        if let connection {
            try? await connection.sendText(Self.commitMessage)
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
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let type = object["type"] as? String
        else { return }
        switch type {
        case "input_audio_buffer.committed":
            if let itemID = object["item_id"] as? String {
                activeItemID = itemID
                let snapshot = deltasByItem[itemID] ?? ""
                if !snapshot.isEmpty {
                    continuation.yield(CloudSTTTranscriptEvent(text: snapshot, isFinal: false))
                }
            }
        case "conversation.item.input_audio_transcription.delta":
            let delta = (object["delta"] as? String) ?? ""
            guard !delta.isEmpty else { return }
            let itemID = (object["item_id"] as? String) ?? ""
            deltasByItem[itemID, default: ""] += delta
            if activeItemID == nil { activeItemID = itemID }
            if itemID == activeItemID, let snapshot = deltasByItem[itemID], !snapshot.isEmpty {
                continuation.yield(CloudSTTTranscriptEvent(text: snapshot, isFinal: false))
            }
        case "conversation.item.input_audio_transcription.completed":
            let itemID = (object["item_id"] as? String) ?? activeItemID ?? ""
            if activeItemID == nil { activeItemID = itemID }
            if itemID == activeItemID {
                finalText = (object["transcript"] as? String) ?? ""
                if finishing { emitFinal() }
            }
        case "conversation.item.input_audio_transcription.failed":
            let error = object["error"] as? [String: Any]
            fail(.provider((error?["message"] as? String) ?? "OpenAI transcription failed"))
        case "error":
            let error = object["error"] as? [String: Any]
            fail(.provider((error?["message"] as? String) ?? "OpenAI error"))
        default:
            return
        }
    }

    private func emitFinal() {
        guard !ended else { return }
        ended = true
        timeoutTask?.cancel()
        let final = finalText ?? (activeItemID.flatMap { deltasByItem[$0] } ?? "")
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

    private static func map(_ error: Error) -> CloudSTTError {
        if let error = error as? CloudSTTError { return error }
        return .network
    }
}
