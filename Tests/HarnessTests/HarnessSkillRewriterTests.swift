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

import VoccaCore
import XCTest

final class HarnessSkillRewriterTests: XCTestCase {
    private func catalog(
        _ flavor: HarnessFlavor, _ skills: [HarnessSkill]
    ) -> HarnessSkillCatalog {
        HarnessSkillCatalog(flavor: flavor, skills: skills)
    }

    private func claudeCatalog() -> HarnessSkillCatalog {
        catalog(
            .claudeCode,
            [
                HarnessSkill(id: "vocca-report"),
                HarnessSkill(id: "tech-plan"),
                HarnessSkill(id: "prd-generator"),
                HarnessSkill(id: "code-review"),
                HarnessSkill(id: "vocca-begin"),
                HarnessSkill(id: "vocca-begin-fast"),
                HarnessSkill(id: "deploy", kind: .command),
            ])
    }

    func testClaudeExplicitUseRewritesToSlashCommandWithArguments() {
        let rewritten = claudeCatalog().rewrite("use the vocca report skill bug 12")
        XCTAssertEqual(rewritten, "/vocca-report bug 12")
    }

    func testPleaseAndConnectorAndPolitenessAreStripped() {
        XCTAssertEqual(
            claudeCatalog().rewrite(
                "please use the prd generator skill for the onboarding flow"),
            "/prd-generator the onboarding flow")
        XCTAssertEqual(
            claudeCatalog().rewrite(
                "I want you to use the tech plan skill to plan this feature"),
            "/tech-plan plan this feature")
        XCTAssertEqual(
            claudeCatalog().rewrite("please vocca report bug 12"),
            "/vocca-report bug 12")
        XCTAssertEqual(
            claudeCatalog().rewrite("use the deploy command for staging"),
            "/deploy staging")
    }

    func testLeadingBareSkillNameRewritesWithRemainingText() {
        XCTAssertEqual(
            claudeCatalog().rewrite("vocca report bug 12"),
            "/vocca-report bug 12")
        XCTAssertEqual(
            claudeCatalog().rewrite("code review check auth."),
            "/code-review check auth")
    }

    func testSpokenSlashMarkerAndAlreadyInvokedTextAreIdempotent() {
        XCTAssertEqual(
            claudeCatalog().rewrite("slash vocca report bug twelve"),
            "/vocca-report bug twelve")
        XCTAssertEqual(
            claudeCatalog().rewrite("skill vocca report bug 12"),
            "/vocca-report bug 12")
        XCTAssertEqual(
            claudeCatalog().rewrite("/code-review check auth"),
            "/code-review check auth")
        XCTAssertEqual(
            claudeCatalog().rewrite("/vocca-report bug 12"),
            "/vocca-report bug 12")
    }

    func testTrailingUsingFormPutsArgumentsBeforeTheCommand() {
        XCTAssertEqual(
            claudeCatalog().rewrite("check the auth changes using the code review skill"),
            "/code-review check the auth changes")
        XCTAssertEqual(
            claudeCatalog().rewrite("check auth via the code review skill"),
            "/code-review check auth")
    }

    func testLongestSkillNameWins() {
        XCTAssertEqual(
            claudeCatalog().rewrite("use the vocca begin fast skill for issue 3"),
            "/vocca-begin-fast issue 3")
        XCTAssertEqual(
            claudeCatalog().rewrite("use the vocca begin skill for issue 3"),
            "/vocca-begin issue 3")
    }

    func testCodexUsesDollarPrefix() {
        let codex = catalog(.codex, [HarnessSkill(id: "tech-plan")])
        XCTAssertEqual(
            codex.rewrite("use the tech plan skill for this feature"),
            "$tech-plan this feature")
        XCTAssertEqual(codex.rewrite("$tech-plan this feature"), "$tech-plan this feature")
    }

    func testOpenCodeUsesAtForSkillsAndSlashForCommands() {
        let openCode = catalog(
            .openCode,
            [
                HarnessSkill(id: "vocca-report"),
                HarnessSkill(id: "deploy", kind: .command),
            ])
        XCTAssertEqual(
            openCode.rewrite("use the vocca report skill bug 12"),
            "@vocca-report bug 12")
        XCTAssertEqual(
            openCode.rewrite("use the deploy command for staging"),
            "/deploy staging")
        XCTAssertEqual(openCode.rewrite("@vocca-report bug 12"), "@vocca-report bug 12")
    }

    func testNoExplicitMentionLeavesTextUnchanged() {
        let c = claudeCatalog()
        XCTAssertEqual(
            c.rewrite("this tech plan for the release looks good"),
            "this tech plan for the release looks good")
        XCTAssertEqual(
            c.rewrite("we should use the tech plan skill later"),
            "we should use the tech plan skill later")
        XCTAssertEqual(
            c.rewrite("use the unknown skill to do stuff"),
            "use the unknown skill to do stuff")
        XCTAssertEqual(c.rewrite("vocca report"), "/vocca-report")
        XCTAssertEqual(c.rewrite(""), "")
    }

    func testUseTheSkillNameAndLeadingTheAndExecuteCues() {
        XCTAssertEqual(
            claudeCatalog().rewrite("use the skill vocca report to check auth"),
            "/vocca-report check auth")
        XCTAssertEqual(
            claudeCatalog().rewrite("the vocca report skill bug 12"),
            "/vocca-report bug 12")
        XCTAssertEqual(
            claudeCatalog().rewrite("execute the tech plan skill for this"),
            "/tech-plan this")
    }

    func testASRSpellingSlipsMatchTheSkillWithFuzzyThresholds() {
        XCTAssertEqual(
            claudeCatalog().rewrite(". Use the vocal report skill bug twelven."),
            "/vocca-report bug twelven")
        XCTAssertEqual(
            claudeCatalog().rewrite("vocal report bug 12"),
            "/vocca-report bug 12")
        XCTAssertEqual(
            claudeCatalog().rewrite("use the tech plane skill for this"),
            "/tech-plan this")
        // Single-token direct-leading names stay exact-only: "preview ..." must not invoke
        // the code-review skill.
        let single = catalog(.claudeCode, [HarnessSkill(id: "review")])
        XCTAssertEqual(single.rewrite("preview the changes"), "preview the changes")
    }

    func testFuzzyThresholdDoesNotMatchUnrelatedWords() {
        let c = claudeCatalog()
        XCTAssertEqual(
            c.rewrite("use the safety report skill"),
            "use the safety report skill")
        XCTAssertEqual(
            c.rewrite("use the manifest report skill"),
            "use the manifest report skill")
    }

    func testEmptyCatalogAndUnsupportedCommandKindLeaveTextUnchanged() {
        XCTAssertEqual(
            catalog(.claudeCode, []).rewrite("use the vocca report skill bug 12"),
            "use the vocca report skill bug 12")
        let codexCommands = catalog(.codex, [HarnessSkill(id: "deploy", kind: .command)])
        XCTAssertEqual(
            codexCommands.rewrite("use the deploy command for staging"),
            "use the deploy command for staging")
    }
}
