# Aspect spec — `cloud-settings-keychain`

**Parent PRD:** `docs/planning/byok-cloud-stt/prd.md` · **Modules:** `VoccaUI`
(Settings Speech tab + copy), `VoccaCore` (persisted setting/catalog model), `VoccaBootstrap`
(Keychain adapter wiring) · **Depends on:** M1 catalog (provider facts) · **Milestone:** M3.

## Problem slice

There is no way to opt into cloud transcription, store a speech API key, or switch back.
The existing cleanup BYOK precedent owns one generic Keychain item
(`dev.vocca.Vocca.byok-key`) through the single Security-permitted file
(`Sources/VoccaText/LLM/SystemKeychainKeyProvider.swift`); cloud STT needs **one item per
provider** (D6) without adding a second Security-permitted file. Settings is currently eight
tabs; the founder chose a section in the existing **Speech** tab (D4), not a new tab.

## In-scope requirements

1. **Speech tab section "Cloud transcription (BYOK)"** (copy pinned in the settings copy
   file; no literals in views):
   - master toggle **off by default**; enabling requires a non-empty key for the selected
     provider (or shows an inline "Add your API key" state and keeps cloud unusable);
   - provider picker: **Deepgram Nova-3 default**, AssemblyAI STT-3.7 Realtime second;
   - fixed model shown read-only per provider; list rate shown with "checked <date>" source
     note (Deepgram ~$0.29/hr promo, AssemblyAI ~$0.30/hr at check date; stored in one catalog
     file so updates are one review edit);
   - `SecureField` API key per provider (reveal/replace/clear pattern), key stored in Keychain
     as its own item per provider (service e.g. `dev.vocca.Vocca.byok-stt.<providerID>`,
     account scheme decided in tech plan); clearing removes that provider's item only;
   - consent copy stating plainly that audio leaves the Mac to the chosen provider, the
     provider's retention/training opt-out posture as implemented (Deepgram `mip_opt_out`,
     AssemblyAI opt-out), that only the final transcript is injected, and that local
     transcription remains the default when the toggle is off;
   - persistent egress badge shown whenever cloud transcription is enabled + configured
     (D5); badge fold/copy updated to truthfully combine with cleanup egress if both active;
   - no test button (D9); no cloud-minutes/spend tracker (D8); no provider model editing.
2. **Keychain adapter generalization.** Extend the existing Security-confined adapter to
   read/write/delete arbitrary service+account items (or add methods on the same file) so
   speech keys use it without a second file naming `SecItem`/`kSec`; cleanup's existing key
   behavior/identifier stays byte-compatible. Tests use an in-memory credential store fake,
   never the real Keychain. Key material never appears in UserDefaults/JSON/logs/crash text.
3. **Persistence settings.** Store cloud enabled flag + selected provider id (persisted
   through the existing settings store pattern with tolerant decode; unknown/removed provider
   falls back safely to default/off—never enables silently). Local engine selection stays
   untouched and is what returns when cloud is turned off. Changing settings applies at next
   session (settings live-controls precedent); no mid-dictation switch.
4. **Settings bindings/defaults pattern.** Add bindings with "claims nothing" defaults where
   the existing `SettingsBindings` pattern requires; fixture tests; reducer tests for toggle/
   provider/key states (missing key, stored key, cleared key, invalid persisted provider).
5. **Copy & pins.** Section title/label/detail/placeholder/rate/consent/error strings pinned
   in copy tests; no cloud-enabled path in the default configuration (`zero-network` green);
   default persisted state = off, no key read at launch unless section opens or cloud enabled.

## Out of scope

- The cloud providers' protocol logic (M2) and dictation wiring (M4).
- Key validation/test button (D9), usage/spend tracking (D8), additional providers.
- Cleanup BYOK UI changes (its key remains as-is; shared adapter must not alter it).

## Acceptance criteria (written first — RED)

- `A1` — Fresh/absent persisted state renders the section with toggle **off**, provider
  **Deepgram Nova-3** preselected, AssemblyAI second, rates + consent copy present and pinned.
- `A2` — Toggling on with an empty key does not enable cloud (inline missing-key state); with
  a key saved, toggle+provider+key persist; relaunch restores; toggle off returns to the
  previously selected local engine.
- `A3` — Keychain adapter tests (in-memory fake): store/read/clear per provider are independent;
  cleanup's existing `dev.vocca.Vocca.byok-key` behavior unchanged; no key string in
  UserDefaults/JSON/error descriptions; Security permit list stays exactly one file.
- `A4` — Egress badge active whenever cloud is enabled+configured and names provider/endpoint;
  inactive when off; combined with cleanup egress both sources still show the badge
  truthfully; tests both directions.
- `A5` — Persisted invalid/removed provider id decodes safely without false enable; default
  config zero-network probe green (section doesn't read key/network on launch when off).
- `A6` — Copy/source scans pin all strings; test floor raised.

## Dependencies / sequencing

- Needs M1 catalog provider descriptors/rates and the M3 keychain seam from
  `cloud-stt-seam`'s credential protocol.
- Egress badge fold touches `AppBootstrap` / `WidgetEgressState`, shared with M4 — coordinate
  G5 re-anchors and the truthful union state once.
- M4 wiring consumes the persisted enable/provider/key accessors.

## Open questions (decide in tech plan)

- Exact Keychain item naming scheme and whether the generalized adapter lives in the
  existing permitted file or moves/renames it (keeping the Security permit list at one file).
- Whether the egress badge shows for "enabled but missing key" — recommend only when
  enabled+configured (no egress is possible without a key), with copy stating cloud active.
- How the Settings section displays a stored key ("key saved" placeholder vs length) without
  ever reading it back into view; decide a secure-field UX consistent with macOS.
- Whether provider list rate/date needs an update policy beyond a reviewable constant; keep
  single source catalog file and note "prices as of" in copy.
