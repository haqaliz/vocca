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

/// Reads the project-local skills and commands a local LLM harness would expose from its
/// working directory: `SKILL.md` directories and flat `.md` files, plus flat command files.
///
/// The scan is project-scoped: from the working directory up to the nearest ancestor containing
/// `.git`, or only the working directory when no repository root is found. It never reads user
/// home directories, skill bodies or file contents — only directory names and existence.
public enum HarnessSkillCatalogReader {
    private static let maximumDepth = 32

    /// The known project source directories for a harness, highest precedence first.
    static func sources(for flavor: HarnessFlavor) -> [(relativePath: String, kind: HarnessSkillKind)] {
        switch flavor {
        case .claudeCode:
            return [
                (".claude/skills", .skill),
                (".claude/commands", .command),
            ]
        case .codex:
            return [
                (".agents/skills", .skill),
                (".codex/skills", .skill),
            ]
        case .openCode:
            return [
                (".opencode/skills", .skill),
                (".agents/skills", .skill),
                (".claude/skills", .skill),
                (".opencode/commands", .command),
                (".opencode/command", .command),
            ]
        }
    }

    /// The known user-home source directories for a harness, highest precedence first. Personal
    /// skills load in every project of that harness; project skills of the same id win.
    static func homeSources(for flavor: HarnessFlavor) -> [(relativePath: String, kind: HarnessSkillKind)] {
        switch flavor {
        case .claudeCode:
            return [
                (".claude/skills", .skill),
                (".claude/commands", .command),
            ]
        case .codex:
            return [
                (".agents/skills", .skill),
                (".codex/skills", .skill),
            ]
        case .openCode:
            return [
                (".config/opencode/skills", .skill),
                (".agents/skills", .skill),
                (".claude/skills", .skill),
                (".config/opencode/commands", .command),
                (".config/opencode/command", .command),
            ]
        }
    }

    /// Builds the catalog for `flavor` from directories from `workingDirectory` up to its
    /// project root (inclusive). Nearer directories and earlier sources win duplicate ids.
    public static func read(
        flavor: HarnessFlavor, workingDirectory: String,
        fileSystem: any HarnessSkillFileSystem
    ) -> HarnessSkillCatalog {
        let normalizedWorkingDirectory = standardize(workingDirectory)
        guard !normalizedWorkingDirectory.isEmpty else {
            return HarnessSkillCatalog(flavor: flavor, skills: [])
        }
        let root = projectRoot(from: normalizedWorkingDirectory, fileSystem: fileSystem)
        let directories = scanDirectories(
            from: normalizedWorkingDirectory, to: root)
        let scopes: [(directories: [String], sources: [(relativePath: String, kind: HarnessSkillKind)])] = [
            (directories, sources(for: flavor)),
            ([standardize(fileSystem.homeDirectory)], homeSources(for: flavor)),
        ]

        var seen = Set<String>()
        var skills: [HarnessSkill] = []
        for scope in scopes {
            for directory in scope.directories where !directory.isEmpty {
                for source in scope.sources {
                    let path = join(directory, source.relativePath)
                    guard fileSystem.isDirectory(atPath: path) else { continue }
                    let entries = fileSystem.contentsOfDirectory(atPath: path).sorted()
                    for name in entries {
                        guard let skill = skillDefinition(
                            entry: name, sourceKind: source.kind, directoryPath: path,
                            fileSystem: fileSystem) else { continue }
                        guard seen.insert(skill.id).inserted else { continue }
                        skills.append(skill)
                    }
                }
            }
        }
        return HarnessSkillCatalog(flavor: flavor, skills: skills.sorted { $0.id < $1.id })
    }

    private static func skillDefinition(
        entry: String, sourceKind: HarnessSkillKind, directoryPath: String,
        fileSystem: any HarnessSkillFileSystem
    ) -> HarnessSkill? {
        guard !entry.isEmpty, !entry.hasPrefix("."), entry != "node_modules" else { return nil }
        let entryPath = join(directoryPath, entry)
        switch sourceKind {
        case .skill:
            let skillFile: String
            let rawID: String
            if fileSystem.isDirectory(atPath: entryPath) {
                skillFile = join(entryPath, "SKILL.md")
                guard fileSystem.exists(atPath: skillFile) else { return nil }
                rawID = entry
            } else {
                guard entry.lowercased().hasSuffix(".md") else { return nil }
                skillFile = entryPath
                rawID = String(entry.dropLast(3))
            }
            guard let id = validID(rawID) else { return nil }
            let prefix = fileSystem.readPrefix(atPath: skillFile, byteCount: 8192) ?? ""
            let frontmatter = parseFrontmatter(prefix)
            return HarnessSkill(
                id: id, kind: .skill, aliases: frontmatter.aliases,
                acceptsArguments: frontmatter.acceptsArguments)
        case .command:
            guard !fileSystem.isDirectory(atPath: entryPath),
                entry.lowercased().hasSuffix(".md")
            else { return nil }
            guard let id = validID(String(entry.dropLast(3))) else { return nil }
            return HarnessSkill(id: id, kind: .command)
        }
    }

    private struct Frontmatter {
        var aliases: [String] = []
        var acceptsArguments = true
    }

    /// Reads only the YAML frontmatter block (between the opening `---` and closing `---`):
    /// `name` becomes an alias, trigger phrases quoted after “Triggers on”/“Triggers:” become
    /// aliases, and an explicitly empty `arguments:` value means the invocation takes no
    /// arguments. Skill bodies are never read.
    private static func parseFrontmatter(_ text: String) -> Frontmatter {
        var result = Frontmatter()
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.first?.trimmingCharacters(in: .whitespacesAndNewlines) == "---" else {
            return result
        }
        var fields: [String: String] = [:]
        for line in lines.dropFirst() {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed == "---" { break }
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#"),
                let colon = trimmed.firstIndex(of: ":")
            else { continue }
            let key = trimmed[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = trimmed[trimmed.index(after: colon)...]
                .trimmingCharacters(in: .whitespaces)
            if fields[key] == nil { fields[key] = String(value) }
        }
        guard !fields.isEmpty else { return result }
        var aliases: [String] = []
        if let name = unquoted(fields["name"]), !name.isEmpty {
            aliases.append(name)
        }
        if let description = fields["description"] {
            aliases.append(contentsOf: triggerAliases(in: description))
        }
        var unique: [String] = []
        var seen = Set<String>()
        for alias in aliases {
            let normalized = alias.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !normalized.isEmpty, normalized.count <= 60 else { continue }
            if seen.insert(normalized.lowercased()).inserted { unique.append(normalized) }
        }
        result.aliases = unique
        if let arguments = fields["arguments"] {
            let value = unquoted(arguments) ?? arguments.trimmingCharacters(in: .whitespaces)
            result.acceptsArguments = !value.isEmpty
        }
        return result
    }

    private static func unquoted(_ raw: String?) -> String? {
        guard let raw else { return nil }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count >= 2,
            let first = text.first, let last = text.last,
            (first == "\"" && last == "\"") || (first == "'" && last == "'")
        {
            text = String(text.dropFirst().dropLast())
        }
        return text
    }

    private static func triggerAliases(in description: String) -> [String] {
        let lower = description.lowercased()
        let markers = ["triggers on", "triggers:"]
        var suffix: String?
        for marker in markers {
            if let range = lower.range(of: marker) {
                suffix = String(description[range.upperBound...])
                break
            }
        }
        guard let suffix else { return [] }
        var quoted: [String] = []
        var current = ""
        var inside = false
        for character in suffix {
            switch character {
            case "\"", "“", "”":
                if inside {
                    let phrase = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !phrase.isEmpty { quoted.append(phrase) }
                    current = ""
                    inside = false
                } else {
                    inside = true
                    current = ""
                }
            default:
                if inside { current.append(character) }
            }
        }
        if !quoted.isEmpty { return quoted }
        // Unquoted list: "Triggers: a, b, c." — split on commas/semicolons, trim punctuation.
        return suffix.split(whereSeparator: { $0 == "," || $0 == ";" }).compactMap { part in
            let phrase = part.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'."))
            guard !phrase.isEmpty, phrase.count <= 60,
                !phrase.lowercased().hasPrefix("and ")
            else { return nil }
            return phrase
        }
    }

    private static func validID(_ raw: String) -> String? {
        guard !raw.isEmpty, raw.count <= 128 else { return nil }
        let allowed = raw.allSatisfy { character in
            character.isLetter || character.isNumber || character == "-" || character == "_"
                || character == "."
        }
        return allowed ? raw : nil
    }

    private static func projectRoot(
        from workingDirectory: String, fileSystem: any HarnessSkillFileSystem
    ) -> String {
        var current = workingDirectory
        for _ in 0..<maximumDepth {
            if fileSystem.exists(atPath: join(current, ".git")) { return current }
            let parent = parent(of: current)
            if parent == current { break }
            current = parent
        }
        return workingDirectory
    }

    private static func scanDirectories(from workingDirectory: String, to root: String) -> [String] {
        guard workingDirectory != root else { return [workingDirectory] }
        var directories: [String] = []
        var current = workingDirectory
        for _ in 0..<maximumDepth {
            directories.append(current)
            if current == root { break }
            let next = parent(of: current)
            if next == current { break }
            current = next
        }
        return directories
    }

    private static func standardize(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        let normalized = (path as NSString).standardizingPath
        return normalized.isEmpty ? path : normalized
    }

    private static func parent(of path: String) -> String {
        (path as NSString).deletingLastPathComponent
    }

    private static func join(_ base: String, _ component: String) -> String {
        (base as NSString).appendingPathComponent(component)
    }
}
