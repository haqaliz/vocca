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

/// The seam between ``StreamingCandidateEngine`` and FluidAudio's streaming managers.
///
/// Keeping this protocol above the adapter means the seam contract (partials then exactly one
/// final, below-minimum empty final, cancellation, error attribution) is headless-testable over
/// a scripted driver, while the real SDK/AVFoundation translation stays in
/// ``FluidStreamingDriverFactory`` — the one new permitted file for both confinement lints.
protocol StreamingCandidateDriver: Actor {
    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async
    func reset() async throws
    func appendAudio(_ buffer: VoccaCore.AudioBuffer) async throws
    func processBufferedAudio() async throws
    func finish() async throws -> String
}

/// The evaluation candidate engine: an `ASREngine` over a FluidAudio native streaming manager.
///
/// The manager is loaded from the Vocca-managed model directory (never downloading: the SDK's
/// offline mode is set by the driver factory before any manager construction). One manager
/// serves the engine's lifetime across sessions via `reset()`, and `stream(_:)` maps its
/// partial callbacks into `Transcript.isFinal == false` values followed by exactly one final.
public actor StreamingCandidateEngine: ASREngine, EngineRewarmable {

    /// Which candidate variant this engine wraps.
    public nonisolated let candidate: StreamingCandidate

    public nonisolated var identity: EngineIdentity { candidate.identity }

    public nonisolated var supportsStreaming: Bool { true }

    private let store: ModelStore?
    private let manifest: ModelManifest?
    private let transport: (any ModelTransport)?
    private let loadDirectory: URL?
    private let clock: any MonotonicClock
    private let timing: EngineTiming
    private let driverLoader:
        @Sendable (StreamingCandidate, URL) async throws -> any StreamingCandidateDriver

    private var driver: (any StreamingCandidateDriver)?
    private var loadState = ParakeetLoadState()
    private var rewarmInFlight: Task<Void, Error>?
    private var transcribedSinceLoad = false

    /// Store-backed initializer: the same provisioning contract as ``ParakeetEngine``.
    public init(
        candidate: StreamingCandidate,
        store: ModelStore,
        manifest: ModelManifest,
        transport: any ModelTransport,
        clock: any MonotonicClock,
        timing: EngineTiming = EngineTiming()
    ) {
        self.candidate = candidate
        self.store = store
        self.manifest = manifest
        self.transport = transport
        self.loadDirectory = nil
        self.clock = clock
        self.timing = timing
        self.driverLoader = FluidStreamingDriverFactory.load
    }

    /// Directory-backed initializer for the env-gated evaluation harness: loads the SDK bundle
    /// from `loadDirectory` directly, without a store/manifest.
    public init(
        candidate: StreamingCandidate,
        loadDirectory: URL,
        clock: any MonotonicClock,
        timing: EngineTiming = EngineTiming()
    ) {
        self.candidate = candidate
        self.store = nil
        self.manifest = nil
        self.transport = nil
        self.loadDirectory = loadDirectory
        self.clock = clock
        self.timing = timing
        self.driverLoader = FluidStreamingDriverFactory.load
    }

    /// Test seam: inject a scripted driver so the seam contract is headless-testable.
    init(
        candidate: StreamingCandidate,
        loadDirectory: URL,
        clock: any MonotonicClock,
        timing: EngineTiming,
        driverLoader: @escaping @Sendable (StreamingCandidate, URL) async throws -> any StreamingCandidateDriver
    ) {
        self.candidate = candidate
        self.store = nil
        self.manifest = nil
        self.transport = nil
        self.loadDirectory = loadDirectory
        self.clock = clock
        self.timing = timing
        self.driverLoader = driverLoader
    }

    /// The directory the SDK loads the model bundle from.
    private func resolvedLoadDirectory() async throws -> URL {
        if let loadDirectory { return loadDirectory }
        guard let store, let manifest, let transport else {
            throw VoccaError.modelUnavailable(
                identity, reason: "no model directory, store, or manifest was configured")
        }
        try await store.downloadIfMissing(manifest: manifest, transport: transport)
        return await store.baseURL(for: manifest.engineID, version: manifest.version)
            .appendingPathComponent(manifest.sdkDirectory ?? identity.id, isDirectory: true)
    }

    public func prepare() async throws {
        guard !loadState.hasLoaded else { return }
        loadState.beginAttempt()
        let start = clock.now
        do {
            let directory = try await resolvedLoadDirectory()
            let loaded = try await driverLoader(candidate, directory)
            self.driver = loaded
            loadState.complete()
            await timing.record(.coldLoad, elapsed: clock.now - start)
        } catch {
            loadState.fail()
            throw VoccaError.modelUnavailable(
                identity,
                reason: "the streaming model could not be loaded: \(error)")
        }
    }

    public func rewarm() async throws {
        guard loadState.hasLoaded else {
            throw VoccaError.modelUnavailable(
                identity, reason: "the model is not loaded; call prepare() first")
        }
        let task = Task { try await self.performRewarm() }
        rewarmInFlight = task
        defer { rewarmInFlight = nil }
        try await task.value
    }

    private func performRewarm() async throws {
        loadState.beginAttempt()
        let start = clock.now
        do {
            let directory = try await resolvedLoadDirectory()
            let loaded = try await driverLoader(candidate, directory)
            self.driver = loaded
            loadState.complete()
            await timing.record(.rewarm, elapsed: clock.now - start)
        } catch {
            loadState.fail()
            throw VoccaError.modelUnavailable(
                identity,
                reason: "the streaming model could not be re-warmed: \(error)")
        }
    }

    public func transcribe(_ buffer: VoccaCore.AudioBuffer) async throws -> Transcript {
        if let rewarmInFlight {
            try? await rewarmInFlight.value
        }
        guard let driver else {
            throw VoccaError.modelUnavailable(
                identity, reason: "the model is not loaded; call prepare() first")
        }
        if ParakeetEngine.isBelowSDKMinimum(buffer) {
            return ParakeetTranscriptMapper.transcript(
                text: "", for: buffer, engine: identity,
                missingSampleCount: buffer.missingSampleCount)
        }
        let start = clock.now
        do {
            try await driver.reset()
            try await driver.appendAudio(buffer)
            try await driver.processBufferedAudio()
            let text = try await driver.finish()
            let elapsed = clock.now - start
            if transcribedSinceLoad {
                await timing.record(.warmTranscribe, elapsed: elapsed)
            } else {
                await timing.record(.firstAfterLaunch, elapsed: elapsed)
                transcribedSinceLoad = true
            }
            return ParakeetTranscriptMapper.transcript(
                text: text, for: buffer, engine: identity,
                missingSampleCount: buffer.missingSampleCount)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw VoccaError.transcriptionFailed(identity, underlying: error)
        }
    }

    public nonisolated func stream(
        _ chunks: AsyncStream<VoccaCore.AudioBuffer>
    ) -> AsyncThrowingStream<Transcript, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                await self.runStream(chunks, continuation: continuation)
            }
            continuation.onTermination = { @Sendable _ in task.cancel() }
        }
    }

    private func runStream(
        _ chunks: AsyncStream<VoccaCore.AudioBuffer>,
        continuation: AsyncThrowingStream<Transcript, Error>.Continuation
    ) async {
        guard let driver else {
            continuation.finish(
                throwing: VoccaError.modelUnavailable(
                    identity, reason: "the model is not loaded; call prepare() first"))
            return
        }
        let engineIdentity = identity
        var totalSampleCount = 0
        var lastMissing = 0
        do {
            try await driver.reset()
            await driver.setPartialCallback { text in
                continuation.yield(
                    ParakeetTranscriptMapper.partial(text: text, engine: engineIdentity))
            }
            for await chunk in chunks {
                guard !Task.isCancelled else {
                    continuation.finish(throwing: CancellationError())
                    return
                }
                totalSampleCount += chunk.samples.count
                lastMissing = chunk.missingSampleCount
                guard !chunk.samples.isEmpty else { continue }
                try await driver.appendAudio(chunk)
                try await driver.processBufferedAudio()
            }
            guard !Task.isCancelled else {
                continuation.finish(throwing: CancellationError())
                return
            }
            let text: String
            if ParakeetEngine.isBelowSDKMinimum(
                sampleCount: totalSampleCount, sampleRate: AudioBuffer.interchangeSampleRate)
            {
                try? await driver.reset()
                text = ""
            } else {
                text = try await driver.finish()
            }
            guard !Task.isCancelled else {
                continuation.finish(throwing: CancellationError())
                return
            }
            continuation.yield(
                ParakeetTranscriptMapper.final(
                    text: text, forSampleCount: totalSampleCount, engine: identity,
                    missingSampleCount: lastMissing))
            continuation.finish()
        } catch is CancellationError {
            continuation.finish(throwing: CancellationError())
        } catch {
            continuation.finish(
                throwing: VoccaError.transcriptionFailed(identity, underlying: error))
        }
    }
}
