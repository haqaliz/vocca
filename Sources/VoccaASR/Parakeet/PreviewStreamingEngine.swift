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

import OSLog
import VoccaCore

/// A selected engine paired with a fast streaming preview engine (`live-partials` direct-input
/// follow-up): when the preview engine is present and prepares successfully, `stream(_:)`
/// forwards the preview engine's partials as they arrive (word-level cadence), buffers the same
/// audio, and produces the final transcript through the selected engine's `transcribe(_:)`.
///
/// The selected engine remains the identity, the attribution and the final answer. If the preview
/// engine is absent or fails to prepare, `stream(_:)` falls back to the selected engine's own
/// streaming implementation byte-for-byte — callers never branch on which mode is active.
public actor PreviewStreamingEngine: ASREngine, EngineRewarmable {
    private static let logger = Logger(subsystem: "dev.vocca.Vocca", category: "preview")
    private let finalEngine: any ASREngine
    private let previewEngine: (any ASREngine)?
    private var previewReady = false
    private var previewPrepareTask: Task<Void, Never>?

    public nonisolated let identity: EngineIdentity
    public nonisolated var supportsStreaming: Bool { true }

    public init(finalEngine: any ASREngine, previewEngine: (any ASREngine)?) {
        self.finalEngine = finalEngine
        self.previewEngine = previewEngine
        self.identity = finalEngine.identity
    }

    public func prepare() async throws {
        try await finalEngine.prepare()
        guard let previewEngine, previewPrepareTask == nil else { return }
        // Load the preview model off the launch-readiness path: the selected engine is ready
        // as soon as its own prepare returns, and a dictation starting mid-load awaits this
        // task in `runStream`. A preview load failure keeps the engine on its own stream.
        previewPrepareTask = Task {
            do {
                try await previewEngine.prepare()
                previewReady = true
                Self.logger.info("preview model ready")
            } catch {
                previewReady = false
                Self.logger.error(
                    "preview model failed to prepare: \(String(describing: error), privacy: .public)")
            }
        }
    }

    public func rewarm() async throws {
        if let rewarmable = finalEngine as? any EngineRewarmable {
            try await rewarmable.rewarm()
        }
        if let previewEngine, let previewRewarmable = previewEngine as? any EngineRewarmable {
            if let previewPrepareTask {
                await previewPrepareTask.value
            }
            do {
                try await previewRewarmable.rewarm()
                previewReady = true
            } catch {
                previewReady = false
            }
        }
    }

    public func transcribe(_ buffer: AudioBuffer) async throws -> Transcript {
        try await finalEngine.transcribe(buffer)
    }

    public nonisolated func stream(
        _ chunks: AsyncStream<AudioBuffer>
    ) -> AsyncThrowingStream<Transcript, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { await self.runStream(chunks, continuation: continuation) }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func runStream(
        _ chunks: AsyncStream<AudioBuffer>,
        continuation: AsyncThrowingStream<Transcript, Error>.Continuation
    ) async {
        if let previewPrepareTask {
            await previewPrepareTask.value
        }
        guard let previewEngine, previewReady else {
            Self.logger.info("preview not ready; using selected engine stream")
            await forwardFinalStream(chunks, continuation: continuation)
            return
        }
        await runWithPreview(previewEngine, chunks: chunks, continuation: continuation)
    }

    private func forwardFinalStream(
        _ chunks: AsyncStream<AudioBuffer>,
        continuation: AsyncThrowingStream<Transcript, Error>.Continuation
    ) async {
        do {
            for try await transcript in finalEngine.stream(chunks) {
                guard !Task.isCancelled else {
                    continuation.finish(throwing: CancellationError())
                    return
                }
                continuation.yield(transcript)
            }
            continuation.finish()
        } catch is CancellationError {
            continuation.finish(throwing: CancellationError())
        } catch {
            continuation.finish(throwing: error)
        }
    }

    private func runWithPreview(
        _ previewEngine: any ASREngine,
        chunks: AsyncStream<AudioBuffer>,
        continuation: AsyncThrowingStream<Transcript, Error>.Continuation
    ) async {
        var previewContinuation: AsyncStream<AudioBuffer>.Continuation!
        let previewChunks = AsyncStream<AudioBuffer> { previewContinuation = $0 }
        let identity = self.identity
        let partialCounter = PartialCounter()
        let previewTask = Task {
            do {
                for try await transcript in previewEngine.stream(previewChunks) {
                    guard !Task.isCancelled else { break }
                    if !transcript.isFinal, !transcript.text.isEmpty {
                        await partialCounter.increment()
                        continuation.yield(
                            Transcript(
                                text: transcript.text, segments: [], engine: identity,
                                isFinal: false, audioDuration: 0))
                    }
                }
            } catch {
                // Preview failures never fail the session; the selected engine's final still
                // arrives from the buffered audio below.
            }
        }

        var samples: [Float] = []
        var lastMissing = 0
        for await chunk in chunks {
            guard !Task.isCancelled else {
                previewContinuation.finish()
                previewTask.cancel()
                continuation.finish(throwing: CancellationError())
                return
            }
            samples.append(contentsOf: chunk.samples)
            lastMissing = chunk.missingSampleCount
            previewContinuation.yield(chunk)
        }
        previewContinuation.finish()
        guard !Task.isCancelled else {
            previewTask.cancel()
            continuation.finish(throwing: CancellationError())
            return
        }

        // Let the preview drain before the final so no partial can land after the final.
        await previewTask.value
        let partials = await partialCounter.value
        Self.logger.info("preview streaming finished partials=\(partials, privacy: .public)")
        guard !Task.isCancelled else {
            continuation.finish(throwing: CancellationError())
            return
        }
        let buffer = AudioBuffer(
            samples: samples, sampleRate: AudioBuffer.interchangeSampleRate,
            missingSampleCount: lastMissing)
        do {
            let final = try await finalEngine.transcribe(buffer)
            guard !Task.isCancelled else {
                continuation.finish(throwing: CancellationError())
                return
            }
            continuation.yield(final)
            continuation.finish()
        } catch is CancellationError {
            continuation.finish(throwing: CancellationError())
        } catch {
            continuation.finish(throwing: error)
        }
    }
}

private actor PartialCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}
