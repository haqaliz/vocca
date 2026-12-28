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
import XCTest

struct RecordedLiveEdit: Equatable, Sendable {
    let deleteCount: Int
    let insertion: String
    let target: TargetContext

    func applying(to field: inout String) {
        if deleteCount > 0 { field.removeLast(deleteCount) }
        field += insertion
    }
}

actor RecordingLiveTextOutput: LiveTextOutput {
    private(set) var edits: [RecordedLiveEdit] = []
    private var refuse = false

    init(refuse: Bool = false) {
        self.refuse = refuse
    }

    func setRefuse(_ refuse: Bool) {
        self.refuse = refuse
    }

    func replaceBeforeCaret(
        deleteCount: Int, insertion: String, in target: TargetContext
    ) async -> Bool {
        if refuse { return false }
        edits.append(
            RecordedLiveEdit(deleteCount: deleteCount, insertion: insertion, target: target))
        return true
    }
}

final class LiveTextStreamingTests: XCTestCase {

    private func target() -> TargetContext {
        TargetContext(bundleID: "com.example.Notes", windowTitle: "Draft", isSecureInput: false)
    }

    func testLiveTextEditPlanKeepsTheCommonPrefixAndReplacesTheSuffix() {
        XCTAssertEqual(
            LiveTextEdit.plan(from: "", to: "hel"), LiveTextEdit(deleteCount: 0, insertion: "hel"))
        XCTAssertEqual(
            LiveTextEdit.plan(from: "hel", to: "hello"),
            LiveTextEdit(deleteCount: 0, insertion: "lo"))
        XCTAssertEqual(
            LiveTextEdit.plan(from: "hello", to: "help"),
            LiveTextEdit(deleteCount: 2, insertion: "p"))
        XCTAssertEqual(
            LiveTextEdit.plan(from: "good morning", to: "good evening"),
            LiveTextEdit(deleteCount: 7, insertion: "evening"))
        XCTAssertEqual(
            LiveTextEdit.plan(from: "same", to: "same"), LiveTextEdit(deleteCount: 0, insertion: ""))
    }

    func testSessionStreamsCumulativePartialsAndCommitsTheCleanedFinal() async {
        let output = RecordingLiveTextOutput()
        let session = LiveTextStreamingSession(output: output)
        let target = target()
        var field = "prefix: "

        await session.present("hello", in: target)
        await session.present("hello world", in: target)
        await session.present("hello world", in: target)
        await session.present("", in: target)
        var edits = await output.edits
        XCTAssertEqual(edits.map(\.deleteCount), [0, 0])
        XCTAssertEqual(edits.map(\.insertion), ["hello", " world"])
        for edit in edits { edit.applying(to: &field) }
        XCTAssertEqual(field, "prefix: hello world")

        let committed = await session.commit("Hello world.", in: target)
        XCTAssertTrue(committed)
        edits = await output.edits
        let commit = try! XCTUnwrap(edits.last)
        commit.applying(to: &field)
        XCTAssertEqual(field, "prefix: Hello world.")
        XCTAssertEqual(commit.target, target)

        let secondCommit = await session.commit("Hello world.", in: target)
        XCTAssertFalse(secondCommit, "nothing is streamed after the final commit")
    }

    func testSessionClearDeletesTheShownProvisionalTextAndIsIdempotent() async {
        let output = RecordingLiveTextOutput()
        let session = LiveTextStreamingSession(output: output)
        let target = target()
        var field = "abc"

        await session.present("abcde", in: target)
        for edit in await output.edits { edit.applying(to: &field) }
        XCTAssertEqual(field, "abcabcde")

        await session.clear()
        var edits = await output.edits
        XCTAssertEqual(edits.last?.deleteCount, 5)
        XCTAssertEqual(edits.last?.insertion, "")
        edits.last?.applying(to: &field)
        XCTAssertEqual(field, "abc")

        await session.clear()
        let after = await output.edits
        XCTAssertEqual(after.count, edits.count, "a second clear posts nothing")
    }

    func testSessionRefusesSecureInputNoTargetAndRefusedEdits() async {
        let output = RecordingLiveTextOutput()
        let session = LiveTextStreamingSession(output: output)
        await session.present(
            "secret",
            in: TargetContext(bundleID: "com.apple.Terminal", windowTitle: nil, isSecureInput: true))
        await session.present(
            "nowhere", in: TargetContext(bundleID: nil, windowTitle: nil, isSecureInput: false))
        var edits = await output.edits
        XCTAssertTrue(edits.isEmpty, "secure input and no focused field stream nothing")
        let committed = await session.commit("final", in: target())
        XCTAssertFalse(committed)
        let afterCommit = await output.edits
        XCTAssertTrue(afterCommit.isEmpty)

        await output.setRefuse(true)
        await session.present("hello", in: target())
        await session.clear()
        edits = await output.edits
        XCTAssertTrue(edits.isEmpty, "a refused edit leaves no shown text to clear")
    }

    func testTheCompositionRootWiresDirectInputStreamingIntoTheDictationPipeline() throws {
        let root = try PackageRootLocator.find(from: #filePath)
        let source = SwiftSourceScanner.stripComments(
            from: try String(
                contentsOf: root.appendingPathComponent("Sources/VoccaBootstrap/AppBootstrap.swift"),
                encoding: .utf8))
        for needle in [
            "LiveTextStreamingSession(output: KeystrokeLiveTextOutput())",
            "liveText: liveTextSession,",
            "liveTextEnabled: { liveTextGate.isEnabled },",
            "root.liveTextSession = liveTextSession",
            "await liveTextSession.clear()",
        ] {
            XCTAssertTrue(source.contains(needle), "AppBootstrap missing \(needle)")
        }
    }
}
