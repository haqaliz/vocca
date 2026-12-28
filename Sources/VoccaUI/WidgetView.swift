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

import AppKit
import SwiftUI
import VoccaCore

/// The live widget's pill: the five states rendered from ``WidgetStateStore``'s reducer state.
///
/// This file is **glue, and its rendering is executed by nothing in CI** (the window-server
/// precedent, exactly like ``FailsafeView``): every string is above it in ``WidgetCopy``
/// (`WidgetCopyTests`), the time-based surfaces were already decided by the reducer's injected-clock
/// fold (`WidgetStateReducerTests` — the view never arms a timer and never owns a clock), and the
/// waveform mapping is ``WaveformMapping``'s. What is left here is a `switch` over the state, the
/// Reduce Motion read, and the pill's chrome.
///
/// ## The states, per `PRODUCT_SPEC.md:24-68`
///
/// - **IDLE**: a thin dormant pill at ~30% opacity (`:27`). The spec's 10 s fade (`:28`) is not in
///   the shipped store API — the reducer state carries no idle timestamp — so it is out of scope.
/// - **OPENING**: expanded with the target label, **no waveform** (`:33-38` — the projection's own
///   invariant: no audio exists yet, and a waveform over a dead mic is the spec's named lie, `:88`).
/// - **RECORDING**: the live waveform, the elapsed timer (the reducer's, after 3 s), `esc to cancel`
///   (the reducer's, after 2 s, `:129`), the ceiling warning (the reducer's, derived from the
///   configured ceiling, `:87-90`) — all on the accent background.
/// - **TRANSCRIBING**: the frozen waveform (`:93-95`) and the indeterminate progress — the level
///   refresh is gated off by ``LevelWaveformView``'s `isLive`, which is why the RECORDING and
///   TRANSCRIBING states render in **one branch**: the waveform's `@State` must survive the
///   transition, or the freeze would be a reset to silence.
/// - **DELIVERED**: `✓ → target` (`:50`). The ~600 ms collapse is the store's injected-clock fold
///   (`WidgetTimer/deliveredCollapse`), never a view timer.
///
/// The FAILSAFE is deliberately not here: ``FailsafePanel``/``FailsafeView`` are the existing
/// surface, a separate state machine this view has no handle on.
///
/// The ``WidgetNotice`` is the one addition beyond the five states, and it is the projection's own
/// vocabulary (`WidgetProjection.swift`): a terminal notice rendered over IDLE — the machine said
/// the microphone did not open, and the pill says so instead of letting the press appear to do
/// nothing at all.
///
/// The confirmation card (`confirmation-card`) is the second addition: a presented card
/// replaces the pill — the gate's sentence needs the card's room, and a human decision needs
/// buttons. A terminal notice still wins over it (the notice is the machine's answer; the card
/// is carried in the state and returns when the notice clears).
@MainActor
public struct WidgetView: View {

    /// The reducer's state — the single thing this view renders, published by the store.
    @ObservedObject public var store: WidgetStateStore
    /// The input level the RECORDING waveform draws — the seam ``LiveLevelSource``, the real
    /// conformance injected by the composition root.
    public let level: any LiveLevelSource
    /// The confirmation card's Confirm closure — wiring-supplied (the ``MenuBarItem``
    /// closure-seam precedent), defaulted to a no-op so existing construction sites compile
    /// unchanged. `VoccaUI` never names a provider or the gate: this is the seam, and the
    /// store's generation check is the guard on the confirm side.
    public let onConfirmAction: @Sendable () -> Void
    /// The confirmation card's Decline closure — wiring-supplied, defaulted to a no-op.
    public let onDeclineAction: @Sendable () -> Void

    /// What the reply bubble's copy control does — the composition root wires it to the
    /// pasteboard adapter (N1, issue #64). `VoccaUI` names no pasteboard type, so the write is
    /// injected exactly like the failsafe's ⌘C.
    public let onCopyReply: @Sendable (String) -> Void

    public init(
        store: WidgetStateStore,
        level: any LiveLevelSource,
        onConfirmAction: @Sendable @escaping () -> Void = {},
        onDeclineAction: @Sendable @escaping () -> Void = {},
        onCopyReply: @Sendable @escaping (String) -> Void = { _ in }
    ) {
        self.store = store
        self.level = level
        self.onConfirmAction = onConfirmAction
        self.onDeclineAction = onDeclineAction
        self.onCopyReply = onCopyReply
    }

    public var body: some View {
        if let confirmation = store.state.confirmation, store.state.notice == nil {
            confirmationCard(confirmation)
        } else {
            // The pill plus, over CONVERSING, the reply bubble beneath it
            // (`reply-text-rendering` R4, Q2): the pill's five cues stay exactly as shipped
            // and the bubble is addition-only, never a replacement — the pill stays the
            // primary element, the bubble reads under it. The show decision is `WidgetCopy`'s
            // pinned predicate (`ReplyBubbleTests`); the reply text is converse-only in the
            // reducer, so a non-nil text can only be riding this state.
            VStack(spacing: 8) {
                pillBody
                if let replyText = store.state.replyText,
                    WidgetCopy.shouldShowReplyBubble(replyText)
                {
                    replyBubble(replyText)
                }
            }
        }
    }

    /// The pill's chrome — the capsule (or notched pill) body the five states and the notice
    /// render in.
    private var pillBody: some View {
        content
            .font(VoccaTheme.Text.panel)
            .foregroundStyle(isFilled ? Color.white : Color.primary)
            .lineLimit(1)
            .padding(.horizontal, VoccaTheme.Panel.horizontalPadding)
            .frame(height: VoccaTheme.Panel.height)
            .background(pillBackground)
            // A hairline over the fill. The pill floats over arbitrary wallpaper, so it cannot
            // borrow a window's edge — without this it dissolves into a light desktop exactly
            // where it is most needed.
            .overlay(pillOutline)
            .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
            .opacity(panelOpacity)
    }

    /// The confirmation card (`confirmation-card`): the gate's sentence verbatim, the
    /// provider/tool identity in the heading, and the Confirm/Decline buttons wired to the
    /// wiring-supplied closures. Rendered instead of the pill — a human decision gets the
    /// card's room. Executed by nothing in CI, exactly like the rest of this file: the copy
    /// is pinned (`WidgetConfirmationStateTests`), the sentence's verbatim carry is the
    /// reducer's contract, and the stale guard is the store's.
    @ViewBuilder
    private func confirmationCard(_ confirmation: WidgetConfirmationState) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(WidgetCopy.confirmationHeading)
                    .font(VoccaTheme.Text.sectionHeader)
                    .foregroundStyle(.secondary)
                Text(WidgetCopy.confirmationProviderLabel(
                    providerID: confirmation.signal.providerID,
                    toolID: confirmation.signal.toolID))
                    .font(VoccaTheme.Text.panel)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Text(confirmation.signal.sentence)
                .font(VoccaTheme.Text.body)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button(WidgetCopy.confirmationDeclineButton, action: onDeclineAction)
                Button(WidgetCopy.confirmationConfirmButton, action: onConfirmAction)
            }
            .font(VoccaTheme.Text.body)
        }
        .padding(VoccaTheme.Panel.horizontalPadding)
        .frame(minWidth: 260)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
    }

    /// The reply bubble (`reply-text-rendering` R4): the scheduled reply rendered verbatim
    /// beneath the pill — the confirmation card's chrome (material, hairline, shadow, rounded
    /// corners) and the failsafe's bounded text surface (a `ScrollView` 48–160 pt tall with
    /// selectable text; past the bound the text scrolls, never truncates). Executed by nothing
    /// in CI, exactly like the rest of this file: the strings are `WidgetCopy`'s and pinned
    /// (`WidgetCopyTests`, `ReplyBubbleTests`), and the show decision is the same pinned
    /// predicate.
    ///
    /// The width band is the two precedents' own: 260 pt is the card's room floor, 420 pt the
    /// failsafe's reading width. Without a maximum the wrap would never engage — a long reply
    /// would size the whole panel to one unbounded line (measured with `NSHostingView`).
    @ViewBuilder
    private func replyBubble(_ replyText: String) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            ScrollView {
                Text(replyText)
                    .textSelection(.enabled)
                    .font(VoccaTheme.Text.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(WidgetCopy.replyBubbleLabel(replyText))
            }
            .frame(minHeight: 48, maxHeight: 160)
            // The copy affordance (N1, issue #64): the panel is never key, so selecting text is
            // not a dependable copy path. The write is injected — this view names no pasteboard.
            Button(WidgetCopy.replyCopyAffordance) { onCopyReply(replyText) }
                .buttonStyle(.plain)
                .font(VoccaTheme.Text.body)
                .accessibilityLabel(WidgetCopy.replyCopyLabel(replyText))
        }
        .padding(VoccaTheme.Panel.horizontalPadding)
        .frame(minWidth: 260, maxWidth: 420)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
    }

    /// The pill's fill, drawn in the state's shape: the capsule for the dictation states, the
    /// notched pill for converse (`WidgetShape.for(_:)` is the tested half —
    /// `ConverseWidgetTokensTests`; the switch below is the glue that renders it, and the
    /// capsule's fill is byte-for-byte the shipped one).
    @ViewBuilder
    private var pillBackground: some View {
        switch WidgetShape.for(store.state.state) {
        case .capsule: Capsule().fill(background)
        case .notchedPill: NotchedPill().fill(background)
        }
    }

    /// The hairline outline, drawn per shape — `strokeBorder` lives on `InsettableShape`, so the
    /// switch is the glue that applies it to the notched pill and the capsule alike (the
    /// capsule's hairline is byte-for-byte the shipped one).
    @ViewBuilder
    private var pillOutline: some View {
        switch WidgetShape.for(store.state.state) {
        case .capsule:
            Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        case .notchedPill:
            NotchedPill().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
        }
    }

    /// The pill's fill: the recording accent, the converse purple, or a neutral vibrancy for
    /// every other state.
    private var background: AnyShapeStyle {
        if isConversing { return AnyShapeStyle(VoccaTheme.State.conversing) }
        return isRecording
            ? AnyShapeStyle(VoccaTheme.State.recording)
            : AnyShapeStyle(.regularMaterial)
    }

    /// Idle sits at 68% and no lower here.
    ///
    /// The design drops it to 28% after ten seconds of no interaction, but **never to zero** —
    /// "the panel does not disappear, it is always findable". The timed step is the reducer's to
    /// drive and is not wired yet; what this must not do in the meantime is what the old value
    /// did, which was render idle at 30% permanently and call it a resting state.
    private var panelOpacity: Double {
        isIdle ? VoccaTheme.Panel.idleOpacity : 1
    }

    /// The state-dependent content. The notice wins over everything — a terminal notice is the
    /// machine's answer, and the state under it is IDLE by construction.
    @ViewBuilder
    private var content: some View {
        if let notice = store.state.notice {
            Text(WidgetCopy.noticeText(notice))
        } else {
            switch store.state.state {
            case .idle:
                // A microphone, not an anonymous dot: idle is the state a user is most likely to
                // see without context, and it should say which app is sitting there.
                Image(systemName: "mic")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            case .opening(let targetAppName):
                HStack(spacing: 4) {
                    Text(WidgetCopy.openingLabel(targetAppName: targetAppName))
                    egressMarker
                    contextMarker
                }
            case .recording, .transcribing:
                // One branch on purpose: the waveform's @State must survive RECORDING →
                // TRANSCRIBING (the freeze is a pause, not a reset — see LevelWaveformView).
                HStack(spacing: 8) {
                    LevelWaveformView(
                        level: level,
                        reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                        isLive: isRecording)
                    if isRecording {
                        if let elapsed = store.state.elapsed {
                            // Monospaced digits: the timer counts every second, and proportional
                            // figures make the whole pill twitch as the width changes under them.
                            Text(WidgetCopy.elapsedText(elapsed))
                                .font(VoccaTheme.Text.panelTimer)
                        }
                        if store.state.showsEscapeHint {
                            Text(WidgetCopy.escapeHint)
                        }
                        if store.state.showsCeilingWarning {
                            Text(WidgetCopy.ceilingWarning)
                        }
                    } else {
                        Text(WidgetCopy.transcribingProgress)
                    }
                    egressMarker
                    contextMarker
                }
            case .delivered(let targetAppName):
                HStack(spacing: 5) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(VoccaTheme.State.delivered)
                    Text(WidgetCopy.deliveredLabel(targetAppName: targetAppName))
                }
            case .conversing(let phase):
                // The five-cue branch (`PRODUCT_SPEC.md:190-196`): the label alone — §2's
                // CONVERSING art shows exactly this (`:83`). No target, no waveform, no timer:
                // converse never names a target app (`:200`), the loop's audio is not drawn as a
                // dictation waveform, and the state is timer-free (D6). The notch (shape) and the
                // fill are the other two cues, applied on the pill's chrome above.
                HStack(spacing: 5) {
                    Text(WidgetCopy.converseLabel(phase))
                    egressMarker
                    contextMarker
                }
            }
        }
    }

    /// The egress marker (`PRODUCT_SPEC.md:250-264`): the ☁︎ glyph while an active cleanup
    /// provider sends text off the machine, with the hover copy stating where it goes. Rendered
    /// in the opening/recording/transcribing branches only — DELIVERED is deliberately excluded
    /// (the text has left by then, `egress-badge` B1). Display-only: the pill never becomes key.
    ///
    /// ## Why it is amber, and why a rule separates it
    ///
    /// The design's rationale, kept because it is right: amber is distinct from every state colour
    /// — the accent is opening, red is recording, green is delivered — so the badge can never be
    /// misread as a phase. It is not a state at all; it is a different *category* of fact sharing
    /// one pill, and the hairline divider says so before the colour does.
    ///
    /// Its presence is the whole message. When cleanup runs on-device the badge is absent, so
    /// **showing at all means text is leaving this machine** — which is why nothing here has a
    /// subtler variant for "a little bit of network".
    @ViewBuilder
    private var egressMarker: some View {
        let hover: String? = {
            switch store.state.egress {
            case .active(let endpoint): return BadgeCopy.egressHoverText(endpoint: endpoint)
            case .activeCloud(let providerName):
                return BadgeCopy.cloudEgressHoverText(providerName: providerName)
            case .none: return nil
            }
        }()
        if let hover {
            HStack(spacing: VoccaTheme.Panel.itemSpacing - 3) {
                Rectangle()
                    .fill(Color.primary.opacity(0.18))
                    .frame(width: 0.5, height: 12)
                Text(BadgeCopy.egressGlyph)
                    .foregroundStyle(VoccaTheme.egress)
                    .help(hover)
            }
        }
    }

    /// The context marker (`context-provider` M8): the `eye` glyph while Vocca reads the focused
    /// app's content, with the hover copy naming what is being read. Rendered in the same
    /// branch set as ``egressMarker`` — IDLE keeps the mic alone and DELIVERED stays a 600 ms
    /// confirmation (`widget-indicator` D4); "persistent" is the per-fold non-dismissable
    /// argument, not per-branch. Display-only, like the egress marker: the badge lights only
    /// from a folded signal, and Secure Input suppresses it structurally in the reducer.
    @ViewBuilder
    private var contextMarker: some View {
        if case .reading(let appName) = store.state.context {
            HStack(spacing: VoccaTheme.Panel.itemSpacing - 3) {
                Rectangle()
                    .fill(Color.primary.opacity(0.18))
                    .frame(width: 0.5, height: 12)
                Image(systemName: BadgeCopy.contextGlyphSymbolName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help(BadgeCopy.contextHoverText(appName: appName))
            }
        }
    }

    private var isRecording: Bool { store.state.state == .recording }
    private var isConversing: Bool {
        if case .conversing = store.state.state { return true }
        return false
    }
    private var isIdle: Bool { store.state.state == .idle }

    /// The two filled-pill states: RECORDING and CONVERSING draw white foreground over their
    /// opaque fills; every other state sits on the material.
    private var isFilled: Bool { isRecording || isConversing }
}
