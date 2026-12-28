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

/// The seam for streaming provisional text into the focused input while the user speaks
/// (`live-partials` — direct input streaming). The shipped conformance types/deletes before the
/// caret in the target field; tests inject a recording fake.
public protocol LiveTextOutput: Sendable {
    /// Replaces `deleteCount` characters before the caret with `insertion` in `target`.
    /// Returns `false` when the target cannot receive streamed text (no focused field, Secure
    /// Input, or a refused event post); `true` when the edit was posted.
    func replaceBeforeCaret(
        deleteCount: Int, insertion: String, in target: TargetContext
    ) async -> Bool
}

/// One edit that moves the focused field from the previously shown text to the next snapshot:
/// delete `deleteCount` characters before the caret, then insert `insertion`.
public struct LiveTextEdit: Equatable, Sendable {
    public let deleteCount: Int
    public let insertion: String

    public init(deleteCount: Int, insertion: String) {
        self.deleteCount = deleteCount
        self.insertion = insertion
    }

    /// The single edit turning `shown` into `next`: keep the longest common `Character` prefix,
    /// delete the divergent suffix, insert the new suffix. Pure and Foundation-free.
    public static func plan(from shown: String, to next: String) -> LiveTextEdit {
        let shownCharacters = Array(shown)
        let nextCharacters = Array(next)
        let limit = min(shownCharacters.count, nextCharacters.count)
        var prefix = 0
        while prefix < limit, shownCharacters[prefix] == nextCharacters[prefix] {
            prefix += 1
        }
        return LiveTextEdit(
            deleteCount: shownCharacters.count - prefix,
            insertion: String(nextCharacters[prefix...]))
    }
}

/// Per-session state for live streaming into the focused field: tracks what provisional text is
/// currently shown, replaces it on every partial, reconciles it with the final cleaned text, and
/// removes it on cancel/failure/toggle-off.
///
/// The session is an actor so the pipeline's partial loop and composition-root toggle clear
/// cannot interleave two edits on the field. Provisional text that could not be shown (no target,
/// Secure Input) leaves the session empty, so the final falls through to the ladder unchanged.
public actor LiveTextStreamingSession {
    private let output: any LiveTextOutput
    private var shown = ""
    private var target: TargetContext?

    public init(output: any LiveTextOutput) {
        self.output = output
    }

    /// Shows cumulative provisional `text` in the target field, replacing this session's
    /// previous provisional text. Empty updates are ignored; no target / Secure Input / refused
    /// edits leave the session unchanged.
    public func present(_ text: String, in target: TargetContext) async {
        guard !text.isEmpty, text != shown else { return }
        guard target.bundleID != nil, !target.isSecureInput else { return }
        let effectiveTarget = self.target ?? target
        let edit = LiveTextEdit.plan(from: shown, to: text)
        let applied = await output.replaceBeforeCaret(
            deleteCount: edit.deleteCount, insertion: edit.insertion, in: effectiveTarget)
        if applied {
            shown = text
            self.target = effectiveTarget
        }
    }

    /// Reconciles the streamed provisional text with `finalText` in the same target. Returns
    /// `true` when provisional text was streamed and the final text now stands in its place;
    /// `false` when nothing was streamed (the normal ladder final path applies).
    public func commit(_ finalText: String, in target: TargetContext) async -> Bool {
        guard !shown.isEmpty, let shownTarget = self.target else { return false }
        let edit = LiveTextEdit.plan(from: shown, to: finalText)
        let applied = await output.replaceBeforeCaret(
            deleteCount: edit.deleteCount, insertion: edit.insertion, in: shownTarget)
        shown = ""
        self.target = nil
        return applied
    }

    /// Removes any provisional text this session streamed and clears its state. Idempotent.
    public func clear() async {
        guard !shown.isEmpty, let target else {
            shown = ""
            self.target = nil
            return
        }
        _ = await output.replaceBeforeCaret(
            deleteCount: shown.count, insertion: "", in: target)
        shown = ""
        self.target = nil
    }
}
