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

/// Soniox real-time STT adapter (`byok-cloud-stt` expanded providers): `stt-rt-v6`,
/// `pcm_s16le` 16 kHz binary audio, `Authorization: Bearer <key>`, token-level final/non-final
/// results normalized to cumulative snapshots, graceful empty-frame finish.
public struct SonioxRealtimeProvider: CloudSTTProvider {
    public let id: CloudSTTProviderID = .soniox
    private let transport: any CloudSTTTransport
    private let finishTimeout: Duration

    public init(transport: any CloudSTTTransport, finishTimeout: Duration = .seconds(2)) {
        self.transport = transport
        self.finishTimeout = finishTimeout
    }

    public func makeSession(credential: String) -> any CloudSTTSession {
        SonioxRealtimeSession(
            credential: credential, transport: transport, finishTimeout: finishTimeout)
    }
}

actor SonioxRealtimeSession: CloudSTTSession {
    static let endpoint = "wss://stt-rt.soniox.com/transcribe-websocket"
    static let startMessage =
        "{\"model\":\"stt-rt-v6\",\"audio_format\":\"pcm_s16le\",\"sample_rate\":16000,"
        + "\"num_channels\":1,\"enable_endpoint_detection\":true}"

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
    private var finalText = ""
    private var nonFinalText = ""

    init(credential: String, transport: any CloudSTTTransport, finishTimeout: Duration) {
        self.credential = credential
        self.transport = transport
        self.finishTimeout = finishTimeout
        (self.events, self.continuation) = AsyncThrowingStream.makeStream()
    }

    static func requestURL() -> URL {
        URL(string: endpoint)!
    }

    func start() async throws {
        guard !credential.isEmpty else { throw CloudSTTError.missingCredential }
        do {
            let connection = try await transport.connect(
                url: Self.requestURL(), headers: ["Authorization": "Bearer \(credential)"])
            self.connection = connection
            receiveTask = Task { await self.receiveLoop(connection) }
            try await connection.sendText(Self.startMessage)
        } catch {
            throw Self.map(error)
        }
    }

    func send(_ audio: AudioBuffer) async throws {
        guard let connection else { throw CloudSTTError.network }
        do {
            try await connection.sendBinary(Data(PCM16Encoder.encode(audio)))
        } catch {
            throw Self.map(error)
        }
    }

    func finish() async throws {
        guard !ended, !finishing else { return }
        finishing = true
        if let connection {
            try? await connection.sendText("")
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
        if let code = object["error_code"] as? Int {
            if code == 401 || code == 403 {
                fail(.unauthorized)
            } else if code == 408 {
                fail(.timeout)
            } else {
                fail(
                    .provider(
                        (object["error_message"] as? String)
                            ?? (object["error_type"] as? String) ?? "Soniox error \(code)"))
            }
            return
        }
        if let tokens = object["tokens"] as? [[String: Any]] {
            var nonFinal = ""
            for token in tokens {
                let piece = (token["text"] as? String) ?? ""
                if (token["is_final"] as? Bool) == true {
                    finalText += piece
                } else {
                    nonFinal += piece
                }
            }
            nonFinalText = nonFinal
            let snapshot = finalText + nonFinalText
            if !snapshot.isEmpty {
                continuation.yield(CloudSTTTranscriptEvent(text: snapshot, isFinal: false))
            }
        }
        if (object["finished"] as? Bool) == true {
            emitFinal()
        }
    }

    private func emitFinal() {
        guard !ended else { return }
        ended = true
        timeoutTask?.cancel()
        let final = finalText + nonFinalText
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
