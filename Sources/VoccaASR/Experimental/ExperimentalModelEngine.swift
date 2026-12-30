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

/// Why the experimental model runtime could not answer. Every failure is a fallback trigger; the
/// engine never invents a transcript.
public enum ExperimentalModelError: Error, Equatable, CustomStringConvertible {
    case runtimeUnavailable(String)
    case runnerFailed(String)

    public var description: String {
        switch self {
        case .runtimeUnavailable(let detail): return "experimental runtime unavailable: \(detail)"
        case .runnerFailed(let detail): return "experimental runner failed: \(detail)"
        }
    }
}

/// The portable seam between the experimental Swift engine and whichever local runtime executes
/// the MLX model. Tests inject a fake; the shipped dev path is ``PythonMLXExperimentalRunner``.
public protocol ExperimentalASRRunner: Sendable {
    func transcribe(wavData: Data, context: String, modelDirectory: URL) async throws -> String
}

/// P6 M4 opt-in experimental local engine: runs the M3 contextual-SFT Qwen3-ASR checkpoint when
/// its verified model directory is present **and** the local runtime answers, otherwise degrades
/// safely to the injected fallback engine (the shipped default Parakeet). It is never selected by
/// default, never runs at launch, never opens a socket itself (the local Python bridge loads the
/// local model directory), and every failure returns a transcript through the fallback — the
/// transcript-never-lost invariant is structural.
public actor ExperimentalModelEngine: ASREngine {
    public nonisolated let identity = EngineCandidate.experimentalQwen.identity
    public nonisolated var supportsStreaming: Bool { false }

    private enum Mode {
        case undecided
        case experimental
        case fallback
    }

    private let store: ModelStore
    private let manifest: ModelManifest
    private let fallback: any ASREngine
    private let runner: any ExperimentalASRRunner
    private var mode: Mode = .undecided
    private var modelDirectory: URL?
    private var fallbackPrepared = false

    public init(
        store: ModelStore,
        manifest: ModelManifest,
        fallback: any ASREngine,
        runner: any ExperimentalASRRunner = PythonMLXExperimentalRunner()
    ) {
        self.store = store
        self.manifest = manifest
        self.fallback = fallback
        self.runner = runner
    }

    public func prepare() async throws {
        guard mode == .undecided else { return }
        let present = await store.isPresent(
            engineID: manifest.engineID, version: manifest.version)
        if present {
            modelDirectory = await store.baseURL(
                for: manifest.engineID, version: manifest.version)
            mode = .experimental
        } else {
            mode = .fallback
            try await prepareFallback()
        }
    }

    public func transcribe(_ buffer: AudioBuffer) async throws -> Transcript {
        try await transcribe(buffer, context: .empty)
    }

    public func transcribe(_ buffer: AudioBuffer, context: DictationContext) async throws
        -> Transcript
    {
        if mode == .undecided { try await prepare() }
        if mode == .experimental, let directory = modelDirectory {
            do {
                let wav = Self.wavData(from: buffer.samples)
                let text = try await runner.transcribe(
                    wavData: wav, context: context.promptString, modelDirectory: directory)
                return Transcript(
                    text: text,
                    segments: [],
                    engine: identity,
                    isFinal: true,
                    audioDuration: Double(buffer.samples.count)
                        / Double(AudioBuffer.interchangeSampleRate))
            } catch {
                // Missing runtime, bridge failure, malformed response: fall back, never drop.
                mode = .fallback
            }
        }
        try await prepareFallback()
        return try await fallback.transcribe(buffer)
    }

    private func prepareFallback() async throws {
        guard !fallbackPrepared else { return }
        try await fallback.prepare()
        fallbackPrepared = true
    }

    /// 16 kHz mono 16-bit PCM WAV for the Python bridge (no temp file in Swift, no FileManager).
    public static func wavData(from samples: [Float]) -> Data {
        let dataSize = samples.count * 2
        var data = Data(capacity: 44 + dataSize)
        func appendASCII(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
        func appendUInt32(_ value: UInt32) {
            data.append(UInt8(value & 0xff))
            data.append(UInt8((value >> 8) & 0xff))
            data.append(UInt8((value >> 16) & 0xff))
            data.append(UInt8((value >> 24) & 0xff))
        }
        func appendUInt16(_ value: UInt16) {
            data.append(UInt8(value & 0xff))
            data.append(UInt8((value >> 8) & 0xff))
        }
        appendASCII("RIFF")
        appendUInt32(UInt32(36 + dataSize))
        appendASCII("WAVE")
        appendASCII("fmt ")
        appendUInt32(16)
        appendUInt16(1)  // PCM
        appendUInt16(1)  // mono
        appendUInt32(UInt32(AudioBuffer.interchangeSampleRate))
        appendUInt32(UInt32(AudioBuffer.interchangeSampleRate * 2))
        appendUInt16(2)  // block align
        appendUInt16(16)  // bits per sample
        appendASCII("data")
        appendUInt32(UInt32(dataSize))
        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample))
            let value = Int16(clamping: Int((clamped * 32_767.0).rounded()))
            let bits = UInt16(bitPattern: value)
            appendUInt16(bits)
        }
        return data
    }
}

/// The dev/experimental local runtime: spawns either the frozen bridge executable
/// (`VOCCA_EXPERIMENTAL_ASR_EXECUTABLE`) or the MLX Python interpreter configured by
/// `~/Library/Application Support/Vocca/experimental-asr-runtime.json` (or the env vars
/// `VOCCA_EXPERIMENTAL_ASR_PYTHON` / `VOCCA_EXPERIMENTAL_ASR_BRIDGE`) to run one transcription
/// against the local model directory. Never used by the default configuration.
public struct PythonMLXExperimentalRunner: ExperimentalASRRunner {
    private struct RuntimeConfig: Decodable {
        let python: String?
        let bridge: String?
        let executable: String?
    }

    private enum Launch {
        case python(python: String, bridge: String)
        case executable(String)
    }

    private let environment: [String: String]

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        self.environment = environment
    }

    private func resolveRuntime() throws -> Launch {
        if let executable = environment["VOCCA_EXPERIMENTAL_ASR_EXECUTABLE"],
            !executable.isEmpty
        {
            return .executable(executable)
        }
        if let python = environment["VOCCA_EXPERIMENTAL_ASR_PYTHON"],
            let bridge = environment["VOCCA_EXPERIMENTAL_ASR_BRIDGE"],
            !python.isEmpty, !bridge.isEmpty
        {
            return .python(python: python, bridge: bridge)
        }
        let configURL = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/Vocca/experimental-asr-runtime.json")
        do {
            let data = try Data(contentsOf: configURL)
            let config = try JSONDecoder().decode(RuntimeConfig.self, from: data)
            if let executable = config.executable, !executable.isEmpty {
                return .executable(executable)
            }
            if let python = config.python, let bridge = config.bridge,
                !python.isEmpty, !bridge.isEmpty
            {
                return .python(python: python, bridge: bridge)
            }
            throw ExperimentalModelError.runtimeUnavailable("empty runtime configuration")
        } catch let error as ExperimentalModelError {
            throw error
        } catch {
            throw ExperimentalModelError.runtimeUnavailable(
                "no experimental runtime configured at \(configURL.path)")
        }
    }

    public func transcribe(
        wavData: Data, context: String, modelDirectory: URL
    ) async throws -> String {
        let runtime = try resolveRuntime()
        let process = Process()
        switch runtime {
        case .python(let python, let bridge):
            process.executableURL = URL(fileURLWithPath: python)
            process.arguments = [bridge, "--model-dir", modelDirectory.path]
        case .executable(let executable):
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = ["--model-dir", modelDirectory.path]
        }
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = errorPipe

        let request: [String: Any] = [
            "wav_base64": wavData.base64EncodedString(),
            "context": context,
        ]
        let requestData = try JSONSerialization.data(withJSONObject: request)
        do {
            try process.run()
        } catch {
            throw ExperimentalModelError.runtimeUnavailable(
                "could not launch experimental runtime: \(error)")
        }
        inputPipe.fileHandleForWriting.write(requestData)
        try? inputPipe.fileHandleForWriting.close()
        let output = outputPipe.fileHandleForReading.readDataToEndOfFile()
        let errorOutput = errorPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(data: errorOutput, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? "unknown error"
            throw ExperimentalModelError.runnerFailed(message)
        }
        guard
            let object = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
            let text = object["text"] as? String
        else {
            throw ExperimentalModelError.runnerFailed("malformed bridge response")
        }
        return text
    }
}
