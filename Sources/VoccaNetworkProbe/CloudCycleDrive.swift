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

import Dispatch
import Foundation
import VoccaASR
import VoccaAudio
import VoccaBootstrap
import VoccaCore
import VoccaInject
import VoccaText
import VoccaUI

// The scripted cloud dictation drive (`byok-cloud-stt` R8): the same live route the product
// uses, with a scripted provider transport in place of the real WebSocket and the real rules
// cleanup + ladder over probe fakes downstream. It runs inside the zero-network interposer and
// reports partials, final, attribution, and the zero-injection-before-final guard.

actor ProbeCloudSession: CloudSTTSession {
    nonisolated let events: AsyncThrowingStream<CloudSTTTranscriptEvent, Error>
    private let continuation: AsyncThrowingStream<CloudSTTTranscriptEvent, Error>.Continuation
    private let finalText: String
    private(set) var sentCount = 0
    private(set) var finished = false
    private(set) var cancelled = false
    private(set) var yieldedFinal = false

    init(finalText: String) {
        self.finalText = finalText
        (self.events, self.continuation) = AsyncThrowingStream.makeStream()
    }

    func start() async throws {}

    func send(_ audio: AudioBuffer) async throws {
        sentCount += 1
        continuation.yield(
            CloudSTTTranscriptEvent(
                text: "cloud partial \(sentCount)", isFinal: false))
    }

    func finish() async throws {
        finished = true
        yieldedFinal = true
        continuation.yield(CloudSTTTranscriptEvent(text: finalText, isFinal: true))
        continuation.finish()
    }

    func cancel() async {
        cancelled = true
        continuation.finish()
    }
}

struct ProbeCloudProvider: CloudSTTProvider {
    let id: CloudSTTProviderID = .deepgram
    let session: ProbeCloudSession
    func makeSession(credential: String) -> any CloudSTTSession { session }
}

struct ProbeCloudOffer: CloudSTTSessionOffering {
    let offer: CloudSTTSessionOffer
    func currentOffer() async -> CloudSTTSessionOffer? { offer }
}

actor ProbeCloudInjectionRecord {
    private(set) var texts: [String] = []
    private(set) var calledBeforeFinal = 0
    func record(_ text: String, session: ProbeCloudSession) async {
        texts.append(text)
        if !(await session.yieldedFinal) { calledBeforeFinal += 1 }
    }
}

actor ProbeCloudInjector: TextInjector {
    private let inner: any TextInjector
    private let record: ProbeCloudInjectionRecord
    private let session: ProbeCloudSession
    init(inner: any TextInjector, record: ProbeCloudInjectionRecord, session: ProbeCloudSession) {
        self.inner = inner
        self.record = record
        self.session = session
    }
    func inject(_ text: String, into target: TargetContext) async -> InjectionResult {
        await record.record(text, session: session)
        return await inner.inject(text, into: target)
    }
}

extension VoccaNetworkProbe {
    struct CloudCycleReport {
        let report: String
    }

    static let cloudPartialCount = 2
    static let cloudFinalText = "cloud final"

    static func exerciseCloudCycle() -> CloudCycleReport {
        let semaphore = DispatchSemaphore(value: 0)
        let box = CloudCycleBox()
        Task { @MainActor in
            box.value = await buildCloudCycle()
            semaphore.signal()
        }
        while semaphore.wait(timeout: .now()) == .timedOut {
            _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        return box.value!
    }

    private final class CloudCycleBox: @unchecked Sendable {
        var value: CloudCycleReport?
    }

    @MainActor
    private static func buildCloudCycle() async -> CloudCycleReport {
        let clock = ProbeClock()
        let ledger = LatencyLedger()
        let sessionBox = LatencySessionBox()
        let graph = ProbeGraph()
        let microphone = try! MicrophoneSource(
            graph: graph, recorder: ledger, clock: clock,
            sessionIDProvider: { sessionBox.sessionID })
        let toggleGraph = ProbeGraph()
        let toggleMicrophone = try! MicrophoneSource(
            graph: toggleGraph, recorder: ledger, clock: clock,
            sessionIDProvider: { sessionBox.sessionID })

        let engine = ProbeEngine()
        let resolver = DictationEngineResolver(selection: .defaultSelection) { _ in engine }

        let handoff = ProbeInjectionHandoff()
        let ladder = LadderInjector(
            strategies: [
                .clipboardPaste: ProbeInjectionStrategy(
                    rung: .clipboardPaste, outcome: .succeeded(verified: false)),
                .keystrokeSynthesis: ProbeInjectionStrategy(
                    rung: .keystrokeSynthesis, outcome: .failed),
            ],
            order: DefaultInjectionStrategyOrder(allowlist: SeededInjectionAllowlist()),
            handoff: handoff,
            clock: clock)
        let session = ProbeCloudSession(finalText: cloudFinalText)
        let offer = CloudSTTSessionOffer(
            providerID: .deepgram, provider: ProbeCloudProvider(session: session),
            credential: "probe-key")
        let injectionRecord = ProbeCloudInjectionRecord()
        let injector = ProbeCloudInjector(
            inner: ladder, record: injectionRecord, session: session)

        let probeDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-probe-cloud-\(UUID().uuidString)")
        let cleanupResolver = CleanupResolver(
            store: CleanupConfigStore(directory: probeDirectory, log: { _ in }),
            transport: { ProbeLLMTransport() },
            keyProvider: { ProbeKeyProvider() },
            log: { _ in })
        let cleanup = try! await cleanupResolver.resolve()

        let sink = WidgetStorePartialSink()
        let pipeline = DictationPipeline(
            engine: engine, injector: injector, holder: handoff,
            recorder: ledger, clock: ContinuousMonotonicClock(), cleanup: cleanup,
            partialSink: sink, cloudOffer: ProbeCloudOffer(offer: offer),
            sessionKind: .dictation)

        let targetResolution = TargetResolution(
            focusedApp: ProbeFocusedApp(
                identity: FocusedAppIdentity(
                    bundleID: "com.example.WordProcessor", windowTitle: "Document 1")),
            secureInput: ProbeSecureInputRead(active: false),
            frontmost: ProbeFrontmostApp())
        let panel = ProbePanel()
        let downloadSession = ProbeDownloadSession()
        let root = DictationLoopRoot(
            configuration: HotkeyConfiguration(
                keyCode: spaceKeyCode, modifiers: [.option], activation: .holdToTalk),
            ceiling: SessionCeiling.default,
            clock: clock,
            audioSource: microphone,
            keyState: ProbeKeyState(),
            watchdogTimer: ProbeTimer(),
            healthTimer: ProbeTimer(),
            deferOpening: { $0() },
            tap: ProbeTap(),
            secureInput: ProbeSecureInputState(),
            resolver: resolver,
            targetResolution: targetResolution,
            panel: panel,
            pipeline: pipeline,
            recorder: ledger,
            sessionBox: sessionBox,
            toggleConfiguration: HotkeyConfiguration(
                keyCode: spaceKeyCode, modifiers: [.option], activation: .toggle),
            toggleSource: toggleMicrophone,
            toggleTimer: ProbeTimer(),
            runningAppName: ProbeRunningAppName(),
            widgetClock: ProbeTimer(),
            liveLevel: MicrophoneLevelSource(graph: graph),
            holdFeed: microphone.feed,
            toggleFeed: toggleMicrophone.feed,
            sessionKind: .dictation)
        root.markEnginePrepared()
        sink.store = root.widgetStore
        root.widgetStore.fold(.state(.recording))

        let chunks = AsyncStream<AudioBuffer> { continuation in
            continuation.yield(AudioBuffer(samples: [0.1, 0.2], sampleRate: 16_000))
            continuation.yield(AudioBuffer(samples: [0.3, 0.4], sampleRate: 16_000))
            continuation.finish()
        }
        let target = TargetContext(
            bundleID: "com.example.WordProcessor", windowTitle: "Document 1", isSecureInput: false)
        let sessionID = await ledger.beginSession()
        let outcome = await pipeline.routeLive(
            chunks: chunks, target: { target }, sessionID: { sessionID })

        var turns = 0
        while root.widgetStore.state.partialText != "cloud partial \(cloudPartialCount)",
            turns < 20_000
        {
            await Task.yield()
            turns += 1
        }

        let injected = await injectionRecord.texts.first ?? ""
        let beforeFinal = await injectionRecord.calledBeforeFinal
        let sent = await session.sentCount
        let finished = await session.finished
        let cancelled = await session.cancelled
        let transcribes = await engine.transcribeCalls
        let records: [SessionRecord]
        if let rootLedger = root.latencyLedger {
            records = await rootLedger.snapshot()
        } else {
            records = []
        }
        let record = records.first
        let fields = [
            "surface=\(describeCloudOutcome(outcome))",
            "partials=\(sink.presentationCount)",
            "partial.last=\(spellCloud(root.widgetStore.state.partialText ?? ""))",
            "injected=\(spellCloud(injected))",
            "sent=\(sent)",
            "finished=\(finished)",
            "cancelled=\(cancelled)",
            "injectedBeforeFinal=\(beforeFinal)",
            "local.transcribes=\(transcribes)",
            "record.engine=\(record?.engine?.id ?? "none")",
            "record.local=\(record.flatMap { $0.engine }.map { $0.isLocal ? "true" : "false" } ?? "none")",
            "records=\(records.count)",
            "download.starts=\(await downloadSession.startCount())",
        ]
        return CloudCycleReport(report: fields.joined(separator: " "))
    }

    private static func spellCloud(_ text: String) -> String {
        text.replacingOccurrences(of: " ", with: "-")
    }

    private static func describeCloudOutcome(_ outcome: LiveRouteOutcome) -> String {
        switch outcome {
        case .routed(let surface): return describeCloudSurface(surface)
        case .cancelled: return "cancelled"
        }
    }

    private static func describeCloudSurface(_ surface: PipelineSurface) -> String {
        switch surface {
        case .idle: return "idle"
        case .transcriptHeld: return "transcriptHeld"
        case .reasonOnly: return "reasonOnly"
        }
    }
}
