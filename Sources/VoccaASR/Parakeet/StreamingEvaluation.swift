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

import VoccaCore

/// The native-streaming models evaluated by `live-partials` M1 before any engine swap.
///
/// Each candidate is one FluidAudio `StreamingAsrManager` variant backed by a CoreML/ANE
/// model bundle. The evaluation pipeline ranks Stream v1 in `docs/planning/live-partials/`;
/// the D8 gate in ``StreamingEngineGate`` decides whether the verdict permits a default swap.
public enum StreamingCandidate: String, CaseIterable, Sendable {
    /// Nemotron Speech Streaming EN 0.6B at its 560 ms cache-aware tier.
    case nemotron560 = "nemotron-560"
    /// Parakeet Unified EN 0.6B at its 320 ms chunked-attention tier.
    case parakeetUnified320 = "parakeet-unified-320"
    /// Parakeet Unified EN 0.6B at its 640 ms chunked-attention tier.
    case parakeetUnified640 = "parakeet-unified-640"
    /// Parakeet Unified EN 0.6B at its 1120 ms chunked-attention tier.
    case parakeetUnified1120 = "parakeet-unified-1120"

    /// The stable model identifier used in attribution and evaluation records.
    public var modelID: String {
        switch self {
        case .nemotron560: return "nemotron-streaming-en-0.6b"
        case .parakeetUnified320, .parakeetUnified640, .parakeetUnified1120:
            return "parakeet-unified-en-0.6b"
        }
    }

    /// The human-readable model name.
    public var modelDisplayName: String {
        switch self {
        case .nemotron560: return "Nemotron Streaming"
        case .parakeetUnified320, .parakeetUnified640, .parakeetUnified1120:
            return "Parakeet Unified EN 0.6B"
        }
    }

    /// The tier's display name, including its latency tier.
    public var displayName: String {
        switch self {
        case .nemotron560: return "Nemotron Speech Streaming EN 0.6B (560 ms)"
        case .parakeetUnified320: return "Parakeet Unified EN 0.6B (320 ms)"
        case .parakeetUnified640: return "Parakeet Unified EN 0.6B (640 ms)"
        case .parakeetUnified1120: return "Parakeet Unified EN 0.6B (1120 ms)"
        }
    }

    /// The transcript-attribution identity for this candidate's model family.
    public var identity: EngineIdentity {
        EngineIdentity(id: modelID, displayName: modelDisplayName, isLocal: true)
    }
}

/// The D8 gate over one candidate's recorded fixture evaluation.
///
/// Pure decision code: the real-engine harness records the measurements, and this type — tested
/// headlessly — turns them into pass/fail with named failure reasons. The gate is deliberately
/// strict: candidate WER must be **at or below** the Parakeet v3 baseline on the same fixtures,
/// and the first partial must arrive within ``maximumFirstPartialLatencyMs``.
public enum StreamingEngineGate {

    /// The founder's decision D8: first partial within ~500 ms.
    public static let maximumFirstPartialLatencyMs = 500

    /// One candidate's recorded comparison against the current Parakeet v3 batch baseline.
    public struct Measurement: Equatable, Sendable {
        public let candidate: StreamingCandidate
        public let fixtureCount: Int
        public let baselineMeanWER: Double
        public let candidateMeanWER: Double
        /// Measured time from first audio to the first non-empty partial, or nil when no
        /// partial was observed (an unmeasured run can never pass the latency gate).
        public let firstPartialLatencyMs: Int?
        /// How many times earlier partial text was revised; recorded, not gated.
        public let revisionCount: Int?

        public init(
            candidate: StreamingCandidate,
            fixtureCount: Int,
            baselineMeanWER: Double,
            candidateMeanWER: Double,
            firstPartialLatencyMs: Int?,
            revisionCount: Int? = nil
        ) {
            self.candidate = candidate
            self.fixtureCount = fixtureCount
            self.baselineMeanWER = baselineMeanWER
            self.candidateMeanWER = candidateMeanWER
            self.firstPartialLatencyMs = firstPartialLatencyMs
            self.revisionCount = revisionCount
        }
    }

    /// Every reason a candidate can fail D8.
    public enum Failure: Equatable, Sendable, CustomStringConvertible {
        case noMeasurements
        case invalidWER(candidate: Double, baseline: Double)
        case worseThanBaseline(candidate: Double, baseline: Double)
        case missingFirstPartialLatency
        case firstPartialTooSlow(milliseconds: Int, limitMs: Int)

        public var description: String {
            switch self {
            case .noMeasurements:
                return "no fixtures were measured"
            case .invalidWER(let candidate, let baseline):
                return "invalid WER values (candidate \(candidate), baseline \(baseline))"
            case .worseThanBaseline(let candidate, let baseline):
                return "candidate WER \(candidate) is worse than baseline \(baseline)"
            case .missingFirstPartialLatency:
                return "no first-partial latency was recorded"
            case .firstPartialTooSlow(let milliseconds, let limitMs):
                return "first partial took \(milliseconds) ms (limit \(limitMs) ms)"
            }
        }
    }

    public enum Verdict: Equatable, Sendable {
        case pass
        case fail([Failure])

        public var passed: Bool {
            if case .pass = self { return true }
            return false
        }
    }

    public static func decide(_ measurement: Measurement) -> Verdict {
        var failures: [Failure] = []
        if measurement.fixtureCount <= 0 {
            failures.append(.noMeasurements)
        }
        let candidate = measurement.candidateMeanWER
        let baseline = measurement.baselineMeanWER
        if !candidate.isFinite || !baseline.isFinite || candidate < 0 || baseline < 0 {
            failures.append(.invalidWER(candidate: candidate, baseline: baseline))
        } else if candidate > baseline {
            failures.append(.worseThanBaseline(candidate: candidate, baseline: baseline))
        }
        if let latency = measurement.firstPartialLatencyMs {
            if latency > maximumFirstPartialLatencyMs {
                failures.append(
                    .firstPartialTooSlow(
                        milliseconds: latency, limitMs: maximumFirstPartialLatencyMs))
            }
        } else {
            failures.append(.missingFirstPartialLatency)
        }
        return failures.isEmpty ? .pass : .fail(failures)
    }
}
