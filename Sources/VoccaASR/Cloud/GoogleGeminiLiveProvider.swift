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

/// Google Gemini Transcribe Live 1 adapter (`byok-cloud-stt` expanded providers): Gemini Live
/// WebSocket with `x-goog-api-key` auth, manual activity start/end for push-to-talk, 16 kHz raw
/// PCM16 JSON audio frames, interim + finalized input transcription mapping.
public struct GoogleGeminiLiveProvider: CloudSTTProvider {
    public let id: CloudSTTProviderID = .google
    private let transport: any CloudSTTTransport
    private let finishTimeout: Duration

    public init(transport: any CloudSTTTransport, finishTimeout: Duration = .seconds(2)) {
        self.transport = transport
        self.finishTimeout = finishTimeout
    }

    public func makeSession(credential: String) -> any CloudSTTSession {
        GoogleGeminiLiveSession(
            credential: credential, transport: transport, finishTimeout: finishTimeout)
    }
}

actor GoogleGeminiLiveSession: CloudSTTSession {
    static let endpoint =
        "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"
    static let setupMessage =
        "{\"setup\":{\"model\":\"models/gemini-transcribe-live-1\","
        + "\"generationConfig\":{\"responseModalities\":[\"TEXT\"]},"
        + "\"realtimeInputConfig\":{\"automaticActivityDetection\":{\"disabled\":true}},"
        + "\"inputAudioTranscription\":{\"languageCodes\":[]}}}"
    static let activityStartMessage = "{\"realtimeInput\":{\"activityStart\":{}}}"
    static let activityEndMessage = "{\"realtimeInput\":{\"activityEnd\":{}}}"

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
    private var setupComplete = false
    private var setupError: CloudSTTError?
    private var setupWaiter: CheckedContinuation<Void, Error>?
    private var committed = ""
    private var interim = ""

    init(credential: String, transport: any CloudSTTTransport, finishTimeout: Duration) {
        self.credential = credential
        self.transport = transport
        self.finishTimeout = finishTimeout
        (self.events, self.continuation) = AsyncThrowingStream.makeStream()
    }

    static func requestURL() -> URL {
        URL(string: endpoint)!
    }

    static func audioMessage(base64: String) -> String {
        "{\"realtimeInput\":{\"audio\":{\"data\":\"\(base64)\","
            + "\"mimeType\":\"audio/pcm;rate=16000\"}}}"
    }

    func start() async throws {
        guard !credential.isEmpty else { throw CloudSTTError.missingCredential }
        do {
            let connection = try await transport.connect(
                url: Self.requestURL(), headers: ["x-goog-api-key": credential])
            self.connection = connection
            receiveTask = Task { await self.receiveLoop(connection) }
            try await connection.sendText(Self.setupMessage)
            try await waitForSetup()
            try await connection.sendText(Self.activityStartMessage)
        } catch {
            receiveTask?.cancel()
            await connection?.close()
            connection = nil
            throw Self.map(error)
        }
    }

    func send(_ audio: AudioBuffer) async throws {
        guard let connection else { throw CloudSTTError.network }
        let base64 = Data(PCM16Encoder.encode(audio)).base64EncodedString()
        do {
            try await connection.sendText(Self.audioMessage(base64: base64))
        } catch {
            throw Self.map(error)
        }
    }

    func finish() async throws {
        guard !ended, !finishing else { return }
        finishing = true
        if let connection {
            try? await connection.sendText(Self.activityEndMessage)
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
        resumeSetup(throwing: .cancelled)
        await connection?.close()
        connection = nil
        continuation.finish()
    }

    private func waitForSetup() async throws {
        if let setupError { throw setupError }
        if setupComplete { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            setupWaiter = continuation
        }
    }

    private func markSetupComplete() {
        setupComplete = true
        if let waiter = setupWaiter {
            setupWaiter = nil
            waiter.resume()
        }
    }

    private func resumeSetup(throwing error: CloudSTTError) {
        setupError = error
        if let waiter = setupWaiter {
            setupWaiter = nil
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
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return }
        if object["setupComplete"] != nil {
            markSetupComplete()
            return
        }
        if let error = object["error"] as? [String: Any] {
            fail(.provider((error["message"] as? String) ?? "Gemini error"))
            return
        }
        guard let content = object["serverContent"] as? [String: Any] else { return }
        if let finalized = content["inputTranscription"] as? [String: Any] {
            let piece = (finalized["text"] as? String) ?? ""
            committed = Self.join(committed, piece)
            interim = ""
            if !committed.isEmpty {
                continuation.yield(CloudSTTTranscriptEvent(text: committed, isFinal: false))
            }
        } else if let partial = content["interimInputTranscription"] as? [String: Any] {
            let piece = (partial["text"] as? String) ?? ""
            if !piece.isEmpty {
                interim = piece
                let snapshot = Self.join(committed, interim)
                if !snapshot.isEmpty {
                    continuation.yield(CloudSTTTranscriptEvent(text: snapshot, isFinal: false))
                }
            }
        }
        if finishIfTurnComplete(content) { return }
    }

    private func finishIfTurnComplete(_ content: [String: Any]) -> Bool {
        let turnComplete = (content["turnComplete"] as? Bool) ?? false
        let generationComplete = (content["generationComplete"] as? Bool) ?? false
        guard finishing, turnComplete || generationComplete else { return false }
        emitFinal()
        return true
    }

    private func emitFinal() {
        guard !ended else { return }
        ended = true
        timeoutTask?.cancel()
        let final = Self.join(committed, interim)
        continuation.yield(CloudSTTTranscriptEvent(text: final, isFinal: true))
        continuation.finish()
        Task { await self.connection?.close() }
    }

    private func fail(_ error: CloudSTTError) {
        guard !ended else { return }
        ended = true
        timeoutTask?.cancel()
        resumeSetup(throwing: error)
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
