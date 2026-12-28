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

/// The local LLM harnesses whose project skills Vocca can invoke from dictated text.
public enum HarnessFlavor: String, CaseIterable, Sendable, Hashable {
    /// Claude Code (`claude`) — skills and legacy commands are invoked as `/<name>`.
    case claudeCode = "claude-code"
    /// OpenAI Codex CLI (`codex`) — skills are invoked as `$<name>`.
    case codex = "codex"
    /// OpenCode (`opencode`) — skills are mentioned as `@<id>`; commands use `/<name>`.
    case openCode = "opencode"

    /// The name shown in diagnostics and documentation.
    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .openCode: return "OpenCode"
        }
    }

    /// The prefix a skill id is invoked with in this harness.
    public var skillInvocationPrefix: String {
        switch self {
        case .claudeCode: return "/"
        case .codex: return "$"
        case .openCode: return "@"
        }
    }

    /// The prefix a custom command is invoked with, or nil when the harness has no command form
    /// in Vocca's supported surface.
    public var commandInvocationPrefix: String? {
        switch self {
        case .claudeCode: return "/"
        case .codex: return nil
        case .openCode: return "/"
        }
    }

    /// The invocation prefix for one catalog entry, or nil when this harness cannot invoke it.
    public func invocationPrefix(for kind: HarnessSkillKind) -> String? {
        switch kind {
        case .skill: return skillInvocationPrefix
        case .command: return commandInvocationPrefix
        }
    }
}

/// Whether a project entry is a skill (`SKILL.md` / flat markdown skill) or a custom command.
public enum HarnessSkillKind: String, Sendable, Hashable {
    case skill
    case command
}

/// One locally discovered harness skill or command. `id` is the invocation name without prefix.
public struct HarnessSkill: Equatable, Sendable, Hashable {
    public let id: String
    public let kind: HarnessSkillKind
    /// Additional spoken trigger phrases from the skill's frontmatter (`description` triggers
    /// and frontmatter `name`).
    public let aliases: [String]
    /// False when frontmatter declares an empty `arguments:` value — the invocation is emitted
    /// bare and trailing spoken context is dropped.
    public let acceptsArguments: Bool

    public init(
        id: String, kind: HarnessSkillKind = .skill, aliases: [String] = [],
        acceptsArguments: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.aliases = aliases
        self.acceptsArguments = acceptsArguments
    }
}

/// One harness's locally discovered project skill catalog.
public struct HarnessSkillCatalog: Equatable, Sendable {
    public let flavor: HarnessFlavor
    public let skills: [HarnessSkill]

    public init(flavor: HarnessFlavor, skills: [HarnessSkill]) {
        self.flavor = flavor
        self.skills = skills
    }

    /// Rewrites a cleaned dictation into the harness invocation when the utterance explicitly
    /// names one of these skills; returns the text unchanged otherwise.
    public func rewrite(_ text: String) -> String {
        HarnessSkillRewriter.rewrite(text, flavor: flavor, skills: skills)
    }
}

/// Deterministic spoken skill matching and slash/`$`/`@` rewrite. Pure and Foundation-free so
/// every decision is testable without a process tree or a project directory.
public enum HarnessSkillRewriter {
    private struct Token {
        let normalized: String
        let start: Int
        let end: Int
    }

    private struct Pattern {
        let skill: HarnessSkill
        let invocation: String
        let normalizedTokens: [String]
        let tokenCount: Int
    }

    private static let leadingFillers: Set<String> = [
        "please", "pls", "can", "could", "would", "will", "you", "i", "want", "need", "to",
        "just", "lets", "let", "us",
    ]
    private static let spokenMarkers: Set<String> = ["slash", "command", "dollar", "at", "skill"]
    private static let cueVerbs: Set<String> = [
        "use", "run", "invoke", "apply", "call", "start", "open", "load", "using", "execute",
        "with",
    ]
    private static let trailingConnectors: Set<String> = ["using", "with", "via", "through"]
    private static let argumentConnectors: Set<String> = [
        "to", "for", "on", "about", "with", "saying", "says", "that", "regarding", "of",
    ]

    public static func rewrite(
        _ text: String, flavor: HarnessFlavor, skills: [HarnessSkill]
    ) -> String {
        let characters = Array(text)
        let tokens = tokenize(characters)
        guard !tokens.isEmpty else { return text }

        let patterns = buildPatterns(flavor: flavor, skills: skills)
        guard !patterns.isEmpty else { return text }

        let leading = skipLeadingFillers(tokens)

        if leading < tokens.count {
            let first = tokens[leading].normalized

            if spokenMarkers.contains(first),
                let pattern = matchSkill(
                    patterns, in: tokens, at: leading + 1, allowFuzzy: true)
            {
                let mentionEnd = consumeKindSuffix(
                    tokens, after: leading + 1 + pattern.tokenCount)
                return build(
                    pattern, characters: characters, tokens: tokens,
                    argumentStart: consumeArgumentConnector(tokens, at: mentionEnd))
            }

            if cueVerbs.contains(first) {
                var position = leading + 1
                if position < tokens.count, tokens[position].normalized == "the" { position += 1 }
                if position < tokens.count,
                    tokens[position].normalized == "skill" || tokens[position].normalized == "command"
                {
                    position += 1
                }
                if let pattern = matchSkill(
                    patterns, in: tokens, at: position, allowFuzzy: true)
                {
                    let mentionEnd = consumeKindSuffix(
                        tokens, after: position + pattern.tokenCount)
                    return build(
                        pattern, characters: characters, tokens: tokens,
                        argumentStart: consumeArgumentConnector(tokens, at: mentionEnd))
                }
            }

            if let pattern = matchSkill(
                patterns, in: tokens, at: leading, allowFuzzy: true,
                allowSingleTokenFuzzy: false)
            {
                let mentionEnd = consumeKindSuffix(tokens, after: leading + pattern.tokenCount)
                return build(
                    pattern, characters: characters, tokens: tokens,
                    argumentStart: consumeArgumentConnector(tokens, at: mentionEnd))
            }

            if first == "the",
                let pattern = matchSkill(
                    patterns, in: tokens, at: leading + 1, allowFuzzy: true,
                    allowSingleTokenFuzzy: false)
            {
                let mentionEnd = consumeKindSuffix(
                    tokens, after: leading + 1 + pattern.tokenCount)
                return build(
                    pattern, characters: characters, tokens: tokens,
                    argumentStart: consumeArgumentConnector(tokens, at: mentionEnd))
            }
        }

        if leading != 0,
            let pattern = matchSkill(
                patterns, in: tokens, at: 0, allowFuzzy: true, allowSingleTokenFuzzy: false)
        {
            let mentionEnd = consumeKindSuffix(tokens, after: pattern.tokenCount)
            return build(
                pattern, characters: characters, tokens: tokens,
                argumentStart: consumeArgumentConnector(tokens, at: mentionEnd))
        }

        // Trailing form: "<arguments> using the <name> skill".
        for index in 1..<tokens.count where trailingConnectors.contains(tokens[index].normalized) {
            var position = index + 1
            if position < tokens.count, tokens[position].normalized == "the" { position += 1 }
            guard
                let pattern = matchSkill(
                    patterns, in: tokens, at: position, allowFuzzy: true)
            else { continue }
            let suffixIndex = position + pattern.tokenCount
            guard suffixIndex < tokens.count, tokens[suffixIndex].normalized == "skill" else {
                continue
            }
            guard suffixIndex + 1 == tokens.count else { continue }
            let arguments = trimArgumentSlice(
                String(characters[0..<tokens[index].start]))
            guard !arguments.isEmpty else { return pattern.invocation }
            return pattern.invocation + " " + arguments
        }

        return text
    }

    private static func buildPatterns(flavor: HarnessFlavor, skills: [HarnessSkill]) -> [Pattern] {
        struct Candidate {
            let skill: HarnessSkill
            let invocation: String
            let tokens: [String]
            let isPrimary: Bool
        }
        var candidates: [Candidate] = []
        var seenInvocations = Set<String>()
        for skill in skills {
            guard let prefix = flavor.invocationPrefix(for: skill.kind) else { continue }
            let invocation = prefix + skill.id
            guard seenInvocations.insert(invocation).inserted else { continue }
            let idTokens = tokensWithoutRanges(in: skill.id)
            guard !idTokens.isEmpty else { continue }
            candidates.append(
                Candidate(
                    skill: skill, invocation: invocation, tokens: idTokens, isPrimary: true))
            var seenAliases = Set<String>()
            for alias in skill.aliases {
                let aliasTokens = tokensWithoutRanges(in: alias)
                guard !aliasTokens.isEmpty, aliasTokens != idTokens else { continue }
                let key = aliasTokens.joined(separator: "\u{1f}")
                guard seenAliases.insert(key).inserted else { continue }
                candidates.append(
                    Candidate(
                        skill: skill, invocation: invocation, tokens: aliasTokens,
                        isPrimary: false))
            }
            if idTokens.count >= 2 {
                let suffix = Array(idTokens.dropFirst())
                let key = suffix.joined(separator: "\u{1f}")
                if suffix != idTokens, seenAliases.insert(key).inserted {
                    candidates.append(
                        Candidate(
                            skill: skill, invocation: invocation, tokens: suffix,
                            isPrimary: false))
                }
            }
        }
        var tokenCounts: [String: Int] = [:]
        for candidate in candidates {
            let key = candidate.tokens.joined(separator: "\u{1f}")
            tokenCounts[key, default: 0] += 1
        }
        let patterns = candidates.compactMap { candidate -> Pattern? in
            let key = candidate.tokens.joined(separator: "\u{1f}")
            guard candidate.isPrimary || tokenCounts[key] == 1 else { return nil }
            return Pattern(
                skill: candidate.skill, invocation: candidate.invocation,
                normalizedTokens: candidate.tokens, tokenCount: candidate.tokens.count)
        }
        return patterns.sorted {
            if $0.tokenCount != $1.tokenCount { return $0.tokenCount > $1.tokenCount }
            return $0.invocation < $1.invocation
        }
    }

    private static func tokenize(_ characters: [Character]) -> [Token] {
        var result: [Token] = []
        var index = 0
        while index < characters.count {
            while index < characters.count, !isWordCharacter(characters[index]) { index += 1 }
            guard index < characters.count else { break }
            let start = index
            while index < characters.count, isWordCharacter(characters[index]) { index += 1 }
            let normalized = String(characters[start..<index]).lowercased()
            result.append(Token(normalized: normalized, start: start, end: index))
        }
        return result
    }

    private static func tokensWithoutRanges(in text: String) -> [String] {
        tokenize(Array(text)).map(\.normalized)
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }

    /// Compact Soundex-style consonant key for ASR phonetic slips ("scale" ↔ "skill").
    private static func soundex(_ word: String) -> String {
        guard let first = word.first else { return "" }
        let groups: [Character: Character] = [
            "b": "1", "f": "1", "p": "1", "v": "1",
            "c": "2", "g": "2", "j": "2", "k": "2", "q": "2", "s": "2", "x": "2", "z": "2",
            "d": "3", "t": "3", "l": "4", "m": "5", "n": "5", "r": "6",
        ]
        var result = String(first)
        var lastCode: Character? = groups[first]
        for character in word.dropFirst() {
            guard let code = groups[character] else { continue }
            if code != lastCode, result.count < 4 {
                result.append(code)
            }
            lastCode = code
        }
        while result.count < 4 { result.append("0") }
        return result
    }

    private static func skipLeadingFillers(_ tokens: [Token]) -> Int {
        var index = 0
        while index < tokens.count, leadingFillers.contains(tokens[index].normalized) {
            index += 1
        }
        return index
    }

    private static func matchSkill(
        _ patterns: [Pattern], in tokens: [Token], at position: Int,
        allowFuzzy: Bool = false, allowSingleTokenFuzzy: Bool = true
    ) -> Pattern? {
        guard position >= 0, position <= tokens.count else { return nil }
        var best: (pattern: Pattern, count: Int, score: Double)?
        for pattern in patterns {
            guard position + pattern.tokenCount <= tokens.count else { continue }
            var total = 0.0
            var minimum = 1.0
            for offset in 0..<pattern.tokenCount {
                let score = similarity(
                    tokens[position + offset].normalized, pattern.normalizedTokens[offset])
                total += score
                if score < minimum { minimum = score }
            }
            let average = total / Double(pattern.tokenCount)
            if minimum < 1.0 {
                guard allowFuzzy else { continue }
                if pattern.tokenCount == 1 {
                    guard allowSingleTokenFuzzy, minimum >= 0.96 else { continue }
                } else {
                    guard minimum >= 0.88, average >= 0.92 else { continue }
                }
            }
            let candidate = (pattern: pattern, count: pattern.tokenCount, score: average)
            guard let current = best else {
                best = candidate
                continue
            }
            let betterCount = candidate.count > current.count
            let sameCountBetterScore =
                candidate.count == current.count && candidate.score > current.score + 1e-9
            let sameCountTie =
                candidate.count == current.count
                && abs(candidate.score - current.score) <= 1e-9
                && candidate.pattern.invocation < current.pattern.invocation
            if betterCount || sameCountBetterScore || sameCountTie { best = candidate }
        }
        return best?.pattern
    }

    /// Jaro-Winkler similarity over two lowercase tokens — deterministic, prefix-friendly
    /// tolerance for ASR slips such as "vocal report" for `vocca-report`.
    private static func similarity(_ lhs: String, _ rhs: String) -> Double {
        if lhs == rhs { return 1.0 }
        let left = Array(lhs)
        let right = Array(rhs)
        guard !left.isEmpty, !right.isEmpty else { return 0.0 }
        let distance = max(max(left.count, right.count) / 2 - 1, 0)
        var leftMatched = [Bool](repeating: false, count: left.count)
        var rightMatched = [Bool](repeating: false, count: right.count)
        var matches = 0
        for i in 0..<left.count {
            let lower = max(0, i - distance)
            let upper = min(i + distance + 1, right.count)
            guard lower < upper else { continue }
            for j in lower..<upper where !rightMatched[j] && left[i] == right[j] {
                leftMatched[i] = true
                rightMatched[j] = true
                matches += 1
                break
            }
        }
        guard matches > 0 else { return 0.0 }
        var transpositions = 0
        var k = 0
        for i in 0..<left.count where leftMatched[i] {
            while k < right.count, !rightMatched[k] { k += 1 }
            if k < right.count, left[i] != right[k] { transpositions += 1 }
            k += 1
        }
        let m = Double(matches)
        let jaro =
            (m / Double(left.count) + m / Double(right.count)
                + (m - Double(transpositions / 2)) / m) / 3.0
        var prefix = 0
        let prefixLimit = min(4, left.count, right.count)
        while prefix < prefixLimit, left[prefix] == right[prefix] { prefix += 1 }
        return jaro + Double(prefix) * 0.1 * (1.0 - jaro)
    }

    private static func consumeKindSuffix(_ tokens: [Token], after index: Int) -> Int {
        guard index < tokens.count else { return index }
        let word = tokens[index].normalized
        if word == "skill" || word == "command" { return index + 1 }
        if similarity(word, "skill") >= 0.88 || similarity(word, "command") >= 0.88
            || soundex(word) == soundex("skill")
        {
            return index + 1
        }
        return index
    }

    private static func consumeArgumentConnector(_ tokens: [Token], at index: Int) -> Int {
        guard index < tokens.count, argumentConnectors.contains(tokens[index].normalized) else {
            return index
        }
        return index + 1
    }

    private static func build(
        _ pattern: Pattern, characters: [Character], tokens: [Token], argumentStart: Int
    ) -> String {
        guard pattern.skill.acceptsArguments, argumentStart < tokens.count else {
            return pattern.invocation
        }
        let arguments = trimArgumentSlice(
            String(characters[tokens[argumentStart].start..<characters.count]))
        guard !arguments.isEmpty else { return pattern.invocation }
        return pattern.invocation + " " + arguments
    }

    private static func trimArgumentSlice(_ text: String) -> String {
        var characters = Array(text)
        while let first = characters.first, first.isWhitespace { characters.removeFirst() }
        while let last = characters.last, last.isWhitespace || ",;:.-".contains(last) {
            characters.removeLast()
        }
        return String(characters)
    }

}
