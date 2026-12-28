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
@testable import VoccaBootstrap
import VoccaCore
import VoccaInject
import VoccaUI
import XCTest

/// Behavior tests for the composed root's cloud transcription wiring: the session offer rebuilt
/// from settings + key store, and the persistent egress badge composed with cleanup egress.
@MainActor
final class CloudRootWiringTests: XCTestCase {

    private final class CloudSettingsStore: SettingsStore, @unchecked Sendable {
        private var cloudEnabled = false
        private var cloudProvider: CloudSTTProviderID = .deepgram
        func engineSelection() -> EngineSelection { .defaultSelection }
        func setEngineSelection(_ selection: EngineSelection) {}
        func activationMode() -> HotkeyConfiguration.Activation { .toggle }
        func setActivationMode(_ activation: HotkeyConfiguration.Activation) {}
        func hotkeyChord() -> HotkeyChord { PersistedSettings.defaultHotkeyChord }
        func setHotkeyChord(_ chord: HotkeyChord) {}
        func converseChord() -> HotkeyChord { PersistedSettings.defaultConverseHotkeyChord }
        func setConverseChord(_ chord: HotkeyChord) {}
        func hasAcknowledgedCloudCleanup() -> Bool { false }
        func setAcknowledgedCloudCleanup(_ acknowledged: Bool) {}
        func keepInTray() -> Bool { false }
        func setKeepInTray(_ keepInTray: Bool) {}
        func contextGrantEnabled() -> Bool { false }
        func setContextGrantEnabled(_ enabled: Bool) {}
        func cloudSTTEnabled() -> Bool { cloudEnabled }
        func setCloudSTTEnabled(_ enabled: Bool) { cloudEnabled = enabled }
        func cloudSTTProvider() -> CloudSTTProviderID { cloudProvider }
        func setCloudSTTProvider(_ provider: CloudSTTProviderID) { cloudProvider = provider }
    }

    private final class MemoryKeyStore: CloudSTTKeyStore, @unchecked Sendable {
        private var keys: [CloudSTTProviderID: String] = [:]
        func key(for provider: CloudSTTProviderID) throws -> String? { keys[provider] }
        func setKey(_ key: String, for provider: CloudSTTProviderID) throws { keys[provider] = key }
        func removeKey(for provider: CloudSTTProviderID) throws { keys.removeValue(forKey: provider) }
    }

    private struct QuietLevel: LiveLevelSource {
        func latestLevel() -> Float { 0 }
    }

    private func makeRoot(
        settings: CloudSettingsStore
    ) -> (DictationLoopRoot, CloudSTTOfferBox) {
        let engine = StubEngine.parakeet()
        let configurations = AppBootstrap.hotkeyConfigurations(
            chord: PersistedSettings.defaultHotkeyChord)
        let box = CloudSTTOfferBox()
        let root = DictationLoopRoot(
            configuration: configurations.holdToTalk,
            ceiling: SessionCeiling.default,
            clock: TestClock(),
            audioSource: RecordingAudioSource(),
            keyState: TruthfulKeyState(Keyboard()),
            watchdogTimer: FakeTimer(),
            healthTimer: FakeTimer(),
            deferOpening: { $0() },
            tap: FakeHotkeyEventSource(),
            secureInput: FakeSecureInputState(),
            resolver: DictationEngineResolver(selection: .defaultSelection) { _ in engine },
            targetResolution: TargetResolution(
                focusedApp: FakeFocusedApp(
                    identity: FocusedAppIdentity(bundleID: "com.apple.Notes", windowTitle: "Draft")),
                secureInput: FakeSecureInput(),
                frontmost: FakeFrontmostApp()),
            panel: RecordingPanel(holder: BenchmarkHolder()),
            pipeline: nil,
            settings: settings,
            toggleConfiguration: configurations.toggle,
            toggleSource: RecordingAudioSource(),
            toggleTimer: FakeTimer(),
            runningAppName: FakeRunningAppName(),
            widgetClock: FakeTimer(),
            liveLevel: QuietLevel(),
            sessionKind: .dictation)
        root.cloudSTTKeyStore = MemoryKeyStore()
        root.cloudOfferBox = box
        return (root, box)
    }

    func testOfferIsNilUntilCloudEnabledWithAKeyAndFollowsProviderAndKeyChanges() async throws {
        let settings = CloudSettingsStore()
        let (root, box) = makeRoot(settings: settings)

        root.refreshCloudOffer()
        let initialOffer = await box.currentOffer()
        XCTAssertNil(initialOffer, "default off composes no cloud offer")

        root.setCloudSTTEnabled(true)
        let keylessOffer = await box.currentOffer()
        XCTAssertNil(keylessOffer, "enabled with no key still runs local")

        root.saveCloudSTTKey("dg-secret", for: .deepgram)
        let deepgramOffer = await box.currentOffer()
        XCTAssertEqual(deepgramOffer?.providerID, .deepgram)
        XCTAssertEqual(deepgramOffer?.credential, "dg-secret")
        XCTAssertEqual(deepgramOffer?.engineIdentity.id, "cloud.deepgram-nova-3")
        XCTAssertEqual(deepgramOffer?.engineIdentity.isLocal, false)

        root.setCloudSTTProvider(.assemblyAI)
        let switchedOffer = await box.currentOffer()
        XCTAssertNil(switchedOffer, "switching provider without its key runs local")

        root.saveCloudSTTKey("aai-secret", for: .assemblyAI)
        let assemblyOffer = await box.currentOffer()
        XCTAssertEqual(assemblyOffer?.providerID, .assemblyAI)
        XCTAssertEqual(assemblyOffer?.credential, "aai-secret")
        XCTAssertEqual(assemblyOffer?.engineIdentity.id, "cloud.assemblyai-stt-3.7-realtime")

        root.removeCloudSTTKey(for: .assemblyAI)
        let removedOffer = await box.currentOffer()
        XCTAssertNil(removedOffer)
        XCTAssertTrue(root.hasCloudSTTKey(for: .deepgram), "providers' keys clear independently")

        root.setCloudSTTEnabled(false)
        let disabledOffer = await box.currentOffer()
        XCTAssertNil(disabledOffer)
    }

    func testEgressBadgeIsActiveForCloudAndFallsBackToCleanupEgress() {
        let settings = CloudSettingsStore()
        let (root, _) = makeRoot(settings: settings)

        XCTAssertEqual(root.widgetStore.state.egress, .none)
        root.setCloudSTTEnabled(true)
        XCTAssertEqual(
            root.widgetStore.state.egress, .none, "enabled without a key is not active egress")

        root.saveCloudSTTKey("dg-secret", for: .deepgram)
        XCTAssertEqual(
            root.widgetStore.state.egress, .activeCloud(providerName: "Deepgram Nova-3"))

        root.setCloudSTTProvider(.assemblyAI)
        XCTAssertEqual(
            root.widgetStore.state.egress, .none,
            "switching to a keyless provider clears cloud egress")

        root.saveCloudSTTKey("aai-secret", for: .assemblyAI)
        XCTAssertEqual(
            root.widgetStore.state.egress,
            .activeCloud(providerName: "AssemblyAI STT-3.7 Realtime"))

        root.setCleanupEgress(.active(endpoint: "api.openai.com"))
        XCTAssertEqual(
            root.widgetStore.state.egress,
            .activeCloud(providerName: "AssemblyAI STT-3.7 Realtime"),
            "cloud transcription wins while enabled+keyed")

        root.removeCloudSTTKey(for: .assemblyAI)
        XCTAssertEqual(
            root.widgetStore.state.egress, .active(endpoint: "api.openai.com"),
            "removing the key falls back to the cleanup provider's egress")

        root.saveCloudSTTKey("aai-secret", for: .assemblyAI)
        root.setCloudSTTEnabled(false)
        XCTAssertEqual(
            root.widgetStore.state.egress, .active(endpoint: "api.openai.com"),
            "turning cloud off returns to the cleanup egress state")
    }

    func testEveryCuratedProviderBuildsItsOwnOfferFromItsOwnKey() async throws {
        let settings = CloudSettingsStore()
        let (root, box) = makeRoot(settings: settings)
        root.setCloudSTTEnabled(true)
        for provider in CloudSTTProviderID.allCases {
            root.setCloudSTTProvider(provider)
            root.saveCloudSTTKey("key-\(provider.rawValue)", for: provider)
            let offer = await box.currentOffer()
            XCTAssertEqual(offer?.providerID, provider)
            XCTAssertEqual(offer?.credential, "key-\(provider.rawValue)")
            XCTAssertEqual(offer?.engineIdentity.id, "cloud.\(provider.rawValue)")
            XCTAssertEqual(offer?.engineIdentity.isLocal, false)
            root.removeCloudSTTKey(for: provider)
            let cleared = await box.currentOffer()
            XCTAssertNil(cleared)
        }
    }
}
