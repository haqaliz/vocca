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

import Darwin
import VoccaCore

/// The shipping dictation rewrite step: detect the focused LLM harness from the focused app's
/// process subtree, read its project-local skill catalog from the harness process's working
/// directory, and rewrite an explicit spoken skill mention into that harness's invocation.
///
/// Local-only and fail-open: no network, no file contents read, and any missing read leaves the
/// dictation text unchanged.
public struct HarnessSkillResolver: Sendable {
    private let focusedProcessIdentifier: @Sendable () -> pid_t?
    private let workingDirectory: @Sendable (pid_t) -> String?
    private let processEntries: @Sendable () -> [HarnessProcessEntry]
    private let processName: @Sendable (pid_t) -> String?
    private let fileSystem: any HarnessSkillFileSystem

    public init(
        focusedProcessIdentifier: @escaping @Sendable () -> pid_t?,
        workingDirectory: @escaping @Sendable (pid_t) -> String? = WorkingDirectoryRead.libprocCwd,
        processEntries: @escaping @Sendable () -> [HarnessProcessEntry] =
            HarnessProcessRead.libprocEntries,
        processName: @escaping @Sendable (pid_t) -> String? =
            HarnessProcessRead.executableName,
        fileSystem: any HarnessSkillFileSystem = DefaultHarnessSkillFileSystem()
    ) {
        self.focusedProcessIdentifier = focusedProcessIdentifier
        self.workingDirectory = workingDirectory
        self.processEntries = processEntries
        self.processName = processName
        self.fileSystem = fileSystem
    }

    private struct Candidate {
        let flavor: HarnessFlavor
        let pid: pid_t
        let directory: String
        let rewritten: String
    }

    /// Rewrites `text` when the focused application's process subtree is a supported harness,
    /// its working directory has project skills, and `text` explicitly names one of them.
    ///
    /// Terminal apps (Warp, Terminal, VS Code, …) can host many harness sessions under one
    /// focused process. Every candidate session's project catalog is checked; a skill that only
    /// one project/session provides wins outright. When the same spoken name is available in
    /// several sessions with different invocation styles, the window title (flavor keyword or
    /// path component) breaks the tie first, then the flavor with the most session processes.
    /// Returns `text` unchanged in every other case (including Secure Input and no target).
    public func rewrite(_ text: String, in target: TargetContext) -> String {
        guard !text.isEmpty, target.bundleID != nil, !target.isSecureInput else { return text }
        guard let focusedPID = focusedProcessIdentifier() else { return text }
        let entries = processEntries()
        let descendants = HarnessProcessRead.descendants(of: focusedPID, in: entries)
        let named = descendants.compactMap { entry -> HarnessNamedProcess? in
            guard let name = processName(entry.pid) else { return nil }
            return HarnessNamedProcess(pid: entry.pid, name: name)
        }
        let matches = HarnessDetector.detectAll(descendants: named)
        guard !matches.isEmpty else { return text }

        var seen = Set<String>()
        var candidates: [Candidate] = []
        for match in matches {
            guard let directory = workingDirectory(match.pid) ?? workingDirectory(focusedPID)
            else { continue }
            let key = match.flavor.rawValue + "\u{0}" + directory
            guard seen.insert(key).inserted else { continue }
            let catalog = HarnessSkillCatalogReader.read(
                flavor: match.flavor, workingDirectory: directory, fileSystem: fileSystem)
            guard !catalog.skills.isEmpty else { continue }
            let rewritten = catalog.rewrite(text)
            guard rewritten != text else { continue }
            candidates.append(
                Candidate(
                    flavor: match.flavor, pid: match.pid, directory: directory,
                    rewritten: rewritten))
        }
        guard !candidates.isEmpty else { return text }
        if Set(candidates.map(\.rewritten)).count == 1 { return candidates[0].rewritten }

        let titleTokens = Self.titleTokens(from: target.windowTitle)
        var narrowed = candidates
        if !titleTokens.isEmpty {
            if let hint = Self.flavorHint(in: titleTokens) {
                let matching = narrowed.filter { $0.flavor == hint }
                if !matching.isEmpty { narrowed = matching }
            }
            let pathMatching = narrowed.filter {
                candidate($0, matchesTitleTokens: titleTokens, entries: entries)
            }
            if !pathMatching.isEmpty { narrowed = pathMatching }
        }
        if Set(narrowed.map(\.rewritten)).count == 1 { return narrowed[0].rewritten }

        // Still ambiguous: prefer the flavor with the most detected session processes (ties by
        // flavor raw value, then directory — deterministic).
        var flavorCounts: [HarnessFlavor: Int] = [:]
        for match in matches { flavorCounts[match.flavor, default: 0] += 1 }
        let ordered = narrowed.sorted { lhs, rhs in
            let lc = flavorCounts[lhs.flavor] ?? 0
            let rc = flavorCounts[rhs.flavor] ?? 0
            if lc != rc { return lc > rc }
            if lhs.flavor.rawValue != rhs.flavor.rawValue {
                return lhs.flavor.rawValue < rhs.flavor.rawValue
            }
            if lhs.directory != rhs.directory { return lhs.directory < rhs.directory }
            return lhs.pid < rhs.pid
        }
        return ordered[0].rewritten
    }

    private static func titleTokens(from title: String?) -> Set<String> {
        guard let title else { return [] }
        let tokens = title.lowercased().split { !$0.isLetter && !$0.isNumber }
        return Set(tokens.map(String.init).filter { $0.count >= 2 })
    }

    private static func flavorHint(in tokens: Set<String>) -> HarnessFlavor? {
        if tokens.contains("opencode") { return .openCode }
        if tokens.contains("codex") { return .codex }
        if tokens.contains("claude") { return .claudeCode }
        return nil
    }

    private func candidate(
        _ candidate: Candidate, matchesTitleTokens titleTokens: Set<String>,
        entries: [HarnessProcessEntry]
    ) -> Bool {
        if Self.pathTokens(candidate.directory).intersection(titleTokens).isEmpty == false {
            return true
        }
        let subtree = HarnessProcessRead.descendants(of: candidate.pid, in: entries)
        for entry in subtree {
            guard let directory = workingDirectory(entry.pid) else { continue }
            if Self.pathTokens(directory).intersection(titleTokens).isEmpty == false { return true }
        }
        return false
    }

    private static func pathTokens(_ path: String) -> Set<String> {
        let generic: Set<String> = [
            "users", "home", "dev", "library", "application", "support", "documents", "desktop",
        ]
        let tokens = path.lowercased().split { !$0.isLetter && !$0.isNumber }
        return Set(tokens.map(String.init).filter { $0.count >= 2 && !generic.contains($0) })
    }
}
