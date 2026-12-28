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
import VoccaContext
import VoccaCore
import XCTest

private final class ResolverTracker: @unchecked Sendable {
    var focusedPIDCalls = 0
    var workingDirectoryPIDs: [pid_t] = []
    var fsCalls = 0
}

private struct ResolverFileSystem: HarnessSkillFileSystem {
    var homeDirectory: String { "/nonexistent-home" }
    let directories: Set<String>
    let files: Set<String>
    let listings: [String: [String]]
    let tracker: ResolverTracker

    func exists(atPath path: String) -> Bool {
        tracker.fsCalls += 1
        return files.contains(path) || directories.contains(path)
    }

    func isDirectory(atPath path: String) -> Bool {
        tracker.fsCalls += 1
        return directories.contains(path)
    }

    func contentsOfDirectory(atPath path: String) -> [String] {
        tracker.fsCalls += 1
        return listings[path] ?? []
    }

    func readPrefix(atPath path: String, byteCount: Int) -> String? {
        tracker.fsCalls += 1
        return nil
    }
}

private func skillFileSystem(
    tracker: ResolverTracker, project: String = "/work/project"
) -> ResolverFileSystem {
    ResolverFileSystem(
        directories: [
            project, "\(project)/.git", "\(project)/.claude", "\(project)/.claude/skills",
            "\(project)/.claude/skills/vocca-report",
        ],
        files: ["\(project)/.claude/skills/vocca-report/SKILL.md"],
        listings: ["\(project)/.claude/skills": ["vocca-report"]],
        tracker: tracker)
}

private func projectsFileSystem(
    tracker: ResolverTracker, projects: [String: [String]]
) -> ResolverFileSystem {
    var directories: Set<String> = []
    var files: Set<String> = []
    var listings: [String: [String]] = [:]
    for (project, ids) in projects {
        directories.insert(project)
        directories.insert("\(project)/.git")
        directories.insert("\(project)/.claude")
        directories.insert("\(project)/.claude/skills")
        var names: [String] = []
        for id in ids {
            names.append(id)
            directories.insert("\(project)/.claude/skills/\(id)")
            files.insert("\(project)/.claude/skills/\(id)/SKILL.md")
        }
        listings["\(project)/.claude/skills"] = names
    }
    return ResolverFileSystem(
        directories: directories, files: files, listings: listings, tracker: tracker)
}

private final class ResolverStubAXContext: ContextAXReading, @unchecked Sendable {
    var pidCalls = 0
    var pid: pid_t?

    func readContext() -> RawContextRead? { nil }
    func focusedProcessIdentifier() -> pid_t? {
        pidCalls += 1
        return pid
    }
}

private final class ResolverStubSecureInput: ContextSecureInputReading, @unchecked Sendable {
    let active: Bool
    init(active: Bool) { self.active = active }
    func isSecureInputActive() -> Bool { active }
}

final class HarnessDetectorTests: XCTestCase {
    func testDescendantsAreBreadthFirstSortedByPIDAndIgnoreRootAndOrphans() {
        let entries = [
            HarnessProcessEntry(pid: 4, parentPID: 2),
            HarnessProcessEntry(pid: 3, parentPID: 1),
            HarnessProcessEntry(pid: 2, parentPID: 1),
            HarnessProcessEntry(pid: 1, parentPID: 0),
            HarnessProcessEntry(pid: 5, parentPID: 2),
            HarnessProcessEntry(pid: 6, parentPID: 99),
        ]
        let descendants = HarnessProcessRead.descendants(of: 1, in: entries)
        XCTAssertEqual(descendants.map(\.pid), [2, 3, 4, 5])
        XCTAssertFalse(descendants.contains { $0.pid == 1 })
    }

    func testDetectPicksNearestKnownHarnessAndIgnoresUnknownNames() {
        XCTAssertEqual(
            HarnessDetector.flavor(forExecutableName: "Claude"), .claudeCode)
        XCTAssertEqual(HarnessDetector.flavor(forExecutableName: "opencode"), .openCode)
        XCTAssertEqual(HarnessDetector.flavor(forExecutableName: "codex"), .codex)
        XCTAssertNil(HarnessDetector.flavor(forExecutableName: "zsh"))

        let match = HarnessDetector.detect(descendants: [
            HarnessNamedProcess(pid: 10, name: "zsh"),
            HarnessNamedProcess(pid: 11, name: "claude"),
            HarnessNamedProcess(pid: 12, name: "opencode"),
        ])
        XCTAssertEqual(match?.flavor, .claudeCode)
        XCTAssertEqual(match?.pid, 11)
        XCTAssertNil(HarnessDetector.detect(descendants: []))
    }

    func testLibprocReadsTheCurrentProcessAndFailsQuietlyForAnInvalidPID() {
        let entries = HarnessProcessRead.libprocEntries()
        XCTAssertTrue(
            entries.contains { $0.pid == getpid() },
            "the current test process should be in the libproc process table")
        let name = HarnessProcessRead.executableName(pid: getpid())
        XCTAssertNotNil(name)
        XCTAssertFalse((name ?? "").isEmpty)
        XCTAssertNil(HarnessProcessRead.executableName(pid: -1))
        XCTAssertEqual(HarnessProcessRead.descendants(of: -1, in: []), [])
    }

    func testAccessibilityContextFocusedPIDRefusesSecureInputBeforeAX() {
        let ax = ResolverStubAXContext()
        ax.pid = 4242
        let active = AccessibilityContext(
            axRead: ax, secureInputRead: ResolverStubSecureInput(active: true))
        XCTAssertNil(active.focusedProcessIdentifier())
        XCTAssertEqual(ax.pidCalls, 0, "Secure Input must refuse before the AX read")

        let inactive = AccessibilityContext(
            axRead: ax, secureInputRead: ResolverStubSecureInput(active: false))
        XCTAssertEqual(inactive.focusedProcessIdentifier(), 4242)
        XCTAssertEqual(ax.pidCalls, 1)
    }

    func testResolverRewritesOnlyInsideADetectedHarnessWithProjectSkills() {
        let tracker = ResolverTracker()
        let resolver = HarnessSkillResolver(
            focusedProcessIdentifier: {
                tracker.focusedPIDCalls += 1
                return 100
            },
            workingDirectory: { pid in
                tracker.workingDirectoryPIDs.append(pid)
                return pid == 201 ? "/work/project" : nil
            },
            processEntries: {
                [
                    HarnessProcessEntry(pid: 100, parentPID: 1),
                    HarnessProcessEntry(pid: 200, parentPID: 100),
                    HarnessProcessEntry(pid: 201, parentPID: 200),
                ]
            },
            processName: { pid in
                switch pid {
                case 200: return "zsh"
                case 201: return "claude"
                default: return nil
                }
            },
            fileSystem: skillFileSystem(tracker: tracker))
        let target = TargetContext(
            bundleID: "com.apple.Terminal", windowTitle: "project", isSecureInput: false)

        XCTAssertEqual(
            resolver.rewrite("use the vocca report skill bug 12", in: target),
            "/vocca-report bug 12")
        XCTAssertEqual(tracker.workingDirectoryPIDs.first, 201)
        XCTAssertGreaterThan(tracker.fsCalls, 0)
        XCTAssertEqual(
            resolver.rewrite("just a normal sentence", in: target), "just a normal sentence")
    }

    func testResolverFallsBackToFocusedWorkingDirectoryWhenHarnessCWDIsNil() {
        let tracker = ResolverTracker()
        let resolver = HarnessSkillResolver(
            focusedProcessIdentifier: { 100 },
            workingDirectory: { pid in pid == 100 ? "/work/project" : nil },
            processEntries: {
                [
                    HarnessProcessEntry(pid: 100, parentPID: 1),
                    HarnessProcessEntry(pid: 201, parentPID: 100),
                ]
            },
            processName: { $0 == 201 ? "opencode" : "zsh" },
            fileSystem: skillFileSystem(tracker: tracker))
        let target = TargetContext(
            bundleID: "com.apple.Terminal", windowTitle: "project", isSecureInput: false)
        XCTAssertEqual(
            resolver.rewrite("use the vocca report skill bug 12", in: target),
            "@vocca-report bug 12")
    }

    func testResolverLeavesTextUnchangedOnSecureInputNoTargetNoHarnessOrNoSkills() {
        let tracker = ResolverTracker()
        let base = HarnessSkillResolver(
            focusedProcessIdentifier: {
                tracker.focusedPIDCalls += 1
                return 100
            },
            workingDirectory: { _ in "/work/project" },
            processEntries: {
                [
                    HarnessProcessEntry(pid: 100, parentPID: 1),
                    HarnessProcessEntry(pid: 201, parentPID: 100),
                ]
            },
            processName: { $0 == 201 ? "claude" : "zsh" },
            fileSystem: skillFileSystem(tracker: tracker))
        let secureTarget = TargetContext(
            bundleID: "com.apple.Terminal", windowTitle: nil, isSecureInput: true)
        XCTAssertEqual(
            base.rewrite("use the vocca report skill bug 12", in: secureTarget),
            "use the vocca report skill bug 12")
        XCTAssertEqual(tracker.focusedPIDCalls, 0, "Secure Input refuses before any pid read")

        let noTarget = TargetContext(bundleID: nil, windowTitle: nil, isSecureInput: false)
        XCTAssertEqual(
            base.rewrite("use the vocca report skill bug 12", in: noTarget),
            "use the vocca report skill bug 12")

        let normalTarget = TargetContext(
            bundleID: "com.apple.Notes", windowTitle: "Notes", isSecureInput: false)
        let noHarness = HarnessSkillResolver(
            focusedProcessIdentifier: { 100 },
            workingDirectory: { _ in "/work/project" },
            processEntries: {
                [
                    HarnessProcessEntry(pid: 100, parentPID: 1),
                    HarnessProcessEntry(pid: 201, parentPID: 100),
                ]
            },
            processName: { _ in "zsh" },
            fileSystem: skillFileSystem(tracker: tracker))
        XCTAssertEqual(
            noHarness.rewrite("use the vocca report skill bug 12", in: normalTarget),
            "use the vocca report skill bug 12")

        let noSkills = HarnessSkillResolver(
            focusedProcessIdentifier: { 100 },
            workingDirectory: { _ in "/work/project" },
            processEntries: {
                [
                    HarnessProcessEntry(pid: 100, parentPID: 1),
                    HarnessProcessEntry(pid: 201, parentPID: 100),
                ]
            },
            processName: { $0 == 201 ? "claude" : "zsh" },
            fileSystem: ResolverFileSystem(
                directories: ["/work/project"], files: [], listings: [:], tracker: tracker))
        XCTAssertEqual(
            noSkills.rewrite("use the vocca report skill bug 12", in: normalTarget),
            "use the vocca report skill bug 12")
    }

    func testAppBootstrapWiresTheLocalHarnessSkillResolverIntoDictationOnly() throws {
        let root = try PackageRootLocator.find(from: #filePath)
        let source = try String(
            contentsOf: root.appendingPathComponent("Sources/VoccaBootstrap/AppBootstrap.swift"),
            encoding: .utf8)
        XCTAssertTrue(source.contains("let harnessSkillResolver = HarnessSkillResolver("))
        XCTAssertTrue(source.contains("focusedProcessIdentifier: { accessibilityContext.focusedProcessIdentifier() }"))
        XCTAssertTrue(source.contains("if sessionKind == .dictation {"))
        XCTAssertTrue(source.contains("skillInvocation = { text, target in harnessSkillResolver.rewrite(text, in: target) }"))
        XCTAssertTrue(source.contains("skillInvocation: skillInvocation"))
    }

    func testResolverScansEveryHarnessSessionAndPicksTheProjectWithTheNamedSkill() {
        let tracker = ResolverTracker()
        let resolver = HarnessSkillResolver(
            focusedProcessIdentifier: { 100 },
            workingDirectory: { pid in
                switch pid {
                case 200: return "/work/alpha"
                case 201: return "/work/valve"
                default: return nil
                }
            },
            processEntries: {
                [
                    HarnessProcessEntry(pid: 100, parentPID: 1),
                    HarnessProcessEntry(pid: 200, parentPID: 100),
                    HarnessProcessEntry(pid: 201, parentPID: 100),
                ]
            },
            processName: { pid in
                switch pid {
                case 200: return "claude"
                case 201: return "opencode"
                default: return "zsh"
                }
            },
            fileSystem: projectsFileSystem(
                tracker: tracker,
                projects: [
                    "/work/alpha": ["alpha-skill"],
                    "/work/valve": ["vocca-report"],
                ]))
        let target = TargetContext(
            bundleID: "dev.warp.Warp-Stable", windowTitle: nil, isSecureInput: false)
        XCTAssertEqual(
            resolver.rewrite("use the vocca report skill bug 12", in: target),
            "@vocca-report bug 12",
            "the matching project wins even when another harness session is listed first")
        XCTAssertEqual(
            resolver.rewrite("use the alpha skill", in: target),
            "/alpha-skill")
    }

    func testAmbiguousSkillUsesTitlePathOrFlavorHintBeforeMajorityFallback() {
        let tracker = ResolverTracker()
        let resolver = HarnessSkillResolver(
            focusedProcessIdentifier: { 100 },
            workingDirectory: { pid in
                switch pid {
                case 200: return "/work/alpha"
                case 201: return "/work/valve"
                default: return nil
                }
            },
            processEntries: {
                [
                    HarnessProcessEntry(pid: 100, parentPID: 1),
                    HarnessProcessEntry(pid: 200, parentPID: 100),
                    HarnessProcessEntry(pid: 201, parentPID: 100),
                ]
            },
            processName: { pid in
                switch pid {
                case 200: return "claude"
                case 201: return "opencode"
                default: return "zsh"
                }
            },
            fileSystem: projectsFileSystem(
                tracker: tracker,
                projects: [
                    "/work/alpha": ["shared-skill"],
                    "/work/valve": ["shared-skill"],
                ]))

        let pathTitle = TargetContext(
            bundleID: "dev.warp.Warp-Stable", windowTitle: "◑ valve", isSecureInput: false)
        XCTAssertEqual(
            resolver.rewrite("use the shared skill", in: pathTitle), "@shared-skill")

        let flavorTitle = TargetContext(
            bundleID: "dev.warp.Warp-Stable", windowTitle: "Claude", isSecureInput: false)
        XCTAssertEqual(
            resolver.rewrite("use the shared skill", in: flavorTitle), "/shared-skill")

        let noHint = TargetContext(
            bundleID: "dev.warp.Warp-Stable", windowTitle: nil, isSecureInput: false)
        XCTAssertEqual(
            resolver.rewrite("use the shared skill", in: noHint), "/shared-skill")
    }
}
