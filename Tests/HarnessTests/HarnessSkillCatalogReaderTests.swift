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
import VoccaContext
import VoccaCore
import XCTest

/// In-memory `HarnessSkillFileSystem` for catalog decisions — no disk, no FileManager.
private struct FakeSkillFileSystem: HarnessSkillFileSystem {
    var homeDirectory: String = "/nonexistent-home"
    var directories: Set<String> = []
    var files: Set<String> = []
    var listings: [String: [String]] = [:]
    var prefixes: [String: String] = [:]

    func exists(atPath path: String) -> Bool {
        files.contains(path) || directories.contains(path)
    }

    func isDirectory(atPath path: String) -> Bool {
        directories.contains(path)
    }

    func contentsOfDirectory(atPath path: String) -> [String] {
        listings[path] ?? []
    }

    func readPrefix(atPath path: String, byteCount: Int) -> String? {
        prefixes[path]
    }
}

final class HarnessSkillCatalogReaderTests: XCTestCase {
    func testClaudeCatalogScansFromNestedWorkingDirectoryToGitRootAndSortsIDs() {
        let root = "/work/project"
        let fs = FakeSkillFileSystem(
            directories: [
                "/work", root, "\(root)/.git", "\(root)/apps", "\(root)/apps/web",
                "\(root)/.claude", "\(root)/.claude/skills", "\(root)/.claude/skills/vocca-report",
                "\(root)/.claude/skills/tech-plan", "\(root)/.claude/skills/bad name",
                "\(root)/.claude/skills/node_modules", "\(root)/.claude/commands",
            ],
            files: [
                "\(root)/.claude/skills/vocca-report/SKILL.md",
                "\(root)/.claude/skills/tech-plan/SKILL.md",
                "\(root)/.claude/skills/bad name/SKILL.md",
                "\(root)/.claude/skills/node_modules/SKILL.md",
                "\(root)/.claude/skills/flat-skill.md",
                "\(root)/.claude/skills/.hidden.md",
                "\(root)/.claude/skills/not-a-skill.md.bak",
                "\(root)/.claude/commands/deploy.md",
                "\(root)/.claude/commands/notes.txt",
            ],
            listings: [
                "\(root)/.claude/skills": [
                    "vocca-report", "tech-plan", "bad name", "node_modules", "flat-skill.md",
                    ".hidden.md", "not-a-skill.md.bak",
                ],
                "\(root)/.claude/commands": ["deploy.md", "notes.txt"],
            ])

        let catalog = HarnessSkillCatalogReader.read(
            flavor: .claudeCode, workingDirectory: "\(root)/apps/web", fileSystem: fs)

        XCTAssertEqual(catalog.flavor, .claudeCode)
        XCTAssertEqual(
            catalog.skills,
            [
                HarnessSkill(id: "deploy", kind: .command),
                HarnessSkill(id: "flat-skill", kind: .skill),
                HarnessSkill(id: "tech-plan", kind: .skill),
                HarnessSkill(id: "vocca-report", kind: .skill),
            ])
    }

    func testOpenCodeReadsItsOwnCompatAndCommandDirectories() {
        let root = "/work/opencode"
        let fs = FakeSkillFileSystem(
            directories: [
                root, "\(root)/.git", "\(root)/.opencode", "\(root)/.opencode/skills",
                "\(root)/.opencode/skills/review", "\(root)/.opencode/skills/deploy",
                "\(root)/.agents", "\(root)/.agents/skills", "\(root)/.agents/skills/agents-only",
                "\(root)/.claude", "\(root)/.claude/skills", "\(root)/.claude/skills/claude-only",
                "\(root)/.opencode/commands", "\(root)/.opencode/command",
            ],
            files: [
                "\(root)/.opencode/skills/review/SKILL.md",
                "\(root)/.opencode/skills/deploy/SKILL.md",
                "\(root)/.agents/skills/agents-only/SKILL.md",
                "\(root)/.claude/skills/claude-only/SKILL.md",
                "\(root)/.opencode/commands/ship.md",
                "\(root)/.opencode/command/legacy.md",
            ],
            listings: [
                "\(root)/.opencode/skills": ["review", "deploy"],
                "\(root)/.agents/skills": ["agents-only"],
                "\(root)/.claude/skills": ["claude-only"],
                "\(root)/.opencode/commands": ["ship.md"],
                "\(root)/.opencode/command": ["legacy.md"],
            ])

        let catalog = HarnessSkillCatalogReader.read(
            flavor: .openCode, workingDirectory: root, fileSystem: fs)

        XCTAssertEqual(
            catalog.skills.map(\.id),
            ["agents-only", "claude-only", "deploy", "legacy", "review", "ship"])
        XCTAssertEqual(
            catalog.skills.filter { $0.kind == .command }.map(\.id), ["legacy", "ship"])
        XCTAssertEqual(catalog.rewrite("use the review skill on this diff"), "@review this diff")
        XCTAssertEqual(catalog.rewrite("use the ship command for staging"), "/ship staging")
    }

    func testCodexReadsAgentsAndLegacyCodexDirsButNotOpenCode() {
        let root = "/work/codex"
        let fs = FakeSkillFileSystem(
            directories: [
                root, "\(root)/.git", "\(root)/.agents", "\(root)/.agents/skills",
                "\(root)/.agents/skills/tech-plan", "\(root)/.codex", "\(root)/.codex/skills",
                "\(root)/.codex/skills/legacy", "\(root)/.opencode", "\(root)/.opencode/skills",
                "\(root)/.opencode/skills/other",
            ],
            files: [
                "\(root)/.agents/skills/tech-plan/SKILL.md",
                "\(root)/.codex/skills/legacy/SKILL.md",
                "\(root)/.opencode/skills/other/SKILL.md",
            ],
            listings: [
                "\(root)/.agents/skills": ["tech-plan"],
                "\(root)/.codex/skills": ["legacy"],
                "\(root)/.opencode/skills": ["other"],
            ])

        let catalog = HarnessSkillCatalogReader.read(
            flavor: .codex, workingDirectory: root, fileSystem: fs)

        XCTAssertEqual(catalog.skills.map(\.id), ["legacy", "tech-plan"])
    }

    func testCloserDirectoryWinsDuplicatesAcrossDirectories() {
        let root = "/work/monorepo"
        let fs = FakeSkillFileSystem(
            directories: [
                root, "\(root)/.git", "\(root)/apps", "\(root)/apps/web",
                "\(root)/apps/web/.claude", "\(root)/apps/web/.claude/skills",
                "\(root)/apps/web/.claude/skills/review",
                "\(root)/.claude", "\(root)/.claude/skills", "\(root)/.claude/skills/review",
                "\(root)/.claude/skills/root-only",
            ],
            files: [
                "\(root)/apps/web/.claude/skills/review/SKILL.md",
                "\(root)/.claude/skills/review/SKILL.md",
                "\(root)/.claude/skills/root-only/SKILL.md",
            ],
            listings: [
                "\(root)/apps/web/.claude/skills": ["review"],
                "\(root)/.claude/skills": ["review", "root-only"],
            ])

        let catalog = HarnessSkillCatalogReader.read(
            flavor: .claudeCode, workingDirectory: "\(root)/apps/web", fileSystem: fs)
        XCTAssertEqual(catalog.skills.map(\.id), ["review", "root-only"])
    }

    func testWithoutGitRootOnlyWorkingDirectoryIsScanned() {
        let fs = FakeSkillFileSystem(
            directories: [
                "/work", "/work/scratch", "/work/.claude", "/work/.claude/skills",
                "/work/.claude/skills/parent-only",
            ],
            files: ["/work/.claude/skills/parent-only/SKILL.md"],
            listings: ["/work/.claude/skills": ["parent-only"]])

        let catalog = HarnessSkillCatalogReader.read(
            flavor: .claudeCode, workingDirectory: "/work/scratch", fileSystem: fs)
        XCTAssertEqual(catalog.skills, [])
    }

    func testPersonalHomeSkillsLoadAndProjectSkillsOverrideSameID() {
        let fs = FakeSkillFileSystem(
            homeDirectory: "/home/aliz",
            directories: [
                "/work/project", "/work/project/.git", "/work/project/.claude",
                "/work/project/.claude/skills", "/work/project/.claude/skills/team-skill",
                "/home/aliz/.claude", "/home/aliz/.claude/skills",
                "/home/aliz/.claude/skills/manifold-report",
                "/home/aliz/.claude/skills/team-skill",
            ],
            files: [
                "/work/project/.claude/skills/team-skill/SKILL.md",
                "/home/aliz/.claude/skills/manifold-report/SKILL.md",
                "/home/aliz/.claude/skills/team-skill/SKILL.md",
            ],
            listings: [
                "/work/project/.claude/skills": ["team-skill"],
                "/home/aliz/.claude/skills": ["manifold-report", "team-skill"],
            ])

        let catalog = HarnessSkillCatalogReader.read(
            flavor: .claudeCode, workingDirectory: "/work/project", fileSystem: fs)
        XCTAssertEqual(catalog.skills.map(\.id), ["manifold-report", "team-skill"])
        XCTAssertEqual(catalog.rewrite("use the manifold report skill bug 12"), "/manifold-report bug 12")
        XCTAssertEqual(catalog.rewrite("use the team skill"), "/team-skill")
    }

    func testFrontmatterTriggersAndEmptyArgumentsBecomeAliasesAndBareInvocation() {
        let root = "/work/vocca"
        let skillFile = "\(root)/.claude/skills/vocca-next/SKILL.md"
        let fs = FakeSkillFileSystem(
            directories: [
                root, "\(root)/.git", "\(root)/.claude", "\(root)/.claude/skills",
                "\(root)/.claude/skills/vocca-next",
            ],
            files: [skillFile],
            listings: ["\(root)/.claude/skills": ["vocca-next"]],
            prefixes: [
                skillFile: """
                ---
                name: vocca-next
                description: Pick next. Triggers on "vocca-next", "vn", "what's next", "next feature", "pick next".
                arguments: ""
                ---

                # Vocca Next
                """
            ])

        let catalog = HarnessSkillCatalogReader.read(
            flavor: .claudeCode, workingDirectory: root, fileSystem: fs)
        let skill = catalog.skills.first
        XCTAssertEqual(skill?.id, "vocca-next")
        XCTAssertEqual(skill?.acceptsArguments, false)
        XCTAssertEqual(
            skill?.aliases,
            ["vocca-next", "vn", "what's next", "next feature", "pick next"])
        XCTAssertEqual(
            catalog.rewrite(". Run the next scale for this project."), "/vocca-next")
        XCTAssertEqual(catalog.rewrite("what's next for vocca"), "/vocca-next")
        XCTAssertEqual(catalog.rewrite("run vn please"), "/vocca-next")
        XCTAssertEqual(catalog.rewrite("pick next skill"), "/vocca-next")
    }

    func testRealFileSystemAdapterReadsTempProject() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-skills-\(UUID().uuidString)")
        let skillDir = root.appendingPathComponent(".claude/skills/real-skill")
        try FileManager.default.createDirectory(at: skillDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try "# Real skill".write(
            to: skillDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let catalog = HarnessSkillCatalogReader.read(
            flavor: .claudeCode, workingDirectory: root.path,
            fileSystem: DefaultHarnessSkillFileSystem())
        XCTAssertTrue(catalog.skills.contains(HarnessSkill(id: "real-skill")))
        XCTAssertEqual(catalog.rewrite("use the real skill to fix it"), "/real-skill fix it")
    }
}
