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

/// **The project-skill file-system seam — the one file in `VoccaContext/Skills` permitted to
/// name `FileManager`** (the `skills` row in `InjectionSeamBoundaryTests`' FileManager table).
///
/// Raw directory reads only. Root discovery, source precedence, id validation and id
/// deduplication live in ``HarnessSkillCatalogReader`` above it, over an injected seam, so every
/// decision is headless-testable without a temp directory.
public protocol HarnessSkillFileSystem: Sendable {
    /// The current user's home directory (used to locate personal skill folders).
    var homeDirectory: String { get }

    /// Whether anything exists at `path`.
    func exists(atPath path: String) -> Bool

    /// Whether a directory exists at `path`.
    func isDirectory(atPath path: String) -> Bool

    /// The entry names directly inside `path`; empty when unreadable.
    func contentsOfDirectory(atPath path: String) -> [String]

    /// The first `byteCount` bytes of a file decoded as UTF-8, or nil when unreadable. Used to
    /// read a skill's frontmatter only — never its instruction body.
    func readPrefix(atPath path: String, byteCount: Int) -> String?
}

/// The seam's only production implementation — translation with no decisions in it.
public struct DefaultHarnessSkillFileSystem: HarnessSkillFileSystem {
    public init() {}

    public var homeDirectory: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    public func exists(atPath path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    public func isDirectory(atPath path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            && isDirectory.boolValue
    }

    public func contentsOfDirectory(atPath path: String) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? []
    }

    public func readPrefix(atPath path: String, byteCount: Int) -> String? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: byteCount), !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
