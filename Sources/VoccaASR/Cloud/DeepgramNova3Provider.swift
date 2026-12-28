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

/// Deepgram Nova-3 streaming adapter (`byok-cloud-stt` M2): 16 kHz mono PCM16 over WebSocket,
/// `Authorization: Token <key>`, mandatory `mip_opt_out=true`, interim/final `Results` mapped to
/// cumulative partial snapshots + one final, `CloseStream` on key-up.
public struct DeepgramNova3Provider: CloudSTTProvider {
    public let id: CloudSTTProviderID = .deepgram
    private let transport: any CloudSTTTransport
    private let finishTimeout: Duration

    public init(
        transport: any CloudSTTTransport, finishTimeout: Duration = .seconds(2)
    ) {
        self.transport = transport
        self.finishTimeout = finishTimeout
    }

    public func makeSession(credential: String) -> any CloudSTTSession {
        DeepgramNova3Session(
            credential: credential, transport: transport, finishTimeout: finishTimeout)
    }
}

actor DeepgramNova3Session: CloudSTTSession {
    static let endpoint = "wss://api.deepgram.com/v1/listen"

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
        URL(string: endpoint + "?model=nova-3&encoding=linear16&sample_rate=16000&channels=1&interim_results=true&mip_opt_out=true")!
    }

    func start() async throws {
        guard !credential.isEmpty else { throw CloudSTTError.missingCredential }
        do {
            let connection = try await transport.connect(
                url: Self.requestURL(),
                headers: ["Authorization": "Token \(credential)"])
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
            try? await connection.sendText("{\"type\":\"CloseStream\"}")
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
        if let error = object["err_msg"] as? String ?? object["error"] as? String {
            fail(.provider(error))
            return
        }
        guard (object["type"] as? String) == "Results",
            let channel = object["channel"] as? [String: Any],
            let alternatives = channel["alternatives"] as? [[String: Any]],
            let transcript = alternatives.first?["transcript"] as? String
        else { return }
        let isFinal = (object["is_final"] as? Bool) ?? false
        if isFinal {
            committed = Self.join(committed, transcript)
            pending = ""
        } else if !transcript.isEmpty {
            pending = transcript
        }
        let snapshot = Self.join(committed, pending)
        if !snapshot.isEmpty {
            continuation.yield(CloudSTTTranscriptEvent(text: snapshot, isFinal: false))
        }
        if finishing, (object["speech_final"] as? Bool) == true {
            emitFinal()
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
        if first.isEmpty { return second }
        if second.isEmpty { return first }
        return first + " " + second
    }

    private static func map(_ error: Error) -> CloudSTTError {
        if let error = error as? CloudSTTError { return error }
        return .network
    }
}
