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

/// xAI Grok Voice Transcribe 2.0 adapter (`byok-cloud-stt` expanded providers): 16 kHz raw
/// PCM16 binary frames, query-parameter configuration, Bearer auth, waits for `transcript.created`
/// before audio, cumulative partial snapshots, `audio.done` on key-up, `transcript.done` final.
public struct XAIRealtimeProvider: CloudSTTProvider {
    public let id: CloudSTTProviderID = .xAI
    private let transport: any CloudSTTTransport
    private let finishTimeout: Duration

    public init(transport: any CloudSTTTransport, finishTimeout: Duration = .seconds(2)) {
        self.transport = transport
        self.finishTimeout = finishTimeout
    }

    public func makeSession(credential: String) -> any CloudSTTSession {
        XAIRealtimeSession(
            credential: credential, transport: transport, finishTimeout: finishTimeout)
    }
}

actor XAIRealtimeSession: CloudSTTSession {
    static let endpoint = "wss://api.grok.com/v1/stt"
    static let audioDoneMessage = "{\"type\":\"audio.done\"}"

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
    private var ready = false
    private var readyError: CloudSTTError?
    private var readyWaiter: CheckedContinuation<Void, Error>?
    private var committed = ""
    private var latest = ""

    init(credential: String, transport: any CloudSTTTransport, finishTimeout: Duration) {
        self.credential = credential
        self.transport = transport
        self.finishTimeout = finishTimeout
        (self.events, self.continuation) = AsyncThrowingStream.makeStream()
    }

    static func requestURL() -> URL {
        URL(
            string: endpoint
                + "?model=grok-voice-transcribe-2.0&sample_rate=16000&encoding=pcm"
                + "&interim_results=true&endpointing=400")!
    }

    func start() async throws {
        guard !credential.isEmpty else { throw CloudSTTError.missingCredential }
        do {
            let connection = try await transport.connect(
                url: Self.requestURL(), headers: ["Authorization": "Bearer \(credential)"])
            self.connection = connection
            receiveTask = Task { await self.receiveLoop(connection) }
            try await waitForReady()
        } catch {
            receiveTask?.cancel()
            await connection?.close()
            connection = nil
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
            try? await connection.sendText(Self.audioDoneMessage)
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
        resumeReady(throwing: .cancelled)
        await connection?.close()
        connection = nil
        continuation.finish()
    }

    private func waitForReady() async throws {
        if let readyError { throw readyError }
        if ready { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            readyWaiter = continuation
        }
    }

    private func markReady() {
        ready = true
        if let waiter = readyWaiter {
            readyWaiter = nil
            waiter.resume()
        }
    }

    private func resumeReady(throwing error: CloudSTTError) {
        readyError = error
        if let waiter = readyWaiter {
            readyWaiter = nil
            waiter.resume(throwing: error)
        }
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
        case "transcript.created":
            markReady()
        case "transcript.partial":
            let partial = (object["text"] as? String) ?? ""
            let isFinal = (object["is_final"] as? Bool) ?? false
            let speechFinal = (object["speech_final"] as? Bool) ?? false
            if isFinal && speechFinal {
                committed = Self.join(committed, partial)
                latest = ""
                if !committed.isEmpty {
                    continuation.yield(CloudSTTTranscriptEvent(text: committed, isFinal: false))
                }
            } else {
                latest = partial
                let snapshot = Self.join(committed, latest)
                if !snapshot.isEmpty {
                    continuation.yield(CloudSTTTranscriptEvent(text: snapshot, isFinal: false))
                }
            }
        case "transcript.done":
            let done = (object["text"] as? String) ?? ""
            emitFinal(final: done.isEmpty ? Self.join(committed, latest) : done)
        case "error":
            fail(.provider((object["message"] as? String) ?? "xAI error"))
        default:
            return
        }
    }

    private func emitFinal(final explicit: String? = nil) {
        guard !ended else { return }
        ended = true
        timeoutTask?.cancel()
        let final = explicit ?? Self.join(committed, latest)
        continuation.yield(CloudSTTTranscriptEvent(text: final, isFinal: true))
        continuation.finish()
        Task { await self.connection?.close() }
    }

    private func fail(_ error: CloudSTTError) {
        guard !ended else { return }
        ended = true
        timeoutTask?.cancel()
        resumeReady(throwing: error)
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
