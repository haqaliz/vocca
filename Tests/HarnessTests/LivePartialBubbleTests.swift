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
import VoccaUI
import XCTest

/// `live-partials` M3: the live transcript bubble's copy/predicate pins, the Speech-tab toggle
/// persistence, the store's disabled-drop behavior, and the source pins for the window-server
/// view/page/root wiring.
@MainActor
final class LivePartialBubbleTests: XCTestCase {

    // MARK: - Copy and predicate

    func testLivePartialBubblePredicateAndLabelArePinned() {
        XCTAssertFalse(WidgetCopy.shouldShowLivePartialBubble(nil), "no partial, no bubble")
        XCTAssertFalse(WidgetCopy.shouldShowLivePartialBubble(""), "empty text is never a box")
        XCTAssertTrue(WidgetCopy.shouldShowLivePartialBubble("hel"))
        XCTAssertTrue(WidgetCopy.shouldShowLivePartialBubble("hello "))
        XCTAssertEqual(WidgetCopy.livePartialBubbleLabel("hel"), "Live transcript: hel")
        XCTAssertEqual(
            WidgetCopy.livePartialBubbleLabel("  padded  "),
            "Live transcript:   padded  ",
            "the label carries the partial byte-for-byte — never trimmed")
    }

    func testSpeechTabCopyForLiveWordsIsPinned() {
        XCTAssertEqual(SpeechTabCopy.livePartialsSectionTitle, "Live words")
        XCTAssertEqual(SpeechTabCopy.livePartialsToggleLabel, "Show live words while recording")
        XCTAssertEqual(
            SpeechTabCopy.livePartialsDetail,
            "Provisional words appear beneath the widget as you speak. Only the final text is "
                + "typed into your app.")
    }

    // MARK: - Persisted setting

    func testPersistedLivePartialsSettingDefaultsOnAndRoundTrips() {
        var reports: [String] = []
        XCTAssertTrue(
            PersistedSettings.decodeLivePartialsEnabled(nil, onInvalidValue: { reports.append($0) }),
            "absent is the shipped default — on")
        XCTAssertEqual(reports, [], "absent is the normal path and must be silent")

        XCTAssertTrue(
            PersistedSettings.decodeLivePartialsEnabled(
                PersistedSettings.encodeLivePartialsEnabled(true),
                onInvalidValue: { reports.append($0) }))
        XCTAssertFalse(
            PersistedSettings.decodeLivePartialsEnabled(
                PersistedSettings.encodeLivePartialsEnabled(false),
                onInvalidValue: { reports.append($0) }))
        XCTAssertEqual(reports, [], "valid values decode silently")

        let fallback = PersistedSettings.decodeLivePartialsEnabled(
            "sideways", onInvalidValue: { reports.append($0) })
        XCTAssertTrue(fallback, "unreadable keeps the default on")
        XCTAssertEqual(reports.count, 1, "unreadable is reported exactly once")
        XCTAssertTrue(reports[0].contains("sideways"))
    }

    func testUserDefaultsStorePersistsLivePartialsChoiceAcrossInstances() {
        let name = "vocca-live-partials-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        XCTAssertEqual(
            UserDefaultsSettingsStore.livePartialsEnabledKey, "settings.livePartialsEnabled",
            "the key is the file format — pinned as a literal")
        let fresh = UserDefaultsSettingsStore(defaults: defaults)
        XCTAssertTrue(fresh.livePartialsEnabled(), "fresh install: live words on")

        fresh.setLivePartialsEnabled(false)
        let reread = UserDefaultsSettingsStore(defaults: defaults)
        XCTAssertFalse(reread.livePartialsEnabled(), "a written off choice survives relaunch")

        reread.setLivePartialsEnabled(true)
        XCTAssertTrue(UserDefaultsSettingsStore(defaults: defaults).livePartialsEnabled())
    }

    // MARK: - Store behavior

    func testStoreDropsPartialsWhenDisabledAndAcceptsWhenEnabled() {
        let clock = TestClock()
        let store = WidgetStateStore(clock: clock)
        store.fold(.state(.recording))

        store.presentPartial("hello")
        XCTAssertEqual(store.state.partialText, "hello", "default on accepts the partial")

        store.setLivePartialsEnabled(false)
        XCTAssertFalse(store.livePartialsEnabled)
        XCTAssertNil(
            store.state.partialText,
            "turning live words off mid-session clears the partial already on screen")
        store.presentPartial("hello world")
        XCTAssertNil(
            store.state.partialText,
            "with the toggle off, later partials do not fold into the widget state")

        store.setLivePartialsEnabled(true)
        XCTAssertTrue(store.livePartialsEnabled)
        store.presentPartial("hello world")
        XCTAssertEqual(store.state.partialText, "hello world")
    }

    // MARK: - View / page / wiring source pins

    func testTheWidgetViewHidesTheLiveBubbleSoRecordingKeepsItsCompactStyle() throws {
        let root = try PackageRootLocator.find(from: #filePath)
        let source = SwiftSourceScanner.stripComments(
            from: try String(
                contentsOf: root.appendingPathComponent("Sources/VoccaUI/WidgetView.swift"),
                encoding: .utf8))
        XCTAssertFalse(
            source.contains("livePartialBubble"),
            "the floating recording pill must not render a live bubble")
        XCTAssertFalse(
            source.contains("store.state.partialText"),
            "WidgetView no longer reads partialText for display")
        XCTAssertTrue(source.contains("pillBody"), "the pill keeps its original compact body")
        XCTAssertTrue(source.contains("replyBubble("), "the converse reply bubble is untouched")
    }

    func testTheSpeechPageRendersTheToggleAndTheRootWiresIt() throws {
        let root = try PackageRootLocator.find(from: #filePath)
        let page = SwiftSourceScanner.stripComments(
            from: try String(
                contentsOf: root.appendingPathComponent(
                    "Sources/VoccaUI/Speech/SpeechSettingsPage.swift"),
                encoding: .utf8))
        for needle in [
            "SpeechTabCopy.livePartialsSectionTitle", "SpeechTabCopy.livePartialsToggleLabel",
            "SpeechTabCopy.livePartialsDetail", "bindings.isLivePartialsEnabled()",
            "bindings.setLivePartialsEnabled(",
        ] {
            XCTAssertTrue(page.contains(needle), "Speech page missing \(needle)")
        }

        let bootstrapSource = SwiftSourceScanner.stripComments(
            from: try String(
                contentsOf: root.appendingPathComponent("Sources/VoccaBootstrap/AppBootstrap.swift"),
                encoding: .utf8))
        let header = "public func showSettings()"
        guard let start = bootstrapSource.range(of: header) else {
            return XCTFail("showSettings() must exist")
        }
        var depth = 0
        var body = ""
        for character in bootstrapSource[start.upperBound...] {
            if character == "{" { depth += 1 }
            if depth > 0 { body.append(character) }
            if character == "}" {
                depth -= 1
                if depth == 0 { break }
            }
        }
        XCTAssertTrue(
            body.contains("isLivePartialsEnabled:"),
            "showSettings must wire the Speech toggle's read to the root")
        XCTAssertTrue(
            body.contains("setLivePartialsEnabled:"),
            "showSettings must wire the Speech toggle's write to the root")
        XCTAssertTrue(
            bootstrapSource.contains("widgetStore.setLivePartialsEnabled(settings?.livePartialsEnabled() ?? true)"),
            "the root initialises its widget store from the persisted choice")
    }
}
