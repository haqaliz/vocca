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

import SwiftUI
import VoccaCore

/// UI-local view of one captured correction (`own-speech-model` M5). The store lives in the
/// composition root; this page only sees plain values through `SettingsBindings`.
public struct CorrectionCaptureItem: Sendable, Equatable, Identifiable {
    public let id: String
    public let createdAt: Double
    public let engineID: String
    public let rawTranscript: String
    public let correctedText: String
    public let hasAudio: Bool
    public let audioByteCount: Int

    public init(
        id: String, createdAt: Double, engineID: String, rawTranscript: String,
        correctedText: String, hasAudio: Bool, audioByteCount: Int
    ) {
        self.id = id
        self.createdAt = createdAt
        self.engineID = engineID
        self.rawTranscript = rawTranscript
        self.correctedText = correctedText
        self.hasAudio = hasAudio
        self.audioByteCount = audioByteCount
    }
}

/// Default-off opt-in local correction capture controls on the General tab.
struct CorrectionCaptureSettingsSection: View {
    let bindings: SettingsBindings
    @State private var enabled = false
    @State private var items: [CorrectionCaptureItem] = []
    @State private var drafts: [String: String] = [:]
    @State private var statusMessage: String?

    var body: some View {
        Section("Correction capture (experimental)") {
            Toggle("Help improve Vocca with local corrections", isOn: $enabled)
                .onChange(of: enabled) { _, next in
                    Task {
                        await bindings.setCorrectionCaptureEnabled(next)
                        await load()
                    }
                }
            Text(
                "Off by default. When on, final dictation text and audio are saved only on this Mac "
                + "under Application Support. Nothing is uploaded automatically; Export writes a "
                + "JSONL bundle only when you click it."
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            if !items.isEmpty {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Raw: \(item.rawTranscript)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField(
                            "Corrected text",
                            text: Binding(
                                get: { drafts[item.id] ?? item.correctedText },
                                set: { drafts[item.id] = $0 })
                        )
                        .onSubmit {
                            let text = drafts[item.id] ?? item.correctedText
                            Task {
                                await bindings.updateCorrectionText(item.id, text)
                                await load()
                            }
                        }
                        HStack {
                            Text(
                                item.hasAudio
                                    ? "Audio \(item.audioByteCount) bytes · \(item.engineID)"
                                    : "Text only · \(item.engineID)"
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            Spacer()
                            Button("Delete", role: .destructive) {
                                Task {
                                    await bindings.deleteCorrectionCapture(item.id)
                                    await load()
                                }
                            }
                            .font(.caption)
                        }
                    }
                }
            }
            HStack {
                Button("Export corrections") {
                    Task {
                        if let path = await bindings.exportCorrectionCaptures() {
                            statusMessage = "Exported to \(path)"
                        } else {
                            statusMessage = "Nothing to export or export failed."
                        }
                    }
                }
                .disabled(items.isEmpty)
                Button("Clear all", role: .destructive) {
                    Task {
                        await bindings.clearCorrectionCaptures()
                        await load()
                    }
                }
                .disabled(items.isEmpty)
            }
            if let statusMessage {
                Text(statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .task { await load() }
    }

    @MainActor
    private func load() async {
        enabled = await bindings.isCorrectionCaptureEnabled()
        let loaded = await bindings.loadCorrectionCaptures()
        items = loaded
        drafts = Dictionary(uniqueKeysWithValues: loaded.map { ($0.id, $0.correctedText) })
    }
}
