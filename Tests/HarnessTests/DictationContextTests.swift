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

private struct PlainEngine: ASREngine {
    let identity = EngineIdentity(id: "plain", displayName: "Plain", isLocal: true)
    var supportsStreaming: Bool { false }
    func prepare() async throws {}
    func transcribe(_ buffer: AudioBuffer) async throws -> Transcript {
        _ = buffer
        return Transcript(
            text: "plain output", segments: [], engine: identity, isFinal: true,
            audioDuration: 1.0)
    }
}

private actor ContextEngine: ASREngine {
    nonisolated let identity = EngineIdentity(
        id: "context-engine", displayName: "Context", isLocal: true)
    nonisolated var supportsStreaming: Bool { false }
    private(set) var seenContexts: [DictationContext] = []

    func prepare() async throws {}

    func transcribe(_ buffer: AudioBuffer) async throws -> Transcript {
        _ = buffer
        return Transcript(
            text: "ignored", segments: [], engine: identity, isFinal: true, audioDuration: 1.0)
    }

    func transcribe(_ buffer: AudioBuffer, context: DictationContext) async throws -> Transcript {
        _ = buffer
        seenContexts.append(context)
        return Transcript(
            text: "context:" + context.promptString, segments: [], engine: identity, isFinal: true,
            audioDuration: 1.0)
    }
}

private final class ReadCounter: @unchecked Sendable {
    var prefixReads = 0
}

private struct FakeProjectFileSystem: HarnessSkillFileSystem {
    var homeDirectory = "/nonexistent-home"
    var directories: Set<String> = []
    var files: Set<String> = []
    var listings: [String: [String]] = [:]
    let counter: ReadCounter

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
        _ = path
        _ = byteCount
        counter.prefixReads += 1
        return nil
    }
}

final class DictationContextTests: XCTestCase {
    private let ruleCloud = ReplacementRule(
        source: "cloud", replacement: "Claude", caseSensitive: false, wordBoundary: true)
    private let ruleMaya = ReplacementRule(
        source: "maya", replacement: "Maya", caseSensitive: false, wordBoundary: true)

    func testBuilderRanksDeduplicatesAndCanonicalizesContextDeterministically() throws {
        let builder = DictationContextBuilder()
        let skill = HarnessSkill(
            id: "vocca-report", kind: .skill, aliases: ["bug twelve", "vocca report"])
        let context = builder.build(
            consentGranted: true,
            dictionary: [ruleCloud, ruleMaya],
            projectTerms: [
                "vocca", "DictationBench.swift", ".env", "secrets.json", "api_key.txt", "Maya",
                "private.pem", "src",
            ],
            harnessSkills: [skill],
            corrections: ["Kai"])

        XCTAssertEqual(
            context.entries.map(\.phrase),
            [
                "Claude", "Maya", "vocca-report", "bug twelve", "vocca report", "vocca",
                "DictationBench.swift", "src", "Kai",
            ])
        XCTAssertEqual(
            context.entries.map(\.source),
            [
                .dictionary, .dictionary, .harnessSkill, .harnessSkill, .harnessSkill, .project,
                .project, .project, .correction,
            ])
        XCTAssertEqual(context.promptString, context.entries.map(\.phrase).joined(separator: " "))
        XCTAssertEqual(
            context.canonicalDescription.split(separator: "\n").count, context.entries.count)

        let first = context.canonicalDescription
        let second = builder.build(
            consentGranted: true,
            dictionary: [ruleCloud, ruleMaya],
            projectTerms: [
                "vocca", "DictationBench.swift", ".env", "secrets.json", "api_key.txt", "Maya",
                "private.pem", "src",
            ],
            harnessSkills: [skill],
            corrections: ["Kai"])
        XCTAssertEqual(first, second.canonicalDescription)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(context)
        let decoded = try JSONDecoder().decode(DictationContext.self, from: data)
        XCTAssertEqual(decoded, context)
    }

    func testConsentDeniedReturnsEmptyContext() {
        let context = DictationContextBuilder().build(
            consentGranted: false,
            dictionary: [ruleCloud],
            projectTerms: ["vocca"],
            harnessSkills: [HarnessSkill(id: "vocca-report")],
            corrections: ["Kai"])
        XCTAssertEqual(context, .empty)
        XCTAssertTrue(context.entries.isEmpty)
        XCTAssertEqual(context.promptString, "")
    }

    func testBuilderEnforcesCapsAndDropsUnsafeEntries() {
        let rules = (0..<70).map {
            ReplacementRule(
                source: "s\($0)", replacement: "term \($0)", caseSensitive: false,
                wordBoundary: true)
        }
        let context = DictationContextBuilder().build(
            consentGranted: true, dictionary: rules, projectTerms: [], harnessSkills: [])
        XCTAssertEqual(context.entries.count, DictationContextBuilder.maximumEntries)
        XCTAssertEqual(context.entries.first?.phrase, "term 0")
        XCTAssertEqual(context.entries.last?.phrase, "term 63")

        // Empty, overlength, path-like, hidden and secret-like phrases are all excluded.
        let unsafe = [
            "", "   ", "x".padding(toLength: 81, withPad: "a", startingAt: 0),
            "path/to/file", "C:\\secret", ".hidden", ".env", ".env.local", "id_rsa",
            "server.pem", "client.key", "api_key.txt", "my-password", "secrets", "token",
        ]
        for phrase in unsafe {
            XCTAssertFalse(
                DictationContextBuilder.isSafePhrase(phrase), "expected unsafe: \(phrase)")
        }
        for phrase in ["vocca-next", "DictationBench.swift", "fetch user profile", "Maya"] {
            XCTAssertTrue(
                DictationContextBuilder.isSafePhrase(phrase), "expected safe: \(phrase)")
        }
    }

    func testDefaultContextOverloadKeepsExistingEngineBehavior() async throws {
        let engine: any ASREngine = PlainEngine()
        let context = DictationContext(
            entries: [.init(phrase: "Claude", source: .dictionary)])
        let buffer = AudioBuffer(samples: [0, 0], sampleRate: 16_000)
        let transcript = try await engine.transcribe(buffer, context: context)
        XCTAssertEqual(transcript.text, "plain output")
    }

    func testContextCapableEngineReceivesContextThroughTheProtocol() async throws {
        let concrete = ContextEngine()
        let engine: any ASREngine = concrete
        let context = DictationContext(
            entries: [.init(phrase: "Claude", source: .dictionary)])
        let buffer = AudioBuffer(samples: [0, 0], sampleRate: 16_000)
        let transcript = try await engine.transcribe(buffer, context: context)
        XCTAssertEqual(transcript.text, "context:Claude")
        let seen = await concrete.seenContexts
        XCTAssertEqual(seen, [context])
    }

    func testProjectVocabularyReaderUsesMetadataOnlyAndFiltersSecrets() {
        let root = "/Users/test/my-project"
        let working = "\(root)/Sources/App"
        let counter = ReadCounter()
        let fileSystem = FakeProjectFileSystem(
            directories: [
                "/Users", "/Users/test", root, "\(root)/.git", working, "\(root)/src",
                "\(root)/node_modules",
            ],
            files: [
                "\(root)/Package.swift", "\(root)/README.md", "\(root)/.env",
                "\(root)/api_key.txt", "\(root)/secrets.json", "\(root)/server.pem",
            ],
            listings: [
                root: [
                    ".git", ".env", "Package.swift", "README.md", "api_key.txt", "node_modules",
                    "secrets.json", "server.pem", "src",
                ],
            ],
            counter: counter)

        let terms = ProjectVocabularyReader.read(
            workingDirectory: working, fileSystem: fileSystem, limit: 8)
        XCTAssertEqual(
            terms, ["App", "my-project", "Package.swift", "README.md", "src"])
        XCTAssertEqual(counter.prefixReads, 0, "context reader must never read file contents")
    }

    func testProjectVocabularyReaderFallsBackToWorkingDirectoryAndRespectsLimit() {
        let counter = ReadCounter()
        let working = "/tmp/scratch"
        let fileSystem = FakeProjectFileSystem(
            directories: [working],
            files: ["\(working)/a.txt", "\(working)/b.py"],
            listings: [working: ["a.txt", "b.py"]],
            counter: counter)

        XCTAssertEqual(
            ProjectVocabularyReader.read(workingDirectory: working, fileSystem: fileSystem),
            ["scratch", "a.txt", "b.py"])
        XCTAssertEqual(
            ProjectVocabularyReader.read(
                workingDirectory: working, fileSystem: fileSystem, limit: 1),
            ["scratch"])
        XCTAssertEqual(
            ProjectVocabularyReader.read(workingDirectory: "", fileSystem: fileSystem), [])
        XCTAssertEqual(counter.prefixReads, 0)
    }
}
