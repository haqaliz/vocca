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

/// The live widget's copy — every user-visible string, rendered from the reducer's structured
/// state.
///
/// The pill's views are window-server glue executed by nothing in CI, so this file is the tested
/// half (`WidgetCopyTests`): the `PRODUCT_SPEC.md:24-68` states' labels, the `:129` cancel
/// instruction, the `:90` ceiling warning, and the `:47` transcribing glyphs are all pure functions
/// of the widget's data, with no AppKit anywhere near them — the ``DownloadState`` shape
/// (Foundation + `VoccaCore` only), exactly as ``FailsafeCopy`` renders the FAILSAFE surface.
///
/// The widget's honesty rules shape the strings as much as the spec does:
///
/// - **A dangling arrow is a lie about a destination.** The router folds the OPENING state with an
///   empty name before the target resolution lands (`AppBootstrap.swift`'s router folds
///   `.opening` with `""`, then re-folds when the display name resolves), so a label built from an
///   empty name must render nothing rather than "→ ". DELIVERED keeps the ✓ alone — the text
///   landed, even if the name never resolved — but never an arrow without a name after it.
/// - **The ceiling copy names no number.** The warning threshold is derived from the *configured*
///   ceiling (`WidgetStateReducer.swift`'s `WidgetTiming` header: `WatchdogPolicy.warningThreshold`
///   against `WidgetReducerState/ceiling`), so "approaching the 120 s ceiling" would be a lie the
///   moment a settings surface moves the ceiling.
public enum WidgetCopy {

    /// The OPENING target indicator (`PRODUCT_SPEC.md:35`): "→ Slack". Empty when the target name
    /// has not resolved — the spec's two-word label exists to confirm the destination *before* the
    /// user speaks, and a dangling arrow confirms nothing.
    public static func openingLabel(targetAppName: String) -> String {
        targetAppName.isEmpty ? "" : "→ \(targetAppName)"
    }

    /// The DELIVERED confirmation (`PRODUCT_SPEC.md:52`): "✓ → Slack", or the ✓ alone when no name
    /// resolved — the text landed either way, and the checkmark is the honest part.
    public static func deliveredLabel(targetAppName: String) -> String {
        targetAppName.isEmpty ? "✓" : "✓ → \(targetAppName)"
    }

    /// The elapsed timer (`PRODUCT_SPEC.md:42` shows `0:04`): the reducer's whole-second reading of
    /// `now − recordingStartedAt`, as minutes:seconds. Display-only, anchored at mic-open on the
    /// same clock the machine measures — the `WidgetReducerState` header states that caveat.
    public static func elapsedText(_ elapsed: Duration) -> String {
        let seconds = max(0, Int(elapsed.components.seconds))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    /// The escape instruction (`PRODUCT_SPEC.md:129`, verbatim): the widget shows `esc to cancel`
    /// after 2 s of recording — the user needs an obvious way out of a dictation they've thought
    /// better of.
    public static let escapeHint = "esc to cancel"

    /// The subtle ceiling warning (`PRODUCT_SPEC.md:90`): shown at the derived warning threshold,
    /// naming no number — the threshold moves with the configured ceiling.
    public static let ceilingWarning = "approaching the recording limit"

    /// TRANSCRIBING's indeterminate progress (`PRODUCT_SPEC.md:47`): work in flight, no endpoint
    /// claimed.
    public static let transcribingProgress = "○○○"

    /// The `captureUnavailable` notice (`WidgetProjection.swift`): the hotkey was pressed and the
    /// microphone did not open — the cause said out loud rather than a press that appears to do
    /// nothing at all. Terminal, exactly as ``WidgetNotice`` is.
    public static func noticeText(_ notice: WidgetNotice) -> String {
        switch notice {
        case .captureUnavailable:
            return "The microphone didn't open — try again."
        }
    }

    // MARK: - The converse labels (dual-mode widget-converse D5)

    /// The converse mode's persistent identity (`PRODUCT_SPEC.md:195`): `◈ Vocca` — no target,
    /// nothing will be typed. The glyph is `◈` U+25C8, verbatim from the §5 label row.
    public static let conversePersistentLabel = "◈ Vocca"

    /// The in-state listening label (`PRODUCT_SPEC.md:83`, the §2 CONVERSING art, verbatim):
    /// `◈ listening…`, rendered while ``WidgetState/conversing(phase: .listening)``.
    public static let converseListeningLabel = "◈ listening…"

    /// The in-state speaking label: **new copy the spec does not write** (the §2 art renders only
    /// the listening line; the task's "`◈ listening…`/speaking in-state" and the §5 pattern are
    /// the source). Decided here as `◈ speaking…` — the art's glyph + gerund + ellipsis mirrored
    /// exactly — and pinned by exact equality with this decision recorded (the `FailsafeCopy`
    /// custody-line precedent), so a reword is a recorded decision, never a drift. Rendered while
    /// ``WidgetState/conversing(phase: .speaking)``.
    public static let converseSpeakingLabel = "◈ speaking…"

    /// The phase → label mapper: the one place the phase's words live, so the view and the tests
    /// read one function. An exhaustive switch — a third phase stops compiling here.
    public static func converseLabel(_ phase: ConversePhase) -> String {
        switch phase {
        case .listening: return converseListeningLabel
        case .speaking: return converseSpeakingLabel
        }
    }

    // MARK: - The live partial bubble (`live-partials` M3)

    /// Whether the widget renders the live partial bubble: a non-empty provisional transcript.
    /// `nil` — no partial yet — hides the bubble until the first word; empty text is never a box.
    public static func shouldShowLivePartialBubble(_ partialText: String?) -> Bool {
        guard let partialText else { return false }
        return !partialText.isEmpty
    }

    /// The live partial bubble's VoiceOver label — provisional, never mistaken for the final
    /// delivered transcript.
    public static func livePartialBubbleLabel(_ partialText: String) -> String {
        "Live transcript: \(partialText)"
    }

    // MARK: - The reply bubble (reply-text-rendering R4/R5)

    /// Whether the CONVERSING branch shows the reply bubble (`reply-text-rendering` R4): a
    /// scheduled reply with something to say. `nil` — no reply scheduled, or the carrier's
    /// lifecycle clear — shows nothing, and an **empty reply is silence**, the generator's own
    /// contract (`ReplyGenerator.reply(to:)`), so a bubble with no words is never drawn (the
    /// `openingLabel` doctrine: an absent thing renders nothing, never an empty box).
    public static func shouldShowReplyBubble(_ replyText: String?) -> Bool {
        guard let replyText else { return false }
        return !replyText.isEmpty
    }

    /// The bubble's VoiceOver label (`reply-text-rendering` R5): the reply text, verbatim —
    /// the same string the visible `Text` renders, so the label and the bubble cannot drift.
    /// The panel is non-key (`WidgetPanel.canBecomeKey == false`), so announcement is
    /// best-effort — recorded; the SMOKE row observes what a real VoiceOver session hears.
    public static func replyBubbleLabel(_ replyText: String) -> String {
        replyText
    }

    /// The copy affordance's visible word (N1, issue #64): the bubble is non-key, so the reply
    /// is copied by a click rather than by selecting text. Kept to one word — the bubble has the
    /// reply's room, not a toolbar's.
    public static let replyCopyAffordance = "Copy"

    /// The copy control's VoiceOver label: one verb plus the reply verbatim, so the user hears
    /// what the click will put on the pasteboard. Never trims — the reply's characters are its
    /// own (`replyBubbleLabel`'s doctrine).
    public static func replyCopyLabel(_ replyText: String) -> String {
        "Copy reply: \(replyText)"
    }

    // MARK: - The confirmation card (confirmation-card M4a/M5a)

    /// The card's heading (`confirmation-card`): the actions surface's section word — the card is
    /// one of this widget's surfaces, and the heading says which before the identity line names
    /// whose tool it is. The sentence itself is the provider's own words rendered verbatim (M5a)
    /// and has no copy row here.
    public static let confirmationHeading = "Actions"

    /// The card's identity line: which provider's tool the sentence belongs to, for the heading.
    /// Rendered from the two plain strings the wiring folds — `VoccaUI` names no provider type.
    public static func confirmationProviderLabel(providerID: String, toolID: String) -> String {
        "\(providerID) · \(toolID)"
    }

    /// The card's confirm button — the only route to `invoke` in the shipped configuration.
    public static let confirmationConfirmButton = "Confirm"

    /// The card's decline button — the refused decision, recorded by the wiring's executor call.
    public static let confirmationDeclineButton = "Decline"
}
