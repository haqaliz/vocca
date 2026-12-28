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

/// `byok-cloud-stt` M3: cloud settings persistence, copy pins, egress copy, and source pins for
/// the Speech-tab section and composition wiring.
@MainActor
final class CloudSettingsTests: XCTestCase {

    func testPersistedCloudSettingsDefaultOffAndDeepgram() {
        var reports: [String] = []
        XCTAssertFalse(
            PersistedSettings.decodeCloudSTTEnabled(nil, onInvalidValue: { reports.append($0) }))
        XCTAssertEqual(reports, [], "absent cloud choice is the default and silent")
        XCTAssertEqual(
            PersistedSettings.cloudSTTDisabledValue,
            PersistedSettings.encodeCloudSTTEnabled(false))
        XCTAssertEqual(
            PersistedSettings.decodeCloudSTTEnabled(
                PersistedSettings.encodeCloudSTTEnabled(true), onInvalidValue: { reports.append($0) }),
            true)
        XCTAssertFalse(
            PersistedSettings.decodeCloudSTTEnabled("maybe", onInvalidValue: { reports.append($0) }),
            "unreadable is off — never enable egress on its own")
        XCTAssertEqual(reports.count, 1)
        XCTAssertTrue(reports[0].contains("maybe"))

        let providerReports = LogCollector()
        XCTAssertEqual(
            PersistedSettings.decodeCloudSTTProvider(
                nil, onInvalidValue: { providerReports.append($0) }),
            .deepgram)
        XCTAssertEqual(providerReports.entries, [])
        XCTAssertEqual(
            PersistedSettings.decodeCloudSTTProvider(
                CloudSTTProviderID.assemblyAI.rawValue, onInvalidValue: { _ in }),
            .assemblyAI)
        XCTAssertEqual(
            PersistedSettings.decodeCloudSTTProvider(
                "unknown-provider", onInvalidValue: { providerReports.append($0) }),
            .deepgram)
        XCTAssertEqual(providerReports.entries.count, 1)
    }

    func testUserDefaultsStorePersistsCloudSettingsAndPinsKeys() {
        let name = "vocca-cloud-settings-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        XCTAssertEqual(UserDefaultsSettingsStore.cloudSTTEnabledKey, "settings.cloudSTTEnabled")
        XCTAssertEqual(UserDefaultsSettingsStore.cloudSTTProviderKey, "settings.cloudSTTProvider")
        let fresh = UserDefaultsSettingsStore(defaults: defaults)
        XCTAssertFalse(fresh.cloudSTTEnabled())
        XCTAssertEqual(fresh.cloudSTTProvider(), .deepgram)

        fresh.setCloudSTTEnabled(true)
        fresh.setCloudSTTProvider(.assemblyAI)
        let reread = UserDefaultsSettingsStore(defaults: defaults)
        XCTAssertTrue(reread.cloudSTTEnabled())
        XCTAssertEqual(reread.cloudSTTProvider(), .assemblyAI)
    }

    func testCloudSettingsCopyIsPinned() {
        XCTAssertEqual(SpeechTabCopy.cloudSTTSectionTitle, "Cloud transcription (BYOK)")
        XCTAssertEqual(SpeechTabCopy.cloudSTTToggleLabel, "Use cloud transcription")
        XCTAssertEqual(SpeechTabCopy.cloudSTTProviderLabel, "Provider")
        XCTAssertEqual(SpeechTabCopy.cloudSTTKeyLabel, "API key")
        XCTAssertEqual(SpeechTabCopy.cloudSTTKeyPlaceholder, "Paste your provider API key")
        XCTAssertEqual(SpeechTabCopy.cloudSTTSaveKeyButton, "Save key")
        XCTAssertEqual(SpeechTabCopy.cloudSTTRemoveKeyButton, "Remove key")
        XCTAssertEqual(SpeechTabCopy.cloudSTTKeySavedLabel, "Key saved in Keychain")
        XCTAssertEqual(
            SpeechTabCopy.cloudSTTKeyMissingLabel, "Add a key to use cloud transcription")
        XCTAssertTrue(SpeechTabCopy.cloudSTTConsent.contains("off by default"))
        XCTAssertEqual(
            BadgeCopy.cloudEgressHoverText(providerName: "Deepgram Nova-3"),
            "Cloud transcription sends your audio to Deepgram Nova-3 while you dictate.")
        XCTAssertTrue(CloudSTTProviderID.deepgram.listRateDescription.contains("$0.29"))
        XCTAssertTrue(CloudSTTProviderID.assemblyAI.privacyNote.contains("training"))
    }

    func testTheSpeechPageAndRootWireCloudSettings() throws {
        let root = try PackageRootLocator.find(from: #filePath)
        let page = SwiftSourceScanner.stripComments(
            from: try String(
                contentsOf: root.appendingPathComponent(
                    "Sources/VoccaUI/Speech/SpeechSettingsPage.swift"), encoding: .utf8))
        for needle in [
            "SpeechTabCopy.cloudSTTSectionTitle", "SpeechTabCopy.cloudSTTToggleLabel",
            "SpeechTabCopy.cloudSTTKeyLabel", "SecureField", "bindings.isCloudSTTEnabled()",
            "bindings.setCloudSTTEnabled(", "bindings.setCloudSTTProvider(",
            "bindings.saveCloudSTTKey(", "bindings.removeCloudSTTKey(",
            "cloudProvider.listRateDescription", "cloudProvider.privacyNote",
        ] {
            XCTAssertTrue(page.contains(needle), "Speech page missing \(needle)")
        }

        let bootstrap = SwiftSourceScanner.stripComments(
            from: try String(
                contentsOf: root.appendingPathComponent("Sources/VoccaBootstrap/AppBootstrap.swift"),
                encoding: .utf8))
        for needle in [
            "isCloudSTTEnabled:", "setCloudSTTEnabled:", "cloudSTTProvider:",
            "setCloudSTTProvider:", "hasCloudSTTKey:", "saveCloudSTTKey:",
            "removeCloudSTTKey:", "CloudSTTOfferBox", "refreshCloudOffer()",
            "SystemCloudSTTKeychainStore",
        ] {
            XCTAssertTrue(bootstrap.contains(needle), "bootstrap missing \(needle)")
        }
    }

    func testEveryCuratedProviderHasCompleteHonestCatalogFacts() {
        let providers = CloudSTTProviderID.allCases
        XCTAssertEqual(providers.count, 7)
        XCTAssertEqual(Set(providers.map(\.rawValue)).count, providers.count)
        XCTAssertEqual(Set(providers.map(\.displayName)).count, providers.count)
        XCTAssertEqual(Set(providers.map(\.modelID)).count, providers.count)
        XCTAssertEqual(Set(providers.map(\.egressDescription)).count, providers.count)
        XCTAssertEqual(providers.first, .deepgram, "Deepgram stays the default provider")
        for provider in providers {
            XCTAssertFalse(provider.displayName.isEmpty)
            XCTAssertFalse(provider.modelID.isEmpty)
            XCTAssertFalse(provider.egressDescription.isEmpty)
            XCTAssertTrue(provider.listRateDescription.contains("checked Dec 2026"), "\(provider) rate needs a checked date")
            XCTAssertFalse(provider.privacyNote.isEmpty)
        }
        XCTAssertEqual(CloudSTTProviderID.openAI.modelID, "gpt-live-transcribe")
        XCTAssertEqual(CloudSTTProviderID.google.modelID, "gemini-transcribe-live-1")
        XCTAssertEqual(CloudSTTProviderID.elevenLabs.modelID, "scribe_v3_live")
        XCTAssertEqual(CloudSTTProviderID.soniox.modelID, "stt-rt-v6")
        XCTAssertEqual(CloudSTTProviderID.xAI.modelID, "grok-voice-transcribe-2.0")
        XCTAssertTrue(CloudSTTProviderID.soniox.privacyNote.contains("Zero data retention"))
        XCTAssertTrue(CloudSTTProviderID.openAI.privacyNote.contains("24 kHz"))
        XCTAssertTrue(CloudSTTProviderID.google.privacyNote.contains("10-minute"))
    }
}
