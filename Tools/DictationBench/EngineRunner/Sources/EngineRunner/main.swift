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
import VoccaASR
import VoccaCore

private struct CorpusManifest: Decodable {
    struct Clip: Decodable {
        let id: String
        let audio: String
        let context_terms: [String]?
    }

    let clips: [Clip]
}

private struct HypothesisOutput: Encodable {
    struct Item: Encodable {
        let id: String
        let text: String
        let final_ms: Double
    }

    let engine: String
    let load_ms: Double
    let hypotheses: [Item]
}

private enum RunnerError: Error, CustomStringConvertible {
    case usage(String)
    case badManifest(String)
    case badWAV(String)

    var description: String {
        switch self {
        case .usage(let detail): return detail
        case .badManifest(let detail): return "manifest error: \(detail)"
        case .badWAV(let detail): return "WAV error: \(detail)"
        }
    }
}

private struct RunnerArguments {
    var engine = "parakeet"
    var manifestPath: String
    var modelsRoot: String
    var outputPath: String?
    var repoRoot: String
    var limit: Int? = nil

    init(_ arguments: [String]) throws {
        let defaultRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Vocca/models").path
        var defaultRepoRoot = URL(fileURLWithPath: #filePath)
        for _ in 0..<6 { defaultRepoRoot.deleteLastPathComponent() }
        self.repoRoot = defaultRepoRoot.path
        var manifestPath: String?
        var modelsRoot = defaultRoot
        var outputPath: String?
        var index = 1
        while index < arguments.count {
            let arg = arguments[index]
            guard index + 1 < arguments.count else {
                throw RunnerError.usage("missing value for \(arg)")
            }
            let value = arguments[index + 1]
            switch arg {
            case "--engine": engine = value
            case "--manifest": manifestPath = value
            case "--models-root": modelsRoot = value
            case "--output": outputPath = value
            case "--repo-root": repoRoot = value
            case "--limit": limit = Int(value)
            default: throw RunnerError.usage("unknown argument: \(arg)")
            }
            index += 2
        }
        guard let manifestPath else {
            throw RunnerError.usage(
                "usage: EngineRunner --engine parakeet|whisper --manifest PATH "
                + "[--models-root PATH] [--repo-root PATH] [--output PATH]")
        }
        self.manifestPath = manifestPath
        self.modelsRoot = modelsRoot
        self.outputPath = outputPath
    }

}

/// Minimal standard-PCM WAV reader: the bench contract is 16 kHz mono 16-bit PCM.
private func readWAVSamples(at url: URL) throws -> [Float] {
    let data = try Data(contentsOf: url)
    guard data.count >= 12 else { throw RunnerError.badWAV("\(url.lastPathComponent): too small") }
    func fourCC(_ offset: Int) -> String {
        String(bytes: data[offset..<(offset + 4)], encoding: .ascii) ?? ""
    }
    func u16(_ offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }
    func u32(_ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
    guard fourCC(0) == "RIFF", fourCC(8) == "WAVE" else {
        throw RunnerError.badWAV("\(url.lastPathComponent): not RIFF/WAVE")
    }
    var offset = 12
    var channels = 0
    var sampleRate = 0
    var bitsPerSample = 0
    var audioData: Data?
    while offset + 8 <= data.count {
        let chunkID = fourCC(offset)
        let chunkSize = Int(u32(offset + 4))
        let chunkStart = offset + 8
        guard chunkStart + chunkSize <= data.count else {
            throw RunnerError.badWAV("\(url.lastPathComponent): truncated chunk \(chunkID)")
        }
        if chunkID == "fmt " {
            guard chunkSize >= 16 else {
                throw RunnerError.badWAV("\(url.lastPathComponent): short fmt chunk")
            }
            let formatTag = u16(chunkStart)
            guard formatTag == 1 else {
                throw RunnerError.badWAV("\(url.lastPathComponent): expected PCM format")
            }
            channels = Int(u16(chunkStart + 2))
            sampleRate = Int(u32(chunkStart + 4))
            bitsPerSample = Int(u16(chunkStart + 14))
        } else if chunkID == "data" {
            audioData = data.subdata(in: chunkStart..<(chunkStart + chunkSize))
        }
        offset = chunkStart + chunkSize + (chunkSize % 2)
    }
    guard channels == 1, sampleRate == 16_000, bitsPerSample == 16, let audioData else {
        throw RunnerError.badWAV(
            "\(url.lastPathComponent): expected 16 kHz mono 16-bit PCM WAV "
            + "(got channels=\(channels), rate=\(sampleRate), bits=\(bitsPerSample))")
    }
    let sampleCount = audioData.count / 2
    var samples = [Float](repeating: 0, count: sampleCount)
    audioData.withUnsafeBytes { raw in
        let bytes = raw.bindMemory(to: UInt8.self)
        for index in 0..<sampleCount {
            let low = UInt16(bytes[index * 2])
            let high = UInt16(bytes[index * 2 + 1]) << 8
            let signed = Int16(bitPattern: low | high)
            samples[index] = Float(signed) / 32_768.0
        }
    }
    return samples
}

@main
private struct EngineRunner {
    static func main() async throws {
        let args = try RunnerArguments(CommandLine.arguments)
        let manifestURL = URL(fileURLWithPath: args.manifestPath)
        let manifestData = try Data(contentsOf: manifestURL)
        let manifest: CorpusManifest
        do {
            manifest = try JSONDecoder().decode(CorpusManifest.self, from: manifestData)
        } catch {
            throw RunnerError.badManifest("\(error)")
        }
        let corpusRoot = manifestURL.deletingLastPathComponent()
        let modelsRoot = URL(fileURLWithPath: args.modelsRoot)
        let repoRoot = URL(fileURLWithPath: args.repoRoot)
        let store = ModelStore(rootURL: modelsRoot)
        let transport = DefaultModelTransport(baseURL: URL(string: "https://unused.invalid")!)
        let clock = ContinuousMonotonicClock()

        let engine: any ASREngine
        switch args.engine {
        case "parakeet":
            let manifestURL = repoRoot
                .appendingPathComponent("Sources/VoccaASR/Models/Manifests/parakeet-tdt-0.6b-v3.json")
            let modelManifest = try ModelManifest.load(from: Data(contentsOf: manifestURL))
            engine = ParakeetEngine(
                store: store, manifest: modelManifest, transport: transport, clock: clock)
        case "whisper":
            let manifestURL = repoRoot
                .appendingPathComponent("Sources/VoccaASR/Models/Manifests/whisper-large-v3-turbo.json")
            let modelManifest = try ModelManifest.load(from: Data(contentsOf: manifestURL))
            engine = WhisperCppEngine(
                store: store, manifest: modelManifest, transport: transport, clock: clock)
        case "experimental":
            let manifestURL = repoRoot
                .appendingPathComponent("Sources/VoccaASR/Models/Manifests/qwen3-asr-contextual-0.6b-lora.json")
            let modelManifest = try ModelManifest.load(from: Data(contentsOf: manifestURL))
            let parakeetURL = repoRoot
                .appendingPathComponent("Sources/VoccaASR/Models/Manifests/parakeet-tdt-0.6b-v3.json")
            let parakeetManifest = try ModelManifest.load(from: Data(contentsOf: parakeetURL))
            let fallback = ParakeetEngine(
                store: store, manifest: parakeetManifest, transport: transport, clock: clock)
            engine = ExperimentalModelEngine(
                store: store, manifest: modelManifest, fallback: fallback)
        default:
            throw RunnerError.usage(
                "unknown engine \(args.engine) (expected parakeet, whisper, or experimental)")
        }

        let loadStart = DispatchTime.now().uptimeNanoseconds
        try await engine.prepare()
        let loadMs = Double(DispatchTime.now().uptimeNanoseconds - loadStart) / 1_000_000.0

        var items: [HypothesisOutput.Item] = []
        let clips = args.limit.map { Array(manifest.clips.prefix($0)) } ?? manifest.clips
        for clip in clips {
            let audioURL = corpusRoot.appendingPathComponent(clip.audio)
            let samples = try readWAVSamples(at: audioURL)
            let buffer = VoccaCore.AudioBuffer(samples: samples, sampleRate: 16_000)
            let context = DictationContext(
                entries: (clip.context_terms ?? []).map {
                    DictationContext.Entry(phrase: $0, source: .dictionary)
                })
            let start = DispatchTime.now().uptimeNanoseconds
            let transcript = try await engine.transcribe(buffer, context: context)
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000.0
            items.append(.init(id: clip.id, text: transcript.text, final_ms: elapsed))
            let line = "[\(args.engine)] \(clip.id): \(String(format: "%.1f", elapsed)) ms\n"
            FileHandle.standardError.write(Data(line.utf8))
        }

        let output = HypothesisOutput(
            engine: engine.identity.id, load_ms: loadMs, hypotheses: items)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let encoded = try encoder.encode(output)
        if let outputPath = args.outputPath {
            let url = URL(fileURLWithPath: outputPath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoded.write(to: url)
            print("wrote \(outputPath)")
        } else {
            FileHandle.standardOutput.write(encoded)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
    }
}
