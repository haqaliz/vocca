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

/// Gathers the bounded local project vocabulary for ``DictationContext`` (P6 M2/C17).
///
/// Names and directory metadata only: it reads the project/working-directory basename and a
/// small deterministic set of top-level entry names. It never opens a file (no `readPrefix` /
/// content read), never leaves the working directory's repository root, never follows hidden or
/// build/dependency directories, and filters secret-like names through
/// ``DictationContextBuilder/isSafePhrase(_:)``.
public enum ProjectVocabularyReader {
    /// Directories never worth feeding to a dictation context.
    private static let skippedDirectories: Set<String> = [
        "node_modules", "deriveddata", "build", "dist", "target", "pods", "vendor",
        "coverage", "__pycache__", "venv", ".venv",
    ]
    private static let maximumLevelsUp = 8
    private static let maximumScannedEntries = 128

    /// Read project terms for `workingDirectory` through the injected file-system seam.
    ///
    /// - Parameters:
    ///   - workingDirectory: the focused project's directory; empty/invalid answers `[]`.
    ///   - fileSystem: metadata-only seam (home, existence, directory listing).
    ///   - limit: maximum terms returned (clamped to 1...`DictationContextBuilder.maximumEntries`).
    /// - Returns: deterministic ordered terms, project/directory names first.
    public static func read(
        workingDirectory: String,
        fileSystem: any HarnessSkillFileSystem,
        limit: Int = 24
    ) -> [String] {
        let normalized = normalizePath(workingDirectory)
        guard !normalized.isEmpty else { return [] }
        let boundedLimit = max(1, min(limit, DictationContextBuilder.maximumEntries))
        let root = projectRoot(startingAt: normalized, fileSystem: fileSystem)

        var terms: [String] = []
        var seen = Set<String>()

        func add(_ raw: String) {
            guard terms.count < boundedLimit else { return }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard DictationContextBuilder.isSafePhrase(trimmed) else { return }
            let key = trimmed.lowercased()
            guard seen.insert(key).inserted else { return }
            terms.append(trimmed)
        }

        add(lastComponent(workingDirectory: normalized))
        add(lastComponent(workingDirectory: root))

        let entries = fileSystem.contentsOfDirectory(atPath: root).sorted()
        var scanned = 0
        for name in entries {
            if scanned >= maximumScannedEntries || terms.count >= boundedLimit { break }
            scanned += 1
            if name.hasPrefix(".") { continue }
            let path = root == "/" ? "/" + name : root + "/" + name
            if fileSystem.isDirectory(atPath: path) {
                if skippedDirectories.contains(name.lowercased()) { continue }
            }
            add(name)
        }
        return terms
    }

    private static func normalizePath(_ path: String) -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty || path.hasPrefix("/") else { return "" }
        if path.hasPrefix("/") {
            return "/" + parts.joined(separator: "/")
        }
        return parts.joined(separator: "/")
    }

    private static func lastComponent(workingDirectory path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? ""
    }

    private static func parent(of path: String) -> String? {
        if path == "/" || path.isEmpty { return nil }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count > 1 else {
            return path.hasPrefix("/") ? "/" : nil
        }
        let joined = parts.dropLast().joined(separator: "/")
        return path.hasPrefix("/") ? "/" + joined : joined
    }

    private static func join(_ base: String, _ component: String) -> String {
        base == "/" ? "/" + component : base + "/" + component
    }

    /// Walk up at most ``maximumLevelsUp`` ancestors looking for a `.git` marker; without one,
    /// the working directory itself is the project scope.
    private static func projectRoot(
        startingAt workingDirectory: String, fileSystem: any HarnessSkillFileSystem
    ) -> String {
        var current = workingDirectory
        var levels = 0
        while levels <= maximumLevelsUp {
            if fileSystem.exists(atPath: join(current, ".git")) {
                return current
            }
            guard let next = parent(of: current), next != current else { break }
            current = next
            levels += 1
        }
        return workingDirectory
    }
}
