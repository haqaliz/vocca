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

/// The bounded, ordered local dictation context handed to a context-aware ASR engine
/// (`own-speech-model` P6 M2/C17).
///
/// This is the canonical app/training contract: entries carry a phrase, a provenance source and
/// an optional weight, in deterministic ranked order. It is ephemeral (per-turn, never persisted
/// or logged) and contains names/terms only — never audio, file contents, keys or secrets.
public struct DictationContext: Sendable, Equatable, Codable {
    /// Where an entry came from; also its natural priority (dictionary > harness skill > project
    /// > correction) when the builder resolves duplicates.
    public enum Source: String, Sendable, Codable, CaseIterable {
        case dictionary
        case harnessSkill
        case project
        case correction

        public var priority: Int {
            switch self {
            case .dictionary: return 4
            case .harnessSkill: return 3
            case .project: return 2
            case .correction: return 1
            }
        }
    }

    /// One context phrase. ``weight`` is optional caller ranking (default 0); higher sorts first.
    public struct Entry: Sendable, Equatable, Codable {
        public let phrase: String
        public let source: Source
        public let weight: Int

        public init(phrase: String, source: Source, weight: Int = 0) {
            self.phrase = phrase
            self.source = source
            self.weight = weight
        }
    }

    public let entries: [Entry]

    public init(entries: [Entry] = []) {
        self.entries = entries
    }

    public static let empty = DictationContext()

    public var isEmpty: Bool { entries.isEmpty }

    /// Space-separated phrase list — the Qwen3-ASR context prompt shape.
    public var promptString: String {
        entries.map(\.phrase).joined(separator: " ")
    }

    /// Deterministic text form for fixtures/records (`source|weight|phrase` lines).
    public var canonicalDescription: String {
        entries.map { "\($0.source.rawValue)|\($0.weight)|\($0.phrase)" }.joined(separator: "\n")
    }
}

/// Pure, Foundation-free builder for ``DictationContext``. Every source is injected so tests can
/// prove ranking, caps, deduplication, consent denial and secret exclusion without touching disk.
public struct DictationContextBuilder: Sendable {
    /// Maximum entries retained after ranking (bounded context; large lists hurt recall).
    public static let maximumEntries = 64
    /// Maximum characters a single phrase may carry.
    public static let maximumPhraseCharacters = 80

    private static let forbiddenExtensions: Set<String> = [
        "pem", "key", "p12", "pfx", "crt", "cer", "der", "mobileprovision", "provisionprofile",
        "keystore", "jks", "gpg", "asc", "sig",
    ]
    private static let forbiddenTokens: Set<String> = [
        "secret", "secrets", "password", "passwords", "passwd", "credential", "credentials",
        "apikey", "token", "privatekey", "key",
    ]
    private static let forbiddenExactNames: Set<String> = [
        "id_rsa", "id_ed25519", "id_ecdsa", "id_dsa", "authorized_keys", "known_hosts",
    ]

    public init() {}

    private static func trimmed(_ text: String) -> String {
        var start = text.startIndex
        var end = text.endIndex
        while start < end, text[start].isWhitespace {
            start = text.index(after: start)
        }
        while end > start, text[text.index(before: end)].isWhitespace {
            end = text.index(before: end)
        }
        return String(text[start..<end])
    }

    /// Whether a candidate phrase is safe and admissible as context: non-empty, bounded,
    /// path-free, not hidden and not secret/cert-like.
    public static func isSafePhrase(_ phrase: String) -> Bool {
        let trimmed = Self.trimmed(phrase)
        guard !trimmed.isEmpty, trimmed.count <= maximumPhraseCharacters else { return false }
        guard !trimmed.contains("/"), !trimmed.contains("\\") else { return false }
        guard !trimmed.hasPrefix(".") else { return false }
        guard trimmed.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F })
        else { return false }

        let lowered = trimmed.lowercased()
        if forbiddenExactNames.contains(lowered) { return false }
        if lowered.hasPrefix(".env") { return false }
        let components = lowered.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        if components.contains(where: forbiddenTokens.contains) { return false }
        if let dot = lowered.lastIndex(of: "."), dot != lowered.startIndex {
            let ext = String(lowered[lowered.index(after: dot)...])
            if forbiddenExtensions.contains(ext) { return false }
        }
        return true
    }

    /// Build the context from the local sources. Consent denied returns ``DictationContext/empty``
    /// without including any source; dictionary/cleanup behavior is independent of this call.
    public func build(
        consentGranted: Bool,
        dictionary: [ReplacementRule],
        projectTerms: [String],
        harnessSkills: [HarnessSkill],
        corrections: [String] = []
    ) -> DictationContext {
        guard consentGranted else { return .empty }

        struct Candidate {
            let phrase: String
            let source: DictationContext.Source
            let weight: Int
            let order: Int
            let normalized: String
        }

        var candidates: [Candidate] = []
        var order = 0

        func add(_ raw: String, source: DictationContext.Source, weight: Int = 0) {
            let phrase = Self.trimmed(raw)
            guard Self.isSafePhrase(phrase) else { return }
            let normalized = phrase.lowercased()
                .split(whereSeparator: { $0.isWhitespace })
                .joined(separator: " ")
            guard !normalized.isEmpty else { return }
            candidates.append(
                Candidate(
                    phrase: phrase, source: source, weight: weight, order: order,
                    normalized: normalized))
            order += 1
        }

        for rule in dictionary {
            add(rule.replacement, source: .dictionary)
        }
        for skill in harnessSkills {
            add(skill.id, source: .harnessSkill)
            for alias in skill.aliases {
                add(alias, source: .harnessSkill)
            }
        }
        for term in projectTerms {
            add(term, source: .project)
        }
        for correction in corrections {
            add(correction, source: .correction)
        }

        // Deduplicate by normalized phrase: highest source priority wins (then higher weight,
        // then earlier declaration order).
        var byNormalized: [String: Candidate] = [:]
        for candidate in candidates {
            if let existing = byNormalized[candidate.normalized] {
                let existingRank = (existing.source.priority, existing.weight, -existing.order)
                let newRank = (candidate.source.priority, candidate.weight, -candidate.order)
                if newRank > existingRank {
                    byNormalized[candidate.normalized] = candidate
                }
            } else {
                byNormalized[candidate.normalized] = candidate
            }
        }

        let ranked = byNormalized.values.sorted { lhs, rhs in
            if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
            if lhs.source.priority != rhs.source.priority {
                return lhs.source.priority > rhs.source.priority
            }
            if lhs.order != rhs.order { return lhs.order < rhs.order }
            return lhs.normalized < rhs.normalized
        }
        let bounded = ranked.prefix(Self.maximumEntries)
        return DictationContext(
            entries: bounded.map {
                DictationContext.Entry(phrase: $0.phrase, source: $0.source, weight: $0.weight)
            })
    }
}
