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

@preconcurrency import AVFoundation
import FluidAudio
import Foundation
import VoccaCore

/// The one new file permitted to name the FluidAudio SDK family and AVFoundation for the
/// streaming candidates (`live-partials` M1). The H8b seam lint permits it alongside
/// `ParakeetEngine.swift` and `SileroVAD.swift`; the AVFoundation expected-import lint permits
/// it alongside the existing adapter row — both reviewed amendments recorded in those tests.
enum FluidStreamingDriverFactory {

    /// Builds and loads the FluidAudio streaming manager for `candidate` from `directory`.
    ///
    /// Sets the SDK's offline flag before constructing any manager so the library's own download
    /// machinery can never be reached; models arrive only through the Vocca model store.
    static func load(
        candidate: StreamingCandidate,
        directory: URL
    ) async throws -> any StreamingCandidateDriver {
        ModelHub.offlineMode = true
        switch candidate {
        case .nemotron560:
            let manager = StreamingNemotronAsrManager(requestedChunkSize: .ms560)
            try await manager.loadModels(from: directory)
            return FluidStreamingDriverAdapter(manager: manager)
        case .parakeetUnified320:
            let manager = StreamingUnifiedAsrManager(
                config: UnifiedConfig(leftFrames: 70, chunkFrames: 2, rightFrames: 2))
            try await manager.loadModels(from: directory)
            return FluidStreamingDriverAdapter(manager: manager)
        case .parakeetUnified640:
            let manager = StreamingUnifiedAsrManager(
                config: UnifiedConfig(leftFrames: 70, chunkFrames: 7, rightFrames: 1))
            try await manager.loadModels(from: directory)
            return FluidStreamingDriverAdapter(manager: manager)
        case .parakeetUnified1120:
            let manager = StreamingUnifiedAsrManager(
                config: UnifiedConfig(leftFrames: 70, chunkFrames: 7, rightFrames: 7))
            try await manager.loadModels(from: directory)
            return FluidStreamingDriverAdapter(manager: manager)
        }
    }
}

/// Thin adapter from the candidate driver protocol to FluidAudio's `StreamingAsrManager`.
actor FluidStreamingDriverAdapter: StreamingCandidateDriver {
    private let manager: any StreamingAsrManager

    init(manager: any StreamingAsrManager) {
        self.manager = manager
    }

    func setPartialCallback(_ callback: @escaping @Sendable (String) -> Void) async {
        await manager.setPartialTranscriptCallback(callback)
    }

    func reset() async throws {
        try await manager.reset()
    }

    func appendAudio(_ buffer: VoccaCore.AudioBuffer) async throws {
        try await manager.appendAudio(try ParakeetEngine.pcmBuffer(for: buffer))
    }

    func processBufferedAudio() async throws {
        try await manager.processBufferedAudio()
    }

    func finish() async throws -> String {
        try await manager.finish()
    }
}
