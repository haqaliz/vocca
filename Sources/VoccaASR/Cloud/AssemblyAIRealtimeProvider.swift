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

/// AssemblyAI STT-3.7 Realtime adapter (`byok-cloud-stt` M2): 16 kHz mono PCM16 over WebSocket,
/// raw `Authorization: <key>` header, `Turn` events mapped to cumulative partials + one final,
/// `Terminate` on key-up, and an immediate close (session-duration billing).
public struct AssemblyAIRealtimeProvider: CloudSTTProvider {
    public let id: CloudSTTProviderID = .assemblyAI
    private let transport: any CloudSTTTransport
    private let finishTimeout: Duration

    public init(
        transport: any CloudSTTTransport, finishTimeout: Duration = .seconds(2)
    ) {
        self.transport = transport
        self.finishTimeout = finishTimeout
    }

    public func makeSession(credential: String) -> any CloudSTTSession {
        AssemblyAIRealtimeSession(
            credential: credential, transport: transport, finishTimeout: finishTimeout)
    }
}

actor AssemblyAIRealtimeSession: CloudSTTSession {
    static let endpoint = "wss://streaming.assemblyai.com/v3/ws"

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
    private var finalized: [String] = []
    private var active = ""

    init(credential: String, transport: any CloudSTTTransport, finishTimeout: Duration) {
        self.credential = credential
        self.transport = transport
        self.finishTimeout = finishTimeout
        (self.events, self.continuation) = AsyncThrowingStream.makeStream()
    }

    static func requestURL() -> URL {
        URL(string: endpoint + "?sample_rate=16000")!
    }

    func start() async throws {
        guard !credential.isEmpty else { throw CloudSTTError.missingCredential }
        do {
            let connection = try await transport.connect(
                url: Self.requestURL(), headers: ["Authorization": credential])
            self.connection = connection
            receiveTask = Task { await self.receiveLoop(connection) }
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
            try? await connection.sendText("{\"type\":\"Terminate\"}")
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
                if case .text(let text) = frame {
                    handle(text)
                }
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
        if let error = object["error"] as? String {
            fail(.provider(error))
            return
        }
        guard (object["type"] as? String) == "Turn" else { return }
        let transcript = (object["transcript"] as? String) ?? ""
        let endOfTurn = (object["end_of_turn"] as? Bool) ?? false
        if endOfTurn {
            if !transcript.isEmpty { finalized.append(transcript) }
            active = ""
        } else {
            active = transcript
        }
        let snapshot = Self.join(finalized + (active.isEmpty ? [] : [active]))
        if !snapshot.isEmpty {
            continuation.yield(CloudSTTTranscriptEvent(text: snapshot, isFinal: false))
        }
    }

    private func emitFinal() {
        guard !ended else { return }
        ended = true
        timeoutTask?.cancel()
        continuation.yield(
            CloudSTTTranscriptEvent(
                text: Self.join(finalized + (active.isEmpty ? [] : [active])), isFinal: true))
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

    private static func join(_ parts: [String]) -> String {
        parts.filter { !$0.isEmpty }.joined(separator: " ")
    }

    private static func map(_ error: Error) -> CloudSTTError {
        if let error = error as? CloudSTTError { return error }
        return .network
    }
}
