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

/// The curated cloud streaming STT providers (`byok-cloud-stt` M1). Pure Core vocabulary —
/// no Foundation, no network types; the adapters live in `VoccaASR` and speak through an injected
/// transport.
public enum CloudSTTProviderID: String, CaseIterable, Sendable, Hashable {
    /// Deepgram Nova-3 over its streaming WebSocket.
    case deepgram = "deepgram-nova-3"
    /// AssemblyAI STT-3.7 Realtime.
    case assemblyAI = "assemblyai-stt-3.7-realtime"
    /// OpenAI `gpt-live-transcribe` via the Realtime transcription WebSocket (24 kHz PCM16).
    case openAI = "openai-gpt-live-transcribe"
    /// Google Gemini Transcribe Live 1 via the Gemini Live WebSocket.
    case google = "google-gemini-transcribe-live-1"
    /// ElevenLabs Scribe v3 Live realtime WebSocket.
    case elevenLabs = "elevenlabs-scribe-v3-live"
    /// Soniox real-time STT (`stt-rt-v6`).
    case soniox = "soniox-stt-rt-v6"
    /// xAI Grok Voice Transcribe 2.0 streaming WebSocket.
    case xAI = "xai-grok-voice-transcribe-2.0"

    /// The display name the Settings surface and egress copy use.
    public var displayName: String {
        switch self {
        case .deepgram: return "Deepgram Nova-3"
        case .assemblyAI: return "AssemblyAI STT-3.7 Realtime"
        case .openAI: return "OpenAI gpt-live-transcribe"
        case .google: return "Google Gemini Transcribe Live 1"
        case .elevenLabs: return "ElevenLabs Scribe v3 Live"
        case .soniox: return "Soniox STT RT v6"
        case .xAI: return "xAI Grok Voice Transcribe 2.0"
        }
    }

    /// The fixed model id the curated adapter speaks.
    public var modelID: String {
        switch self {
        case .deepgram: return "nova-3"
        case .assemblyAI: return "stt-3.7-realtime"
        case .openAI: return "gpt-live-transcribe"
        case .google: return "gemini-transcribe-live-1"
        case .elevenLabs: return "scribe_v3_live"
        case .soniox: return "stt-rt-v6"
        case .xAI: return "grok-voice-transcribe-2.0"
        }
    }

    /// The endpoint named in the egress badge's hover copy — never a key, never a secret.
    public var egressDescription: String {
        switch self {
        case .deepgram: return "api.deepgram.com"
        case .assemblyAI: return "streaming.assemblyai.com"
        case .openAI: return "api.openai.com"
        case .google: return "generativelanguage.googleapis.com"
        case .elevenLabs: return "api.elevenlabs.io"
        case .soniox: return "stt-rt.soniox.com"
        case .xAI: return "api.grok.com"
        }
    }

    /// The list rate shown in Settings, with the checked date (`research_notes` 2026-12-27).
    public var listRateDescription: String {
        switch self {
        case .deepgram: return "about $0.29/hr (promotional; checked Dec 2026)"
        case .assemblyAI: return "about $0.30/hr (session time; checked Dec 2026)"
        case .openAI: return "about $1.02/hr (audio; checked Dec 2026)"
        case .google: return "about $0.38/hr estimate (token-billed; checked Dec 2026)"
        case .elevenLabs: return "about $0.22/hr (audio including silence; checked Dec 2026)"
        case .soniox: return "about $0.12/hr (token-metered; checked Dec 2026)"
        case .xAI: return "about $0.20/hr streaming (checked Dec 2026)"
        }
    }

    /// The provider's privacy/retention line shown in Settings (dated, honest about opt-outs).
    public var privacyNote: String {
        switch self {
        case .deepgram:
            return "Vocca always sends Deepgram's model-improvement opt-out (mip_opt_out=true)."
        case .assemblyAI:
            return "Vocca sends audio only during a dictation and closes the socket afterwards. "
                + "Disable model training for your key in your AssemblyAI dashboard for zero "
                + "data retention."
        case .openAI:
            return "Not used to train by default. Abuse-monitoring logs are kept up to 30 days; "
                + "Zero Data Retention requires OpenAI approval. Audio is sent at 24 kHz PCM16."
        case .google:
            return "Paid tier is not used to improve products; free tier may be. Automatic "
                + "language detection across 88 languages. 10-minute maximum per session."
        case .elevenLabs:
            return "Processed under ElevenLabs' privacy policy. Zero Retention Mode is "
                + "enterprise-only. Audio, including silence, is billed; the socket closes after "
                + "15 s without audio."
        case .soniox:
            return "Zero data retention is enabled by default for realtime STT: audio and "
                + "transcripts are not stored and never used for training."
        case .xAI:
            return "Requests and responses are stored encrypted for 30 days by default for abuse "
                + "auditing. Zero Data Retention is a team-wide admin toggle in the xAI Console."
        }
    }
}

/// One streaming transcript event from a cloud session.
public struct CloudSTTTranscriptEvent: Equatable, Sendable {
    /// The text snapshot — replaceable and provisional until the final event.
    public let text: String
    public let isFinal: Bool

    public init(text: String, isFinal: Bool) {
        self.text = text
        self.isFinal = isFinal
    }
}

/// The cloud session's typed failures — no key material, no audio, no transcript in errors.
public enum CloudSTTError: Error, Equatable, Sendable {
    case missingCredential
    case unauthorized
    case network
    case timeout
    case provider(String)
    case cancelled
}

/// One cloud dictation session: open, send 16 kHz audio chunks while recording, finish at
/// key-up, or cancel immediately. The provider-agnostic seam both curated adapters implement.
public protocol CloudSTTSession: Sendable {
    var events: AsyncThrowingStream<CloudSTTTranscriptEvent, Error> { get }
    func start() async throws
    func send(_ audio: AudioBuffer) async throws
    func finish() async throws
    func cancel() async
}

/// A curated provider: a fixed descriptor plus a session factory over an injected transport.
public protocol CloudSTTProvider: Sendable {
    var id: CloudSTTProviderID { get }
    func makeSession(credential: String) -> any CloudSTTSession
}

/// One resolved cloud session recipe (provider + credential + attribution identity), returned by
/// the composition's offering for a dictation session.
public struct CloudSTTSessionOffer: Sendable {
    public let providerID: CloudSTTProviderID
    public let provider: any CloudSTTProvider
    public let credential: String

    public init(
        providerID: CloudSTTProviderID, provider: any CloudSTTProvider, credential: String
    ) {
        self.providerID = providerID
        self.provider = provider
        self.credential = credential
    }

    /// The non-local engine identity cloud sessions are attributed to (`isLocal == false` drives
    /// the egress badge and the truthful transcript attribution).
    public var engineIdentity: EngineIdentity {
        EngineIdentity(
            id: "cloud." + providerID.rawValue,
            displayName: providerID.displayName,
            isLocal: false)
    }
}

/// The composition's per-session cloud resolution: returns an offer only when cloud transcription
/// is enabled, a provider is selected, and a credential is present. `nil` means local dictation.
public protocol CloudSTTSessionOffering: Sendable {
    func currentOffer() async -> CloudSTTSessionOffer?
}

/// The per-provider Keychain seam (`byok-cloud-stt` M3). Real adapter: the Security-confined
/// file in `VoccaText`; tests use an in-memory store.
public protocol CloudSTTKeyStore: Sendable {
    func key(for provider: CloudSTTProviderID) throws -> String?
    func setKey(_ key: String, for provider: CloudSTTProviderID) throws
    func removeKey(for provider: CloudSTTProviderID) throws
}

/// The canonical audio conversion for the cloud lane: 16 kHz mono Float32 `AudioBuffer` →
/// signed 16-bit little-endian PCM bytes. Pure stdlib, tested headlessly.
public enum PCM16Encoder {
    /// Converts one buffer to little-endian PCM16 bytes. Out-of-range samples clamp to
    /// `Int16.min...Int16.max`; empty input yields an empty array.
    public static func encode(_ buffer: AudioBuffer) -> [UInt8] {
        encode(samples: buffer.samples)
    }

    /// Converts one 16 kHz buffer to little-endian PCM16 at `sampleRate` using linear
    /// interpolation (used by OpenAI's 24 kHz Realtime transcription endpoint). Same-sample-rate
    /// calls are byte-identical to ``encode(_:)``; empty input yields an empty array.
    public static func encode(_ buffer: AudioBuffer, resampledTo sampleRate: Int) -> [UInt8] {
        let inputRate = AudioBuffer.interchangeSampleRate
        guard sampleRate != inputRate else { return encode(buffer) }
        guard !buffer.samples.isEmpty, sampleRate > 0 else { return [] }
        let input = buffer.samples
        let outputCount = max(1, (input.count * sampleRate + inputRate - 1) / inputRate)
        var output: [Float] = []
        output.reserveCapacity(outputCount)
        for index in 0..<outputCount {
            let position = Double(index) * Double(inputRate) / Double(sampleRate)
            let lower = min(Int(position), input.count - 1)
            let upper = min(lower + 1, input.count - 1)
            let fraction = Float(position - Double(lower))
            output.append(input[lower] + (input[upper] - input[lower]) * fraction)
        }
        return encode(samples: output)
    }

    private static func encode(samples: [Float]) -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(samples.count * 2)
        for sample in samples {
            let clamped = max(-1.0, min(1.0, sample))
            let scaled = Int16(clamped * 32_767.0)
            let value = UInt16(bitPattern: scaled)
            bytes.append(UInt8(value & 0xFF))
            bytes.append(UInt8((value >> 8) & 0xFF))
        }
        return bytes
    }
}
