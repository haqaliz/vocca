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

import XCTest

/// Raised when the scan cannot be evaluated meaningfully, so that measuring nothing is a failure
/// rather than a pass.
private enum InjectionSeamTestError: Error, CustomStringConvertible {
    case seamDirectoryMissing(expectedAt: String)
    case noSwiftFilesScanned(under: String)

    var description: String {
        switch self {
        case .seamDirectoryMissing(let expectedAt):
            return """
                A seam's permitted file directory does not exist at \(expectedAt). H7 is asserted \
                by scanning the source tree; if the seam's adapter has moved or been renamed, this \
                lint enforces nothing.
                """
        case .noSwiftFilesScanned(let under):
            return """
                No .swift files were found under \(under) — H7 was not evaluated against anything. \
                That is the vacuous green this check exists to prevent, so it is a failure.
                """
        }
    }
}

/// One place a CoreGraphics event type was named, located precisely enough to fix without
/// searching.
private struct EventTypeSighting: Equatable, CustomStringConvertible {
    let file: String
    let identifier: String

    var description: String { "\(file): \(identifier)" }
}

/// Acceptance H7, amended by the injection-adapters aspect: **no CoreGraphics event type escapes
/// a seam's one permitted implementation file.**
///
/// H7 began as a single-file rule over the whole tree: `CGEvent.tapCreate` returns `nil` without
/// an Accessibility grant and no hosted runner can be granted one, so anything phrased in terms of
/// `CGEvent` is untestable *forever* rather than untested for now. `HotkeyEventSource` yields plain
/// `RawKeyEvent` values and the flag translation takes a `UInt64`, and that is what puts every
/// branch worth testing on the reachable side.
///
/// The injection ladder's keystroke rung needed a second `CGEvent`-naming file — `VoccaInject`'s
/// keystroke adapter — and the amendment is **per-seam, not per-file-anything-goes**: the tap seam
/// keeps its rule untouched, and the keystroke seam gains one permitted file of its own.
/// ``filesPermittedToNameEventTypesBySeam`` is the table. Every seam has exactly one entry, and
/// nothing else ever joins a seam's entry.
///
/// Phase B of `injection-adapters` adds the pasteboard family beside it: the clipboard rung's
/// `NSPasteboard`-naming adapter gets the same rule in its own table,
/// ``filesPermittedToNamePasteboardIdentifiersBySeam``, one file per seam — enforced from the
/// first moment the file exists. Phase D adds the accessibility and Secure Input families in the
/// same two-sided shape: ``filesPermittedToNameAccessibilityIdentifiersBySeam`` confines the
/// `AXUIElement`/`kAX` family to `AXSource.swift`, and
/// ``filesPermittedToNameSecureInputIdentifiersBySeam`` confines the `IsSecureEventInputEnabled`
/// read to one file per seam — the injection-time read in `VoccaInject` and the tap-health
/// poll's pre-existing read in `VoccaHotkey`, the family's two seams, exactly as the
/// CoreGraphics family's table holds a tap seam and a keystroke seam.
/// The families share one directory walk (``sightings(under:permitting:identifiersIn:)``)
/// and one doctrine: a decision that names the system is a decision CI cannot reach.
/// Phase A of `failsafe-surface` adds the `FileManager` family — with a scope the other
/// families do not need: `FileManager` is already named in three `VoccaASR` files, so the
/// journal family's claim is *per-seam within its module* (`VoccaInject`), not tree-wide.
/// The `user-dictionary` aspect adds the dictionary seam beside it — the same adapter shape in
/// `VoccaText` — and the per-seam claim becomes per-**module**:
/// ``fileManagerSeamModuleRoots`` resolves each seam's row to the module root that owns it,
/// journal → `VoccaInject`, dictionary → `VoccaText`
/// (``filesPermittedToNameFileManagerIdentifiersBySeam``).
/// The `first-run-permissions` A3 aspect adds the `UserDefaults` family: the onboarding
/// completion flag's one-file seam in `VoccaUI`, the repository's first `UserDefaults`-naming
/// file — the family ships with its row so the "one file per seam" claim is explicit and
/// enforced from day one (``filesPermittedToNameUserDefaultsIdentifiersBySeam``).
/// The `usage-wiring` aspect adds the `Calendar` family on the same terms: the usage ledger's
/// day provider is the repository's first `Calendar`-naming file, and its table
/// (``filesPermittedToNameCalendarIdentifiersBySeam``) ships with it. It is the one family
/// matched **whole rather than by prefix** — the tree owns a pure `CalendarDay` type that a
/// prefix rule would flag in five files, forcing the lint to be weakened to get green again.
/// The `resolver-fallback` aspect adds the `NSWorkspace` family on the FileManager family's
/// terms: `NSWorkspace` is already named in `VoccaUI` (three files) and `VoccaBootstrap`
/// (one), so the claim is *per-seam within its module* — the frontmost-app adapter
/// (``filesPermittedToNameWorkspaceIdentifiersBySeam``) is the only `VoccaInject` file naming
/// the family, exactly as the journal adapter is the only `VoccaInject` file naming
/// `FileManager`.
///
/// ## Where the rules live
///
/// This file is the table's home: the per-seam count test (``testEachSeamPermitsExactlyOneFile``,
/// the successor of `HotkeySeamBoundaryTests`' `testAtMostOneFileMayNameEventTypes`, replaced
/// rather than weakened), the tree-wide scan against the table's union, the two-sided pins, the
/// laundering-route rules and every positive control moved here with them. `HotkeySeamBoundaryTests`
/// keeps only the tap module's own vacuity guard, and the amended doctrine in its header.
///
/// ## What this lint does and does not see
///
/// It reads text with comments stripped, so a doc comment may name `CGEventFlags` to explain what
/// it is translating — which the translation's does, at length, and should. It is not string-literal
/// aware (see ``SwiftSourceScanner``), so an event type inside a literal would be missed. Both are
/// deliberate trade-offs of a text scan; what matters is that a *type in code* cannot appear
/// without a reviewed edit to the table below.
final class InjectionSeamBoundaryTests: XCTestCase {

    /// Files allowed to name a CoreGraphics event type, relative to `Sources/`, keyed by seam.
    ///
    /// **One file per seam, and nothing else ever joins a seam's entry.** A second file in a seam
    /// means the seam has sprung a leak and the decision that leaked with it is now somewhere CI
    /// cannot reach.
    ///
    /// The tap seam is the phase-4 rule, untouched by the amendment. The keystroke seam is the
    /// injection-adapters addition: `VoccaInject`'s keystroke adapter is the sole `CGEvent`-naming
    /// file in that module, exactly as the tap adapter is in `VoccaHotkey`'s.
    private static let filesPermittedToNameEventTypesBySeam: [String: Set<String>] = [
        "tap": ["VoccaHotkey/CGEventTapSource.swift"],
        "keystroke": ["VoccaInject/Keystroke/KeystrokeSource.swift"],
    ]

    /// The table flattened — every permitted file in every seam. The tree-wide scan is aimed at
    /// this set.
    private static var filesPermittedToNameEventTypes: Set<String> {
        Set(filesPermittedToNameEventTypesBySeam.values.flatMap { $0 })
    }

    /// The identifier prefixes that constitute the seam. `CGEvent` covers `CGEventFlags`,
    /// `CGEventTap`, `CGEventTapProxy`, `CGEventType`, `CGEventSource` and every other member of
    /// the family by construction, which is why this is a prefix rule and not a list of names
    /// somebody has to keep current.
    ///
    /// `CGKeyCode` and `CFRunLoop` are beyond the three types `spec.md` names, and are here because
    /// review found them to be the two that would carry the seam anyway. `CGKeyCode` is only a
    /// `UInt16` typealias, so it looks harmless — but a signature phrased in it is a signature that
    /// needs CoreGraphics to read, which is the whole of what H7 is about. `CFRunLoopSource` is how
    /// a tap is attached, and a tap handle that escapes as a run-loop source has escaped just as
    /// completely as one that escapes as a `CFMachPort`.
    private static let forbiddenIdentifierPrefixes = [
        "CGEvent", "CFMachPort", "CGKeyCode", "CFRunLoop",
    ]

    /// Every occurrence of a forbidden identifier in `source`, comments removed first.
    ///
    /// A pure function over a string, so it can be run against source that violates the rule —
    /// which is the only way to know it would catch one. See
    /// ``testTheLintDetectsAPlantedEventType``.
    private static func eventTypeIdentifiers(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        let pattern = "\\b(" + forbiddenIdentifierPrefixes.joined(separator: "|") + ")[A-Za-z0-9_]*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range, in: code).map { String(code[$0]) }
        }
    }

    private func sourcesRoot() throws -> URL {
        try PackageRootLocator.find(from: #filePath).appendingPathComponent("Sources")
    }

    /// Every sighting under `root`, honouring `permitted`.
    ///
    /// Factored out of the real-tree test so that the **same code** can be run against a planted
    /// tree. A lint whose positive control exercises a re-implementation of itself proves only that
    /// the re-implementation works; this way the control walks the directory exactly as the real
    /// check does, which is where the subdirectory question lives.
    /// Symlinks are resolved on **both** sides before the prefix is removed, and that is not
    /// defensive padding: a root reached through a symlink — every macOS temporary directory is one,
    /// and a repository checked out under one behaves the same — yields absolute paths that do not
    /// begin with the root's own, so the subtraction produces a mangled relative path. The permitted
    /// list is keyed on that path, so the failure is a lint that names files nobody can find and
    /// silently stops matching its own allow-list.
    ///
    /// The identifier matcher is a parameter because the file hosts nine families now — the
    /// CoreGraphics event types (``eventTypeIdentifiers(inSource:)``), the pasteboard's
    /// `NSPasteboard` family (``pasteboardIdentifiers(inSource:)``), the Accessibility family
    /// (``accessibilityIdentifiers(inSource:)``), the Secure Input read
    /// (``secureInputIdentifiers(inSource:)``), the journal's `FileManager` family
    /// (``fileManagerIdentifiers(inSource:)``), the Keychain's `SecItem`/`kSec` family
    /// (``securityIdentifiers(inSource:)``), the onboarding flag's `UserDefaults` family
    /// (``userDefaultsIdentifiers(inSource:)``), the usage ledger's calendar family
    /// (``calendarIdentifiers(inSource:)``) and the frontmost seam's `NSWorkspace` family
    /// (``workspaceIdentifiers(inSource:)``) — and the walk must be one
    /// implementation, not nine copies that could drift apart in the direction that matters
    /// (the subdirectory walk). The default keeps the earlier call sites unchanged.
    private static func sightings(
        under root: URL,
        permitting permitted: Set<String>,
        identifiersIn: @escaping (String) -> [String] = InjectionSeamBoundaryTests
            .eventTypeIdentifiers
    ) throws -> [EventTypeSighting] {
        let rootPath = root.resolvingSymlinksInPath().path
        let files = SwiftSourceScanner.swiftFiles(under: root)
        guard !files.isEmpty else {
            throw InjectionSeamTestError.noSwiftFilesScanned(under: root.path)
        }

        var sightings: [EventTypeSighting] = []
        for file in files {
            let relativePath = file.resolvingSymlinksInPath().path
                .replacingOccurrences(of: rootPath + "/", with: "")
            guard !permitted.contains(relativePath) else { continue }
            let source = try String(contentsOf: file, encoding: .utf8)
            for identifier in identifiersIn(source) {
                sightings.append(EventTypeSighting(file: relativePath, identifier: identifier))
            }
        }
        return sightings
    }

    // MARK: - H7 against the real tree

    /// The tree-wide scan, aimed at the table: no CoreGraphics event type is named outside the
    /// seams' one permitted file each.
    ///
    /// Every seam in the table must still have its directory, or the scan is measuring a tree the
    /// table no longer describes — the same guard the original lint kept on the tap adapter's
    /// module, held per seam.
    func testNoCoreGraphicsEventTypeEscapesTheSeamTable() throws {
        let root = try sourcesRoot()
        for seam in Self.filesPermittedToNameEventTypesBySeam.keys.sorted() {
            guard let files = Self.filesPermittedToNameEventTypesBySeam[seam] else { continue }
            for relativePath in files {
                let directory = root.appendingPathComponent(relativePath)
                    .deletingLastPathComponent()
                guard FileManager.default.fileExists(atPath: directory.path) else {
                    throw InjectionSeamTestError.seamDirectoryMissing(expectedAt: directory.path)
                }
            }
        }

        let sightings = try Self.sightings(
            under: root, permitting: Self.filesPermittedToNameEventTypes)

        XCTAssertEqual(
            sightings, [],
            """
            H7: a CoreGraphics event type is named outside its seam's permitted file. Found: \
            \(sightings.map(\.description).joined(separator: "; ")). Everything phrased in terms of \
            these types is unreachable from CI forever — tapCreate returns nil without an \
            Accessibility grant and TCC cannot be granted on a hosted runner. Move the logic above \
            the seam, or, if this genuinely is a seam's adapter, add its path to its seam's entry in \
            filesPermittedToNameEventTypesBySeam as a reviewed edit.
            """)
    }

    /// The "one file per seam" claim, enforced rather than asserted in a comment.
    ///
    /// The successor of `HotkeySeamBoundaryTests`' `testAtMostOneFileMayNameEventTypes`, replaced
    /// rather than weakened: the old test counted one file tree-wide, which a second seam would
    /// have to break by opening its own file. The per-seam count is the amended rule — every seam
    /// has exactly one file, and a seam entry with a second file fails here.
    func testEachSeamPermitsExactlyOneFile() {
        XCTAssertFalse(
            Self.filesPermittedToNameEventTypesBySeam.isEmpty,
            """
            The seam table must not be empty — an empty table passes "no file names the family" \
            vacuously, and a seam with no file is a seam whose adapter has moved without the \
            amendment noticing.
            """)
        for seam in Self.filesPermittedToNameEventTypesBySeam.keys.sorted() {
            XCTAssertEqual(
                Self.filesPermittedToNameEventTypesBySeam[seam]?.count, 1,
                """
                H7 permits one file per seam. The \(seam) seam permits \
                \(Self.filesPermittedToNameEventTypesBySeam[seam]?.sorted().joined(separator: ", ") ?? "none"). \
                A second entry means a decision has moved below the seam, where no CI run can reach it.
                """)
        }
    }

    /// **Every permitted file actually names its family** — the two-sided pin, in the H8
    /// `DefaultModelTransport` shape (`ModelDownloaderSeamTests.testExactlyOneFileInSourcesMayNameURLSession`).
    ///
    /// Two independent claims, because either one failing alone still passes a one-sided check:
    /// "no other file names the family" passes if a permitted file *also* lost its implementation
    /// (the family used everywhere else — vacuous), and "a permitted file names the family" passes
    /// if several do (the seam has sprung a leak). The tap file's side has held since phase 4; the
    /// keystroke side is what makes the amendment load-bearing — a keystroke adapter that stopped
    /// naming `CGEvent` means the keystroke half moved somewhere this lint cannot see.
    func testEachPermittedFileActuallyNamesItsFamily() throws {
        let root = try sourcesRoot()
        let permitted = Self.filesPermittedToNameEventTypes
        XCTAssertFalse(
            permitted.isEmpty,
            "the permitted set must not be empty — an empty set passes 'no file names it' vacuously")

        for relativePath in permitted.sorted() {
            let source = try String(
                contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
            XCTAssertFalse(
                Self.eventTypeIdentifiers(inSource: source).isEmpty,
                """
                \(relativePath) is permitted to name CoreGraphics event types, but names none. A \
                permitted file that does not name its family means the family moved somewhere else \
                and the lint cannot see it.
                """)
        }

        // The exact-set claim needs the whole tree including the permitted files — which is what
        // `permitting: []` is for: the scan's skip list is empty, so nothing is excluded and the
        // set of sighting-bearing files must be exactly the table's union.
        let allSightings = try Self.sightings(under: root, permitting: [])
        XCTAssertEqual(
            Set(allSightings.map(\.file)), permitted,
            """
            exactly the permitted set may name the family: \
            \(permitted.sorted().joined(separator: ", ")), got \
            \(Set(allSightings.map(\.file)).sorted().joined(separator: ", ")). A file outside the \
            table with a sighting is a leak; a permitted file without one is a vacuous pin.
            """)
    }

    // MARK: - The pasteboard family (Phase B of injection-adapters)

    /// Files allowed to name an `NSPasteboard` identifier, relative to `Sources/`, keyed by seam.
    ///
    /// **One file per seam, and nothing else ever joins a seam's entry** — the H7 rule, stated
    /// for the pasteboard family the clipboard rung needs. `SystemPasteboard` is the adapter:
    /// snapshot / write / restore / read-back in raw `NSPasteboard` terms, with every decision
    /// (should-I-restore, is-it-still-ours) above it in ``ClipboardRungStrategy`` — the H7
    /// doctrine applied to a second system family, and enforced from the first moment the file
    /// exists (`plan_20260809.md` §2, Phase B). The keystroke seam's `pressPaste()` is what keeps
    /// the clipboard rung's own files clean of both families.
    private static let filesPermittedToNamePasteboardIdentifiersBySeam: [String: Set<String>] = [
        "pasteboard": ["VoccaInject/Clipboard/SystemPasteboard.swift"],
    ]

    /// The pasteboard table flattened — every permitted file in every seam. The tree-wide scan
    /// is aimed at this set.
    private static var filesPermittedToNamePasteboardIdentifiers: Set<String> {
        Set(filesPermittedToNamePasteboardIdentifiersBySeam.values.flatMap { $0 })
    }

    /// The identifier prefixes that constitute the pasteboard family. `NSPasteboard` covers
    /// `NSPasteboard.PasteboardType` and every other member of the family by construction;
    /// `NSPasteboardItem` is the item form a snapshot reads — the two spellings a
    /// `SystemPasteboard` implementation needs and the only two that matter.
    private static let pasteboardIdentifierPrefixes = ["NSPasteboard", "NSPasteboardItem"]

    /// Every occurrence of a pasteboard identifier in `source`, comments removed first.
    ///
    /// A pure function over a string, so it can be run against source that violates the rule —
    /// which is the only way to know it would catch one. See
    /// ``testThePasteboardLintDetectsAPlantedIdentifier``.
    private static func pasteboardIdentifiers(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        let pattern = "\\b(" + pasteboardIdentifierPrefixes.joined(separator: "|")
            + ")[A-Za-z0-9_]*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range, in: code).map { String(code[$0]) }
        }
    }

    /// The tree-wide scan, aimed at the pasteboard table: no `NSPasteboard` identifier is named
    /// outside the family's one permitted file.
    ///
    /// The clipboard rung's whole point is that its decisions run headless over an injected
    /// seam; a second file naming the family is a decision that moved into the half CI cannot
    /// reach — the same shape as the CoreGraphics scan above, for the family `SystemPasteboard`
    /// is the one file for.
    func testNoPasteboardIdentifierEscapesThePasteboardSeamTable() throws {
        let root = try sourcesRoot()
        for seam in Self.filesPermittedToNamePasteboardIdentifiersBySeam.keys.sorted() {
            guard let files = Self.filesPermittedToNamePasteboardIdentifiersBySeam[seam] else {
                continue
            }
            for relativePath in files {
                let directory = root.appendingPathComponent(relativePath)
                    .deletingLastPathComponent()
                guard FileManager.default.fileExists(atPath: directory.path) else {
                    throw InjectionSeamTestError.seamDirectoryMissing(expectedAt: directory.path)
                }
            }
        }

        let sightings = try Self.sightings(
            under: root,
            permitting: Self.filesPermittedToNamePasteboardIdentifiers,
            identifiersIn: Self.pasteboardIdentifiers)

        XCTAssertEqual(
            sightings, [],
            """
            A pasteboard identifier is named outside its seam's permitted file: \
            \(sightings.map(\.description).joined(separator: "; ")). Every decision about the \
            pasteboard must live above the one-file adapter, where a headless suite can drive \
            it; a second naming file is a decision that escaped CI forever.
            """)
    }

    /// The "one file per seam" claim for the pasteboard family, enforced rather than asserted in
    /// a comment — the sibling of ``testEachSeamPermitsExactlyOneFile``, for the family table.
    func testEachPasteboardSeamPermitsExactlyOneFile() {
        XCTAssertFalse(
            Self.filesPermittedToNamePasteboardIdentifiersBySeam.isEmpty,
            """
            The pasteboard seam table must not be empty — an empty table passes "no file names \
            the family" vacuously, and a seam with no file is a seam whose adapter has moved \
            without the amendment noticing.
            """)
        for seam in Self.filesPermittedToNamePasteboardIdentifiersBySeam.keys.sorted() {
            XCTAssertEqual(
                Self.filesPermittedToNamePasteboardIdentifiersBySeam[seam]?.count, 1,
                """
                The pasteboard family permits one file per seam. The \(seam) seam permits \
                \(Self.filesPermittedToNamePasteboardIdentifiersBySeam[seam]?.sorted().joined(separator: ", ") ?? "none"). \
                A second entry means a pasteboard decision has moved below the seam, where no CI \
                run can reach it.
                """)
        }
    }

    /// **Every permitted pasteboard file actually names its family** — the two-sided pin, in the
    /// same shape as ``testEachPermittedFileActuallyNamesItsFamily``.
    ///
    /// Two independent claims, because either one failing alone still passes a one-sided check:
    /// "no other file names the family" passes if the permitted file *also* lost its
    /// implementation (the family used everywhere else — vacuous), and "the permitted file names
    /// the family" passes if several do (the seam has sprung a leak). The exact-set half walks
    /// the whole tree with `permitting: []`, so the set of sighting-bearing files must be
    /// exactly the table's union.
    func testEachPermittedPasteboardFileActuallyNamesItsFamily() throws {
        let root = try sourcesRoot()
        let permitted = Self.filesPermittedToNamePasteboardIdentifiers
        XCTAssertFalse(
            permitted.isEmpty,
            "the permitted set must not be empty — an empty set passes 'no file names it' vacuously")

        for relativePath in permitted.sorted() {
            let source = try String(
                contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
            XCTAssertFalse(
                Self.pasteboardIdentifiers(inSource: source).isEmpty,
                """
                \(relativePath) is permitted to name the pasteboard family, but names none. A \
                permitted file that does not name its family means the family moved somewhere \
                else and the lint cannot see it.
                """)
        }

        let allSightings = try Self.sightings(
            under: root, permitting: [], identifiersIn: Self.pasteboardIdentifiers)
        XCTAssertEqual(
            Set(allSightings.map(\.file)), permitted,
            """
            exactly the permitted set may name the pasteboard family: \
            \(permitted.sorted().joined(separator: ", ")), got \
            \(Set(allSightings.map(\.file)).sorted().joined(separator: ", ")). A file outside the \
            table with a sighting is a leak; a permitted file without one is a vacuous pin.
            """)
    }

    /// The pasteboard family's negative control: planted source is caught, including the
    /// two spellings the prefix rule exists to cover.
    func testThePasteboardLintDetectsAPlantedIdentifier() {
        XCTAssertEqual(
            Self.pasteboardIdentifiers(
                inSource: "let pb = NSPasteboard.general"),
            ["NSPasteboard"],
            "The general pasteboard is the family's front door — the leak that matters most.")

        XCTAssertEqual(
            Self.pasteboardIdentifiers(
                inSource: "let item: NSPasteboardItem = NSPasteboardItem()"),
            ["NSPasteboardItem", "NSPasteboardItem"],
            "The item form a snapshot reads is as much a part of the seam as the general board is.")

        XCTAssertEqual(
            Self.pasteboardIdentifiers(
                inSource: "pb.setData(data, forType: NSPasteboard.PasteboardType.string)"),
            ["NSPasteboard"],
            """
            The prefix rule must cover the whole family — PasteboardType and every other member — \
            without anyone listing its members.
            """)
    }

    /// Comments are stripped before the scan, and that is load-bearing rather than incidental:
    /// the one-file adapter's documentation has to be able to name the family it translates
    /// (`SystemPasteboard`'s does, at length, and should).
    func testThePasteboardLintIgnoresIdentifiersInComments() {
        XCTAssertEqual(
            Self.pasteboardIdentifiers(
                inSource: """
                    /// The one file permitted to name NSPasteboard, deliberately not imported.
                    let general = PasteboardSeam.shared
                    """),
            [],
            "A doc comment naming the family must not trip the lint.")

        XCTAssertEqual(
            Self.pasteboardIdentifiers(
                inSource: """
                    /// The one file permitted to name NSPasteboard.
                    let pb = NSPasteboard.general
                    """),
            ["NSPasteboard"],
            """
            ...but stripping comments must not make the lint blind to real code beside them. \
            Without this, the previous assertion could be satisfied by a scan that gives up on \
            any file containing a comment.
            """)
    }

    // MARK: - The accessibility family (Phase D of injection-adapters)

    /// Files allowed to name an Accessibility identifier, relative to `Sources/`, keyed by seam.
    ///
    /// **One file per seam, and nothing else ever joins a seam's entry** — the H7 rule, stated
    /// for the AX family the injection ladder's accessibility rung needs. `AXSource` is the
    /// adapter: focused-element lookup, insert and read-back in raw `AXUIElement` terms, with
    /// every decision (may this app be typed into at all, what a timeout means, does an
    /// unverified "success" count as failure) above it in ``AccessibilityRungStrategy`` and
    /// ``TargetResolution`` — the H7 doctrine applied to a third system family
    /// (`plan_20260809.md` §2, Phase D), and enforced from the moment the file exists.
    ///
    /// `AXContextSource` is the family's second seam (`accessibility-context`, C12 — the
    /// `KeystrokeSource` precedent): the context adapter's read of the focused application and
    /// its selection, with every decision (empty on failure, Secure Input refusal) above it in
    /// ``AccessibilityContext`` (`Sources/VoccaContext/`). The `kAXSelectedTextAttribute` *read*
    /// is new beside `AXSource`'s write of the same attribute; the prefix set already covers it.
    private static let filesPermittedToNameAccessibilityIdentifiersBySeam: [String: Set<String>] = [
        "accessibility": ["VoccaInject/Accessibility/AXSource.swift"],
        "context": ["VoccaContext/Accessibility/AXContextSource.swift"],
    ]

    /// The accessibility table flattened — every permitted file in every seam. The tree-wide
    /// scan is aimed at this set.
    private static var filesPermittedToNameAccessibilityIdentifiers: Set<String> {
        Set(filesPermittedToNameAccessibilityIdentifiersBySeam.values.flatMap { $0 })
    }

    /// The identifier prefixes that constitute the Accessibility family. `AXUIElement` covers
    /// `AXUIElementCreateSystemWide`, `AXUIElementCopyAttributeValue` and every other member of
    /// the element half by construction; `AXError` is the status half (`AXError.success`); `kAX`
    /// covers the attribute constants (`kAXFocusedUIElementAttribute`,
    /// `kAXSelectedTextAttribute`, ...). `AXObserver` is the family's notification half —
    /// `AXSource` does not name it today, but a future observer-based read would have to, and
    /// the prefix rule is what keeps that out of any other file without somebody listing its
    /// members.
    private static let accessibilityIdentifierPrefixes = [
        "AXUIElement", "AXError", "kAX", "AXObserver",
    ]

    /// Every occurrence of an accessibility identifier in `source`, comments removed first.
    ///
    /// A pure function over a string, so it can be run against source that violates the rule —
    /// which is the only way to know it would catch one. See
    /// ``testTheAccessibilityLintDetectsAPlantedIdentifier``.
    private static func accessibilityIdentifiers(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        let pattern = "\\b(" + accessibilityIdentifierPrefixes.joined(separator: "|")
            + ")[A-Za-z0-9_]*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range, in: code).map { String(code[$0]) }
        }
    }

    /// The tree-wide scan, aimed at the accessibility table: no `AXUIElement`/`kAX` identifier
    /// is named outside the family's one permitted file.
    ///
    /// The AX rung's whole point is that its decisions run headless over injected reads; a
    /// second file naming the family is a decision that moved into the half CI cannot reach —
    /// the same shape as the CoreGraphics and pasteboard scans above, for the family `AXSource`
    /// is the one file for.
    func testNoAccessibilityIdentifierEscapesTheAccessibilitySeamTable() throws {
        let root = try sourcesRoot()
        for seam in Self.filesPermittedToNameAccessibilityIdentifiersBySeam.keys.sorted() {
            guard let files = Self.filesPermittedToNameAccessibilityIdentifiersBySeam[seam] else {
                continue
            }
            for relativePath in files {
                let directory = root.appendingPathComponent(relativePath)
                    .deletingLastPathComponent()
                guard FileManager.default.fileExists(atPath: directory.path) else {
                    throw InjectionSeamTestError.seamDirectoryMissing(expectedAt: directory.path)
                }
            }
        }

        let sightings = try Self.sightings(
            under: root,
            permitting: Self.filesPermittedToNameAccessibilityIdentifiers,
            identifiersIn: Self.accessibilityIdentifiers)

        XCTAssertEqual(
            sightings, [],
            """
            An Accessibility identifier is named outside its seam's permitted file: \
            \(sightings.map(\.description).joined(separator: "; ")). Every decision about the \
            focused field must live above the one-file adapter, where a headless suite can drive \
            it; a second naming file is a decision that escaped CI forever.
            """)
    }

    /// The "one file per seam" claim for the accessibility family, enforced rather than asserted
    /// in a comment — the sibling of ``testEachSeamPermitsExactlyOneFile``, for the family table.
    func testEachAccessibilitySeamPermitsExactlyOneFile() {
        XCTAssertFalse(
            Self.filesPermittedToNameAccessibilityIdentifiersBySeam.isEmpty,
            """
            The accessibility seam table must not be empty — an empty table passes "no file names \
            the family" vacuously, and a seam with no file is a seam whose adapter has moved \
            without the amendment noticing.
            """)
        for seam in Self.filesPermittedToNameAccessibilityIdentifiersBySeam.keys.sorted() {
            XCTAssertEqual(
                Self.filesPermittedToNameAccessibilityIdentifiersBySeam[seam]?.count, 1,
                """
                The accessibility family permits one file per seam. The \(seam) seam permits \
                \(Self.filesPermittedToNameAccessibilityIdentifiersBySeam[seam]?.sorted().joined(separator: ", ") ?? "none"). \
                A second entry means an Accessibility decision has moved below the seam, where no \
                CI run can reach it.
                """)
        }
    }

    /// **Every permitted accessibility file actually names its family** — the two-sided pin, in
    /// the same shape as ``testEachPermittedFileActuallyNamesItsFamily``.
    ///
    /// Two independent claims, because either one failing alone still passes a one-sided check:
    /// "no other file names the family" passes if the permitted file *also* lost its
    /// implementation (the family used everywhere else — vacuous), and "the permitted file names
    /// the family" passes if several do (the seam has sprung a leak). The exact-set half walks
    /// the whole tree with `permitting: []`, so the set of sighting-bearing files must be
    /// exactly the table's union.
    func testEachPermittedAccessibilityFileActuallyNamesItsFamily() throws {
        let root = try sourcesRoot()
        let permitted = Self.filesPermittedToNameAccessibilityIdentifiers
        XCTAssertFalse(
            permitted.isEmpty,
            "the permitted set must not be empty — an empty set passes 'no file names it' vacuously")

        for relativePath in permitted.sorted() {
            let source = try String(
                contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
            XCTAssertFalse(
                Self.accessibilityIdentifiers(inSource: source).isEmpty,
                """
                \(relativePath) is permitted to name the accessibility family, but names none. A \
                permitted file that does not name its family means the family moved somewhere \
                else and the lint cannot see it.
                """)
        }

        let allSightings = try Self.sightings(
            under: root, permitting: [], identifiersIn: Self.accessibilityIdentifiers)
        XCTAssertEqual(
            Set(allSightings.map(\.file)), permitted,
            """
            exactly the permitted set may name the accessibility family: \
            \(permitted.sorted().joined(separator: ", ")), got \
            \(Set(allSightings.map(\.file)).sorted().joined(separator: ", ")). A file outside the \
            table with a sighting is a leak; a permitted file without one is a vacuous pin.
            """)
    }

    /// The accessibility family's negative control: planted source is caught, across the three
    /// identifier halves the prefix rule exists to cover.
    func testTheAccessibilityLintDetectsAPlantedIdentifier() {
        XCTAssertEqual(
            Self.accessibilityIdentifiers(
                inSource: "let element: AXUIElement? = nil"),
            ["AXUIElement"],
            "The focused-element type is the family's front door — the leak that matters most.")

        XCTAssertEqual(
            Self.accessibilityIdentifiers(
                inSource: "guard AXUIElementSetAttributeValue(el, attr, val) == AXError.success else { return false }"),
            ["AXUIElementSetAttributeValue", "AXError"],
            "The write and its status are as much a part of the seam as the element is.")

        XCTAssertEqual(
            Self.accessibilityIdentifiers(
                inSource: "let attr = kAXSelectedTextAttribute as CFString"),
            ["kAXSelectedTextAttribute"],
            "The kAX attribute constants are the whole of what the insert reads and writes.")

        XCTAssertEqual(
            Self.accessibilityIdentifiers(
                inSource: "func observe(_ cb: AXObserverCallback, _ ref: AXObserver) {}"),
            ["AXObserverCallback", "AXObserver"],
            """
            The observer half must be covered too — AXSource does not name it today, which is \
            exactly why the prefix rule guards it rather than a list of the members somebody \
            might add.
            """)
    }

    /// Comments are stripped before the scan, and that is load-bearing rather than incidental:
    /// the one-file adapter's documentation has to be able to name the family it translates
    /// (`AXSource`'s does, at length, and should).
    func testTheAccessibilityLintIgnoresIdentifiersInComments() {
        XCTAssertEqual(
            Self.accessibilityIdentifiers(
                inSource: """
                    /// The one file permitted to name AXUIElement and the kAX attributes.
                    let focused = resolveFocusedElement()
                    """),
            [],
            "A doc comment naming the family must not trip the lint.")

        XCTAssertEqual(
            Self.accessibilityIdentifiers(
                inSource: """
                    /// The one file permitted to name AXUIElement.
                    let element: AXUIElement? = nil
                    """),
            ["AXUIElement"],
            """
            ...but stripping comments must not make the lint blind to real code beside them. \
            Without this, the previous assertion could be satisfied by a scan that gives up on \
            any file containing a comment.
            """)
    }

    // MARK: - The Secure Input family (Phase D of injection-adapters)

    /// Files allowed to name `IsSecureEventInputEnabled`, relative to `Sources/`, keyed by seam.
    ///
    /// **One file per seam, and nothing else ever joins a seam's entry** — the H7 rule, stated
    /// for the Carbon read. The call is the family's whole form, and it has three seams because
    /// three mechanisms read it: the tap-health poll's ``SystemSecureInputState``
    /// (`VoccaHotkey/SecureInput.swift`, hotkey-source phase 6 — the file predates this aspect
    /// and its read is its own seam, exactly as the tap adapter predates the keystroke seam in
    /// the CoreGraphics table), the injection-time read the ladder resolves through
    /// (`SecureInputRead.swift`, the `injection-adapters` addition), and the context-time read
    /// the `accessibility-context` aspect resolves through (`ContextSecureInputRead.swift` —
    /// the decision seam `SecureInputReading` lives in `VoccaInject` and is unreachable from
    /// `VoccaContext`, so M5b needs the module's own permitted Carbon file). All call the same
    /// one-line Carbon API; each seam's single file is the only place its half of the read may
    /// be named (`plan_20260809.md` §2, Phase D).
    private static let filesPermittedToNameSecureInputIdentifiersBySeam: [String: Set<String>] = [
        "tapHealthPoll": ["VoccaHotkey/SecureInput.swift"],
        "injectionTimeRead": ["VoccaInject/Accessibility/SecureInputRead.swift"],
        "contextRead": ["VoccaContext/Accessibility/ContextSecureInputRead.swift"],
    ]

    /// The Secure Input table flattened — every permitted file in every seam. The tree-wide scan
    /// is aimed at this set.
    private static var filesPermittedToNameSecureInputIdentifiers: Set<String> {
        Set(filesPermittedToNameSecureInputIdentifiersBySeam.values.flatMap { $0 })
    }

    /// The identifier prefixes that constitute the Secure Input family: the one Carbon call,
    /// whole. There is nothing else to list, which is why the prefix rule costs nothing here —
    /// it is the same shape as the other families', applied to a family with one member.
    private static let secureInputIdentifierPrefixes = ["IsSecureEventInputEnabled"]

    /// Every occurrence of a Secure Input identifier in `source`, comments removed first.
    ///
    /// A pure function over a string, so it can be run against source that violates the rule —
    /// which is the only way to know it would catch one. See
    /// ``testTheSecureInputLintDetectsAPlantedIdentifier``.
    private static func secureInputIdentifiers(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        let pattern = "\\b(" + secureInputIdentifierPrefixes.joined(separator: "|")
            + ")[A-Za-z0-9_]*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range, in: code).map { String(code[$0]) }
        }
    }

    /// The tree-wide scan, aimed at the Secure Input table: `IsSecureEventInputEnabled` is not
    /// named outside the family's one permitted file per seam.
    ///
    /// The read has two seams — the tap-health poll's (hotkey-source phase 6) and the
    /// injection-time one — and the scan holds both to the same rule: the Carbon call is a fact
    /// about other people's software, so nothing that *decides* over it may name it.
    func testNoSecureInputIdentifierEscapesTheSecureInputSeamTable() throws {
        let root = try sourcesRoot()
        for seam in Self.filesPermittedToNameSecureInputIdentifiersBySeam.keys.sorted() {
            guard let files = Self.filesPermittedToNameSecureInputIdentifiersBySeam[seam] else {
                continue
            }
            for relativePath in files {
                let directory = root.appendingPathComponent(relativePath)
                    .deletingLastPathComponent()
                guard FileManager.default.fileExists(atPath: directory.path) else {
                    throw InjectionSeamTestError.seamDirectoryMissing(expectedAt: directory.path)
                }
            }
        }

        let sightings = try Self.sightings(
            under: root,
            permitting: Self.filesPermittedToNameSecureInputIdentifiers,
            identifiersIn: Self.secureInputIdentifiers)

        XCTAssertEqual(
            sightings, [],
            """
            IsSecureEventInputEnabled is named outside its seam's permitted file: \
            \(sightings.map(\.description).joined(separator: "; ")). The decision over it is what \
            the suite tests, over an injected read; a second naming file is that decision \
            escaping CI forever.
            """)
    }

    /// The "one file per seam" claim for the Secure Input family, enforced rather than asserted
    /// in a comment — the sibling of ``testEachSeamPermitsExactlyOneFile``, for the family table.
    func testEachSecureInputSeamPermitsExactlyOneFile() {
        XCTAssertFalse(
            Self.filesPermittedToNameSecureInputIdentifiersBySeam.isEmpty,
            """
            The Secure Input seam table must not be empty — an empty table passes "no file names \
            the family" vacuously, and a seam with no file is a seam whose adapter has moved \
            without the amendment noticing.
            """)
        for seam in Self.filesPermittedToNameSecureInputIdentifiersBySeam.keys.sorted() {
            XCTAssertEqual(
                Self.filesPermittedToNameSecureInputIdentifiersBySeam[seam]?.count, 1,
                """
                The Secure Input family permits one file per seam. The \(seam) seam permits \
                \(Self.filesPermittedToNameSecureInputIdentifiersBySeam[seam]?.sorted().joined(separator: ", ") ?? "none"). \
                A second entry means a Secure Input decision has moved below the seam, where no CI \
                run can reach it.
                """)
        }
    }

    /// **Every permitted Secure Input file actually names its family** — the two-sided pin, in
    /// the same shape as ``testEachPermittedFileActuallyNamesItsFamily``.
    ///
    /// Two independent claims, because either one failing alone still passes a one-sided check:
    /// "no other file names the family" passes if the permitted file *also* lost its
    /// implementation (the family used everywhere else — vacuous), and "the permitted file names
    /// the family" passes if several do (the seam has sprung a leak). The exact-set half walks
    /// the whole tree with `permitting: []`, so the set of sighting-bearing files must be
    /// exactly the table's union.
    func testEachPermittedSecureInputFileActuallyNamesItsFamily() throws {
        let root = try sourcesRoot()
        let permitted = Self.filesPermittedToNameSecureInputIdentifiers
        XCTAssertFalse(
            permitted.isEmpty,
            "the permitted set must not be empty — an empty set passes 'no file names it' vacuously")

        for relativePath in permitted.sorted() {
            let source = try String(
                contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
            XCTAssertFalse(
                Self.secureInputIdentifiers(inSource: source).isEmpty,
                """
                \(relativePath) is permitted to name the Secure Input family, but names none. A \
                permitted file that does not name its family means the family moved somewhere \
                else and the lint cannot see it.
                """)
        }

        let allSightings = try Self.sightings(
            under: root, permitting: [], identifiersIn: Self.secureInputIdentifiers)
        XCTAssertEqual(
            Set(allSightings.map(\.file)), permitted,
            """
            exactly the permitted set may name the Secure Input family: \
            \(permitted.sorted().joined(separator: ", ")), got \
            \(Set(allSightings.map(\.file)).sorted().joined(separator: ", ")). A file outside the \
            table with a sighting is a leak; a permitted file without one is a vacuous pin.
            """)
    }

    /// The Secure Input family's negative control: planted source is caught, including the
    /// shipped call's own shape.
    func testTheSecureInputLintDetectsAPlantedIdentifier() {
        XCTAssertEqual(
            Self.secureInputIdentifiers(inSource: "IsSecureEventInputEnabled()"),
            ["IsSecureEventInputEnabled"],
            "The Carbon read is the whole family — one line, and the prefix rule is its whole form.")

        XCTAssertEqual(
            Self.secureInputIdentifiers(
                inSource: "func isSecureInputActive() async -> Bool { IsSecureEventInputEnabled() }"),
            ["IsSecureEventInputEnabled"],
            """
            The shipped call's own shape must be caught, in code — a lint that missed it would \
            pass the file it exists to confine.
            """)
    }

    /// Comments are stripped before the scan, and that is load-bearing rather than incidental:
    /// both permitted files' documentation names the call, at length, and should.
    func testTheSecureInputLintIgnoresIdentifiersInComments() {
        XCTAssertEqual(
            Self.secureInputIdentifiers(
                inSource: """
                    /// The one file permitted to name IsSecureEventInputEnabled, deliberately.
                    let read = secureInputReader
                    """),
            [],
            "A doc comment naming the call must not trip the lint.")

        XCTAssertEqual(
            Self.secureInputIdentifiers(
                inSource: """
                    /// The one file permitted to name IsSecureEventInputEnabled.
                    func isSecureInputActive() async -> Bool { IsSecureEventInputEnabled() }
                    """),
            ["IsSecureEventInputEnabled"],
            """
            ...but stripping comments must not make the lint blind to real code beside them. \
            Without this, the previous assertion could be satisfied by a scan that gives up on \
            any file containing a comment.
            """)
    }

    // MARK: - The Security family (byok-provider)

    /// Files allowed to name a `Security`/`SecItem`/`kSec` identifier, relative to `Sources/`,
    /// keyed by seam.
    ///
    /// **One file per seam, and nothing else ever joins a seam's entry** — the H7 rule, stated
    /// for the Keychain family, the first `Security` code in the repo. `SystemKeychainKeyProvider`
    /// is the adapter: one `SecItemCopyMatching` read of the `dev.vocca.Vocca.byok-key` generic
    /// password, in raw `Security` terms, with every decision (absent vs locked vs unreadable,
    /// what a nil key *means*) above it in `BYOKCleanupProvider` over the injected ``KeyProvider``
    /// seam (`plan_20260818.md` §1.1). The family is tree-wide: no other `Sources/` file names
    /// `Security` today, so no per-module scoping is needed (unlike `FileManager`).
    private static let filesPermittedToNameSecurityIdentifiersBySeam: [String: Set<String>] = [
        "keychain": ["VoccaText/LLM/SystemKeychainKeyProvider.swift"],
    ]

    /// The Security table flattened — every permitted file in every seam. The tree-wide scan
    /// is aimed at this set.
    private static var filesPermittedToNameSecurityIdentifiers: Set<String> {
        Set(filesPermittedToNameSecurityIdentifiersBySeam.values.flatMap { $0 })
    }

    /// The identifier prefixes that constitute the Security family. `SecItem` covers
    /// `SecItemCopyMatching` and every other member of the item half by construction; `kSec`
    /// covers the query constants (`kSecClassGenericPassword`, `kSecAttrService`, `kSecReturnData`,
    /// `kSecMatchLimit`, ...); `SecKeychain` covers the older keychain handle half — the three
    /// spellings a Keychain read needs and the only ones that matter.
    private static let securityIdentifierPrefixes = ["SecItem", "kSec", "SecKeychain"]

    /// Every occurrence of a Security identifier in `source`, comments removed first.
    ///
    /// A pure function over a string, so it can be run against source that violates the rule —
    /// which is the only way to know it would catch one. See
    /// ``testTheSecurityLintDetectsAPlantedIdentifier``.
    private static func securityIdentifiers(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        let pattern = "\\b(" + securityIdentifierPrefixes.joined(separator: "|")
            + ")[A-Za-z0-9_]*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range, in: code).map { String(code[$0]) }
        }
    }

    /// The tree-wide scan, aimed at the Security table: no `SecItem`/`kSec` identifier is named
    /// outside the family's one permitted file.
    ///
    /// The BYOK provider's whole point is that its decisions run headless over the injected
    /// ``KeyProvider`` seam; a second file naming the family is a decision (or, worse, a leaked
    /// key path) that moved into the half CI cannot reach — the same shape as the other scans
    /// above, for the family `SystemKeychainKeyProvider` is the one file for.
    func testNoSecurityIdentifierEscapesTheSecuritySeamTable() throws {
        let root = try sourcesRoot()
        for seam in Self.filesPermittedToNameSecurityIdentifiersBySeam.keys.sorted() {
            guard let files = Self.filesPermittedToNameSecurityIdentifiersBySeam[seam] else {
                continue
            }
            for relativePath in files {
                let directory = root.appendingPathComponent(relativePath)
                    .deletingLastPathComponent()
                guard FileManager.default.fileExists(atPath: directory.path) else {
                    throw InjectionSeamTestError.seamDirectoryMissing(expectedAt: directory.path)
                }
            }
        }

        let sightings = try Self.sightings(
            under: root,
            permitting: Self.filesPermittedToNameSecurityIdentifiers,
            identifiersIn: Self.securityIdentifiers)

        XCTAssertEqual(
            sightings, [],
            """
            A Security identifier is named outside its seam's permitted file: \
            \(sightings.map(\.description).joined(separator: "; ")). Every decision about the \
            BYOK key must live above the one-file adapter, where a headless suite can drive it; \
            a second naming file is a key path that escaped CI forever.
            """)
    }

    /// The "one file per seam" claim for the Security family, enforced rather than asserted in
    /// a comment — the sibling of ``testEachSeamPermitsExactlyOneFile``, for the family table.
    func testEachSecuritySeamPermitsExactlyOneFile() {
        XCTAssertFalse(
            Self.filesPermittedToNameSecurityIdentifiersBySeam.isEmpty,
            """
            The Security seam table must not be empty — an empty table passes "no file names the \
            family" vacuously, and a seam with no file is a seam whose adapter has moved without \
            the amendment noticing.
            """)
        for seam in Self.filesPermittedToNameSecurityIdentifiersBySeam.keys.sorted() {
            XCTAssertEqual(
                Self.filesPermittedToNameSecurityIdentifiersBySeam[seam]?.count, 1,
                """
                The Security family permits one file per seam. The \(seam) seam permits \
                \(Self.filesPermittedToNameSecurityIdentifiersBySeam[seam]?.sorted().joined(separator: ", ") ?? "none"). \
                A second entry means a Keychain decision has moved below the seam, where no CI run \
                can reach it.
                """)
        }
    }

    /// **Every permitted Security file actually names its family** — the two-sided pin, in the
    /// same shape as ``testEachPermittedFileActuallyNamesItsFamily``.
    ///
    /// Two independent claims, because either one failing alone still passes a one-sided check:
    /// "no other file names the family" passes if the permitted file *also* lost its
    /// implementation (the family used everywhere else — vacuous), and "the permitted file names
    /// the family" passes if several do (the seam has sprung a leak). The exact-set half walks
    /// the whole tree with `permitting: []`, so the set of sighting-bearing files must be
    /// exactly the table's union.
    func testEachPermittedSecurityFileActuallyNamesItsFamily() throws {
        let root = try sourcesRoot()
        let permitted = Self.filesPermittedToNameSecurityIdentifiers
        XCTAssertFalse(
            permitted.isEmpty,
            "the permitted set must not be empty — an empty set passes 'no file names it' vacuously")

        for relativePath in permitted.sorted() {
            let source = try String(
                contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
            XCTAssertFalse(
                Self.securityIdentifiers(inSource: source).isEmpty,
                """
                \(relativePath) is permitted to name the Security family, but names none. A \
                permitted file that does not name its family means the family moved somewhere else \
                and the lint cannot see it.
                """)
        }

        let allSightings = try Self.sightings(
            under: root, permitting: [], identifiersIn: Self.securityIdentifiers)
        XCTAssertEqual(
            Set(allSightings.map(\.file)), permitted,
            """
            exactly the permitted set may name the Security family: \
            \(permitted.sorted().joined(separator: ", ")), got \
            \(Set(allSightings.map(\.file)).sorted().joined(separator: ", ")). A file outside the \
            table with a sighting is a leak; a permitted file without one is a vacuous pin.
            """)
    }

    /// The Security family's negative control: planted source is caught, across the three
    /// identifier halves the prefix rule exists to cover.
    func testTheSecurityLintDetectsAPlantedIdentifier() {
        XCTAssertEqual(
            Self.securityIdentifiers(
                inSource: "let status = SecItemCopyMatching(query, &result)"),
            ["SecItemCopyMatching"],
            "The item read is the family's front door — the leak that matters most.")

        XCTAssertEqual(
            Self.securityIdentifiers(
                inSource: "query[kSecClass as String] = kSecClassGenericPassword"),
            ["kSecClass", "kSecClassGenericPassword"],
            "The kSec query constants are the whole of what the Keychain read is built from.")

        XCTAssertEqual(
            Self.securityIdentifiers(
                inSource: "var keychainRef: SecKeychain? = nil"),
            ["SecKeychain"],
            """
            The older keychain-handle half must be covered too — the adapter does not name it \
            today, which is exactly why the prefix rule guards it rather than a list of members.
            """)
    }

    /// The Security family's planted-tree negative control: a `SecItem` planted in another file
    /// is caught by the real tree-wide walk.
    ///
    /// The real check's own walk (`sightings(under:permitting:identifiersIn:)`) is run against
    /// a fabricated tree with a planted `SecItemCopyMatching` call in a file outside the
    /// permitted one — the B9 "a planted `SecItem` in any other `Sources/` file is detected"
    /// claim, run rather than assumed. The permitted file is deliberately not present, so
    /// `permitting: []` scans the whole tree and the planted file must surface.
    func testTheSecurityScanSeesAPlantedIdentifierInAnotherFile() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-security-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent("VoccaOther"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try "let status = SecItemCopyMatching(query, &result)\n".write(
            to: root.appendingPathComponent("VoccaOther/Leaky.swift"), atomically: true,
            encoding: .utf8)

        let sightings = try Self.sightings(
            under: root, permitting: [], identifiersIn: Self.securityIdentifiers)

        XCTAssertEqual(
            sightings,
            [EventTypeSighting(file: "VoccaOther/Leaky.swift", identifier: "SecItemCopyMatching")],
            """
            The tree-wide Security scan must report a SecItem planted in another file: got \
            \(sightings.map(\.description).joined(separator: "; ")). A scan that misses it \
            permits a Keychain read to escape the seam's one file.
            """)
    }

    /// Comments are stripped before the scan, and that is load-bearing rather than incidental:
    /// the one-file adapter's documentation has to be able to name the family it translates
    /// (`SystemKeychainKeyProvider`'s does, at length, and should).
    func testTheSecurityLintIgnoresIdentifiersInComments() {
        XCTAssertEqual(
            Self.securityIdentifiers(
                inSource: """
                    /// The one file permitted to name SecItemCopyMatching and the kSec constants.
                    let provider = SystemKeychainKeyProvider()
                    """),
            [],
            "A doc comment naming the family must not trip the lint.")

        XCTAssertEqual(
            Self.securityIdentifiers(
                inSource: """
                    /// The one file permitted to name SecItemCopyMatching.
                    let status = SecItemCopyMatching(query, &result)
                    """),
            ["SecItemCopyMatching"],
            """
            ...but stripping comments must not make the lint blind to real code beside them. \
            Without this, the previous assertion could be satisfied by a scan that gives up on any \
            file containing a comment.
            """)
    }

    // MARK: - The FileManager family (Phase A of failsafe-surface)

    /// Files allowed to name `FileManager`, relative to **each seam's own module root**, keyed by
    /// seam.
    ///
    /// **One file per seam, and nothing else ever joins a seam's entry** — the H7 rule, stated
    /// for the FileManager family. `FileSystemJournalStore` is the journal seam's adapter:
    /// Application Support path resolution, directory creation, and the atomic
    /// temp-write-then-rename commit, in raw `FileManager` terms, with every decision (bounded
    /// eviction, purge-on-resolve, load-on-launch) above it in ``RecoveryJournal`` over the
    /// injected ``JournalStore`` seam (`plan_20260809.md` §2, Phase A). `FileSystemDictionaryStore`
    /// is the dictionary seam's, added by the `user-dictionary` aspect: the same adapter shape —
    /// load, atomic save — with every decision (corrupt-entry tolerance, order, the
    /// temp-write→rename pair) above it in the headless store tests. `PersistentInjectionStrategyStore`
    /// is the strategy seam's, added by the `store-seam` aspect: the same adapter shape again —
    /// load, atomic update/save — with every decision (version tolerance, corrupt-element
    /// skips, the learning cap) above it in the headless store tests. `PersistentUsageStore` is
    /// the usage seam's, added by the `usage-store` aspect: the same adapter shape once more —
    /// load, atomic save — with every decision (version tolerance, per-row skips, the
    /// bucket-bounds check) above it in the headless store tests. It is the only file in its
    /// module, which is the cleanest form the rule takes. `PersistentConsentStore` is the
    /// consent seam's, added by the `consent-store` aspect: the same adapter shape again —
    /// load, atomic set/save — with every decision (version tolerance, bundle-ID validation
    /// skips, the consent cap) above it in the headless store tests. It is the only file in
    /// its module, which is the cleanest form the rule takes. `ActionAuditFileSystem` is the
    /// actions seam's, added by the `audit-log` aspect: the same adapter shape once more —
    /// directory creation, listing, the atomic temp-write→`replaceItemAt` commit, reads and
    /// idempotent removal — with every decision (the next ordinal, oldest-first eviction, the
    /// skip-loudly tolerance, and whether a failure is loud or swallowed) above it in
    /// `FileSystemActionAuditStore` over the injected seam. An audit log whose eviction or
    /// ordinal arithmetic lived below the seam would be the one decision in this module that no
    /// headless run could ever reach — and it is the decision that can silently overwrite the
    /// record of what an action did. `ActionConfigFileSystem` is the action-config seam's, added
    /// by the `enablement-store` aspect: the same adapter shape once more — directory creation,
    /// the atomic temp-write→`replaceItemAt` commit, reads and an existence check — with every
    /// decision (the caps, the path rule, the unknown-key refusal, the empty-answer tolerance,
    /// and whether a failure is loud or swallowed) above it in `ActionConfigStore` over the
    /// injected seam. A second FileManager-naming file in `VoccaActions` was deliberately made
    /// this seam rather than a widening of the audit one: the audit protocol (ordinals, listing,
    /// removal) is the audit's vocabulary, not the config's, and one seam per concern is what
    /// keeps each decision headless-testable over its own double. `ConversationHistoryStore` is
    /// the conversation seam's, added by the `history-store` aspect: the same adapter shape once
    /// more — directory creation, the atomic temp-write→`replaceItemAt` commit, reads, an
    /// existence check and removal — with every decision (the tolerant per-row decode, the 50-turn
    /// oldest-first eviction, the 2000-character truncation, the load-never-writes contract)
    /// above it in the store over the injected seam. A bounded conversation history whose
    /// eviction or truncation lived below the seam would be the one decision in this module that
    /// no headless run could ever reach — and it is the decision that can silently delete what a
    /// user said.
    ///
    /// **The family is scoped per module, and that is a correction to the plan, not a
    /// weakening of it.** `FileManager` is already named in three `VoccaASR` files
    /// (`ModelStore.swift`, `ModelDownloader.swift`, `DefaultModelTransport.swift`), so a
    /// tree-wide "exactly one file names `FileManager`" claim is impossible. The claim this
    /// family enforces is the one that matters: within each module that owns a seam, exactly
    /// the seam's one file names the file system, and the seam's logic — the decisions —
    /// names none of it. The scan root is each seam's module
    /// (`fileManagerSeamModuleRoots`), the table is keyed on module-relative paths, and the
    /// family asserts one file per seam, not one file for the whole tree.
    private static let filesPermittedToNameFileManagerIdentifiersBySeam: [String: Set<String>] = [
        "journal": ["Journal/FileSystemJournalStore.swift"],
        "dictionary": ["Dictionary/FileSystemDictionaryStore.swift"],
        "config": ["Cleanup/CleanupConfigStore.swift"],
        "strategy": ["Memory/PersistentInjectionStrategyStore.swift"],
        "usage": ["PersistentUsageStore.swift"],
        "consent": ["Consent/PersistentConsentStore.swift"],
        "actions": ["Audit/ActionAuditFileSystem.swift"],
        "action-config": ["Config/ActionConfigFileSystem.swift"],
        "conversation": ["ConversationHistoryStore.swift"],
        "skills": ["Skills/HarnessSkillFileSystem.swift"],
    ]

    /// The module root each FileManager seam scans, keyed by the same seam names as
    /// ``filesPermittedToNameFileManagerIdentifiersBySeam``. The table's paths are
    /// module-relative, so each row needs its own root: the journal and strategy rows scan
    /// `VoccaInject`, the dictionary and config rows scan `VoccaText`, the usage row scans
    /// `VoccaUsage`, the consent row scans `VoccaContext`, the actions and action-config rows scan
    /// `VoccaActions`, and the conversation row scans `VoccaConversation` — the per-seam claim
    /// actually reaches the module that owns each seam, and stops at it.
    private static let fileManagerSeamModuleRoots: [String: String] = [
        "journal": "VoccaInject",
        "dictionary": "VoccaText",
        "config": "VoccaText",
        "strategy": "VoccaInject",
        "usage": "VoccaUsage",
        "consent": "VoccaContext",
        "actions": "VoccaActions",
        "action-config": "VoccaActions",
        "conversation": "VoccaConversation",
        "skills": "VoccaContext",
    ]

    /// The FileManager table flattened — every permitted file in every seam. The module-wide
    /// scan is aimed at this set.
    private static var filesPermittedToNameFileManagerIdentifiers: Set<String> {
        Set(filesPermittedToNameFileManagerIdentifiersBySeam.values.flatMap { $0 })
    }

    /// The FileManager permitted files grouped by module — the per-module union the escape scan
    /// aims at. VoccaText owns two FileManager seams (`dictionary` + `config`), so the union is
    /// what "within this module, only the seam adapters name the family" means.
    private static func fileManagerFilesPermittedByModule() -> [String: Set<String>] {
        var byModule: [String: Set<String>] = [:]
        for seam in filesPermittedToNameFileManagerIdentifiersBySeam.keys {
            guard
                let module = fileManagerSeamModuleRoots[seam],
                let files = filesPermittedToNameFileManagerIdentifiersBySeam[seam]
            else {
                continue
            }
            byModule[module, default: []].formUnion(files)
        }
        return byModule
    }

    /// The identifier prefixes that constitute the FileManager family: the one type, whole.
    /// There is nothing else to list, which is why the prefix rule costs nothing here — it is
    /// the same shape as the other families', applied to a family with one member.
    private static let fileManagerIdentifierPrefixes = ["FileManager"]

    /// Every occurrence of a FileManager identifier in `source`, comments removed first.
    ///
    /// A pure function over a string, so it can be run against source that violates the rule —
    /// which is the only way to know it would catch one. See
    /// ``testTheFileManagerLintDetectsAPlantedIdentifier``.
    private static func fileManagerIdentifiers(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        let pattern = "\\b(" + fileManagerIdentifierPrefixes.joined(separator: "|")
            + ")[A-Za-z0-9_]*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range, in: code).map { String(code[$0]) }
        }
    }

    /// The per-module scans, aimed at the FileManager table: within each module that owns a
    /// FileManager seam, no `FileManager` identifier is named outside that module's permitted
    /// files.
    ///
    /// The permit set is the **union of the module's seam files**, not one seam's row: since the
    /// `cleanup-config` aspect, VoccaText owns two FileManager seams (`dictionary` +
    /// `config`), and each adapter is the other's "outside" unless the module's union is the
    /// permit set. The seam's whole point is that its decisions run headless over an injected
    /// seam; a file naming the family in the same module beyond the seam table is a decision
    /// that moved into the half CI cannot reach — the same shape as the other scans above, for
    /// the family the journal, dictionary, config and strategy adapters are the one file each
    /// for. The
    /// scan root is each seam's module (`fileManagerSeamModuleRoots`), grouped per module.
    func testNoFileManagerIdentifierEscapesTheFileManagerSeamTable() throws {
        let sources = try sourcesRoot()
        let permittedByModule = Self.fileManagerFilesPermittedByModule()
        for (module, permitted) in permittedByModule.sorted(by: { $0.key < $1.key }) {
            let root = sources.appendingPathComponent(module)
            for relativePath in permitted {
                let directory = root.appendingPathComponent(relativePath)
                    .deletingLastPathComponent()
                guard FileManager.default.fileExists(atPath: directory.path) else {
                    throw InjectionSeamTestError.seamDirectoryMissing(expectedAt: directory.path)
                }
            }

            let sightings = try Self.sightings(
                under: root,
                permitting: permitted,
                identifiersIn: Self.fileManagerIdentifiers)

            XCTAssertEqual(
                sightings, [],
                """
                FileManager is named outside \(module)'s permitted FileManager files: \
                \(sightings.map(\.description).joined(separator: "; ")). Every decision about the \
                file system must live above the one-file-per-seam adapters, where a headless suite \
                can drive it; a file naming the family in \(module) beyond the seam table is a \
                decision that escaped CI forever.
                """)
        }
    }

    /// The "one file per seam" claim for the FileManager family, enforced rather than asserted
    /// in a comment — the sibling of ``testEachSeamPermitsExactlyOneFile``, for the family table.
    ///
    /// The keys-equal assertion is the review'd form of the same claim: the module-root table
    /// and the seam table must name exactly the same seams, or a seam whose adapter moved
    /// without its root following would scan the wrong module.
    func testEachFileManagerSeamPermitsExactlyOneFile() {
        XCTAssertFalse(
            Self.filesPermittedToNameFileManagerIdentifiersBySeam.isEmpty,
            """
            The FileManager seam table must not be empty — an empty table passes "no file names \
            the family" vacuously, and a seam with no file is a seam whose adapter has moved \
            without the amendment noticing.
            """)
        XCTAssertEqual(
            Set(Self.fileManagerSeamModuleRoots.keys),
            Set(Self.filesPermittedToNameFileManagerIdentifiersBySeam.keys),
            """
            The module-root table and the FileManager seam table must name exactly the same \
            seams: root-only seams and seam-only roots are both a table the other half never \
            enforces.
            """)
        for seam in Self.filesPermittedToNameFileManagerIdentifiersBySeam.keys.sorted() {
            XCTAssertEqual(
                Self.filesPermittedToNameFileManagerIdentifiersBySeam[seam]?.count, 1,
                """
                The FileManager family permits one file per seam. The \(seam) seam permits \
                \(Self.filesPermittedToNameFileManagerIdentifiersBySeam[seam]?.sorted().joined(separator: ", ") ?? "none"). \
                A second entry means a seam decision has moved below the seam, where no CI \
                run can reach it.
                """)
        }
    }

    /// **The FileManager seam table names exactly the ten shipped seams** — the `store-seam`
    /// aspect's S15 pin, widened five times: `journal` (VoccaInject), `dictionary` (VoccaText),
    /// `config` (VoccaText), the strategy store the `store-seam` aspect adds (VoccaInject), the
    /// usage ledger the `usage-store` aspect adds (VoccaUsage), the consent store the
    /// `consent-store` aspect adds (VoccaContext), the audit log the `audit-log` aspect adds
    /// (VoccaActions), the action-config store the `enablement-store` aspect adds
    /// (VoccaActions), and the conversation store the `history-store` aspect adds
    /// (VoccaConversation). An exact-set pin, so a seam
    /// that moves without its row — or a row that appears without a seam — fails here rather
    /// than in the review. Widening it is the deliberate, reviewable act of admitting a ninth
    /// place in this tree where the file system is touched at all.
    func testTheFileManagerSeamTableNamesExactlyTheTenShippedSeams() {
        XCTAssertEqual(
            Set(Self.filesPermittedToNameFileManagerIdentifiersBySeam.keys),
            [
                "journal", "dictionary", "config", "strategy", "usage", "consent", "actions",
                "action-config", "conversation", "skills",
            ],
            """
            The FileManager seam table must name exactly the ten shipped seams: journal, \
            dictionary, config, strategy, usage, consent, actions, action-config, conversation. \
            Got \
            \(Self.filesPermittedToNameFileManagerIdentifiersBySeam.keys.sorted().joined(separator: ", ")). \
            A seam whose adapter moved without its row, or a row without a seam, is a leak the \
            other pins cannot see.
            """)
    }

    /// **Every permitted FileManager file actually names its family** — the two-sided pin, in
    /// the same shape as ``testEachPermittedFileActuallyNamesItsFamily``.
    ///
    /// Two independent claims, because either one failing alone still passes a one-sided check:
    /// "no other file names the family" passes if the permitted file *also* lost its
    /// implementation (the family used everywhere else — vacuous), and "the permitted file names
    /// the family" passes if several do (the seam has sprung a leak). The exact-set half walks
    /// each seam's module with `permitting: []`, so the union of sighting-bearing files across
    /// the modules must be exactly the table's union.
    func testEachPermittedFileManagerFileActuallyNamesItsFamily() throws {
        let sources = try sourcesRoot()
        let permitted = Self.filesPermittedToNameFileManagerIdentifiers
        XCTAssertFalse(
            permitted.isEmpty,
            "the permitted set must not be empty — an empty set passes 'no file names it' vacuously")

        for seam in Self.filesPermittedToNameFileManagerIdentifiersBySeam.keys.sorted() {
            guard
                let files = Self.filesPermittedToNameFileManagerIdentifiersBySeam[seam],
                let module = Self.fileManagerSeamModuleRoots[seam]
            else {
                continue
            }
            let root = sources.appendingPathComponent(module)
            for relativePath in files.sorted() {
                let source = try String(
                    contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
                XCTAssertFalse(
                    Self.fileManagerIdentifiers(inSource: source).isEmpty,
                    """
                    \(relativePath) is permitted to name FileManager, but names none. A permitted \
                    file that does not name its family means the family moved somewhere else and the \
                    lint cannot see it.
                    """)
            }
        }

        var allSightings: [EventTypeSighting] = []
        for seam in Self.filesPermittedToNameFileManagerIdentifiersBySeam.keys.sorted() {
            guard let module = Self.fileManagerSeamModuleRoots[seam] else { continue }
            allSightings += try Self.sightings(
                under: sources.appendingPathComponent(module),
                permitting: [],
                identifiersIn: Self.fileManagerIdentifiers)
        }
        XCTAssertEqual(
            Set(allSightings.map(\.file)), permitted,
            """
            exactly the permitted set may name FileManager within the FileManager seams' modules: \
            \(permitted.sorted().joined(separator: ", ")), got \
            \(Set(allSightings.map(\.file)).sorted().joined(separator: ", ")). A file outside the \
            table with a sighting is a leak; a permitted file without one is a vacuous pin.
            """)
    }

    /// The FileManager family's planted-tree negative control: the per-seam scan reaches a
    /// `FileManager` identifier planted inside the fabricated `VoccaText` root, and stops at it.
    ///
    /// The real check's own walk (`sightings(under:permitting:identifiersIn:)`) is run against
    /// a planted tree — the `InjectionBoundaryPins.swift:364-405` shape — rooted at a fabricated
    /// `VoccaText` beside a control file outside it. The planted file is sighted and the
    /// outside file is not: that is what proves the per-seam root actually reaches `VoccaText`
    /// and stops at the module boundary, instead of scanning the whole tree or missing the
    /// module it claims to guard.
    func testTheFileManagerScanSeesAPlantedIdentifierAtTheVoccaTextRoot() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-filemanager-\(UUID().uuidString)")
        let textRoot = scratch.appendingPathComponent("VoccaText")
        let outsideRoot = scratch.appendingPathComponent("VoccaOther")
        try FileManager.default.createDirectory(at: textRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        try "let manager = FileManager.default\n".write(
            to: textRoot.appendingPathComponent("Planted.swift"), atomically: true,
            encoding: .utf8)
        try "let manager = FileManager.default\n".write(
            to: outsideRoot.appendingPathComponent("Control.swift"), atomically: true,
            encoding: .utf8)

        let sightings = try Self.sightings(
            under: textRoot, permitting: [], identifiersIn: Self.fileManagerIdentifiers)

        XCTAssertEqual(
            Set(sightings.map(\.file)), ["Planted.swift"],
            """
            The VoccaText-rooted scan must see the planted identifier and stop at the module \
            root: got \(Set(sightings.map(\.file)).sorted().joined(separator: ", ")). A file \
            outside VoccaText that is flagged proves the per-seam root wanders; a planted file \
            that is not flagged proves the scan does not reach the module it claims to guard.
            """)
        XCTAssertTrue(
            sightings.allSatisfy { $0.identifier == "FileManager" },
            """
            The sighted identifier must be the planted family member: got \
            \(Set(sightings.map(\.identifier)).sorted().joined(separator: ", ")).
            """)
    }

    /// The consent row's planted-tree negative control: with `VoccaContext` now a scanned
    /// module, a `FileManager` sighting in a **second** `VoccaContext` file — beyond the
    /// consent seam's one permitted adapter — is detected.
    ///
    /// The real check's own walk (`sightings(under:permitting:identifiersIn:)`) is run against
    /// a fabricated `VoccaContext` root holding the permitted path's shape and a planted leak,
    /// with the permit set the real scan uses for the module: only
    /// `Consent/PersistentConsentStore.swift`. The planted file is sighted and the permitted
    /// file is not: a row whose permit is narrower than its module must fail the module the
    /// moment a second file names the family.
    func testTheFileManagerScanSeesAPlantedIdentifierBeyondTheConsentSeamFile() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-filemanager-\(UUID().uuidString)")
        let contextRoot = scratch.appendingPathComponent("VoccaContext")
        let consentDirectory = contextRoot.appendingPathComponent("Consent")
        try FileManager.default.createDirectory(
            at: consentDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        try "let manager = FileManager.default\n".write(
            to: consentDirectory.appendingPathComponent("PersistentConsentStore.swift"),
            atomically: true, encoding: .utf8)
        try "let manager = FileManager.default\n".write(
            to: consentDirectory.appendingPathComponent("Leaky.swift"),
            atomically: true, encoding: .utf8)

        let sightings = try Self.sightings(
            under: contextRoot, permitting: ["Consent/PersistentConsentStore.swift"],
            identifiersIn: Self.fileManagerIdentifiers)

        XCTAssertEqual(
            Set(sightings.map(\.file)), ["Consent/Leaky.swift"],
            """
            The VoccaContext-rooted scan must see the second file naming FileManager and permit \
            only the consent seam's adapter: got \
            \(Set(sightings.map(\.file)).sorted().joined(separator: ", ")). A second \
            VoccaContext file that is not flagged is a consent-store decision that escaped CI \
            forever.
            """)
    }

    /// The conversation row's planted-tree negative control: with `VoccaConversation` now a scanned
    /// module, a `FileManager` sighting in a **second** `VoccaConversation` file — beyond the
    /// conversation seam's one permitted adapter — is detected.
    ///
    /// The real check's own walk (`sightings(under:permitting:identifiersIn:)`) is run against
    /// a fabricated `VoccaConversation` root holding the permitted path's shape and a planted
    /// leak, with the permit set the real scan uses for the module: only
    /// `ConversationHistoryStore.swift`. The planted file is sighted and the permitted file is
    /// not: a row whose permit is narrower than its module must fail the module the moment a
    /// second file names the family.
    func testTheFileManagerScanSeesAPlantedIdentifierBeyondTheConversationSeamFile() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-filemanager-\(UUID().uuidString)")
        let conversationRoot = scratch.appendingPathComponent("VoccaConversation")
        try FileManager.default.createDirectory(
            at: conversationRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        try "let manager = FileManager.default\n".write(
            to: conversationRoot.appendingPathComponent("ConversationHistoryStore.swift"),
            atomically: true, encoding: .utf8)
        try "let manager = FileManager.default\n".write(
            to: conversationRoot.appendingPathComponent("Leaky.swift"),
            atomically: true, encoding: .utf8)

        let sightings = try Self.sightings(
            under: conversationRoot, permitting: ["ConversationHistoryStore.swift"],
            identifiersIn: Self.fileManagerIdentifiers)

        XCTAssertEqual(
            Set(sightings.map(\.file)), ["Leaky.swift"],
            """
            The VoccaConversation-rooted scan must see the second file naming FileManager and \
            permit only the conversation seam's adapter: got \
            \(Set(sightings.map(\.file)).sorted().joined(separator: ", ")). A second \
            VoccaConversation file that is not flagged is a conversation-store decision that \
            escaped CI forever.
            """)
    }

    /// The FileManager family's negative control: planted source is caught.
    func testTheFileManagerLintDetectsAPlantedIdentifier() {
        XCTAssertEqual(
            Self.fileManagerIdentifiers(
                inSource: "let manager = FileManager.default"),
            ["FileManager"],
            "The default manager is the family's front door — the leak that matters most.")

        XCTAssertEqual(
            Self.fileManagerIdentifiers(
                inSource: "func create(_ manager: FileManager) throws {}"),
            ["FileManager"],
            "A signature phrased in the type needs the file system to read, exactly like an event type.")
    }

    /// Comments are stripped before the scan, and that is load-bearing rather than incidental:
    /// the one-file adapter's documentation has to be able to name the family it translates
    /// (`FileSystemJournalStore`'s does, at length, and should).
    func testTheFileManagerLintIgnoresIdentifiersInComments() {
        XCTAssertEqual(
            Self.fileManagerIdentifiers(
                inSource: """
                    /// The one file permitted to name FileManager, deliberately.
                    let store = FileSystemJournalStore()
                    """),
            [],
            "A doc comment naming the family must not trip the lint.")

        XCTAssertEqual(
            Self.fileManagerIdentifiers(
                inSource: """
                    /// The one file permitted to name FileManager.
                    let manager = FileManager.default
                    """),
            ["FileManager"],
            """
            ...but stripping comments must not make the lint blind to real code beside them. \
            Without this, the previous assertion could be satisfied by a scan that gives up on \
            any file containing a comment.
            """)
    }

    // MARK: - The UserDefaults family (first-run-permissions A3)

    /// Files allowed to name `UserDefaults`, relative to `Sources/`, keyed by seam.
    ///
    /// **One file per seam, and nothing else ever joins a seam's entry** — the H7 rule, stated
    /// for the UserDefaults family the onboarding completion flag needs. `CompletionFlagStore`
    /// is the adapter: the synchronous read the `main()` show decision requires and the
    /// write-on-TRY-IT-success flag, in raw `UserDefaults` terms, with every decision (the
    /// frozen key, the idempotent best-effort write) above it in the headless store tests. This
    /// was the first `UserDefaults`-naming file in the repository — no `UserDefaults` existed in
    /// `Sources/` before it (`prd.md` M4) — and the family ships with its row so the "one file
    /// per seam" claim is explicit and enforced from day one, the same reviewed amendment the
    /// pasteboard family began with (`plan_20260827.md` §2, step 3).
    ///
    /// `UserDefaultsSettingsStore` is the second seam, added by the `settings-store` aspect
    /// (`plan_20260828.md` phase 2) and shipping in the same commit as the file that needs it —
    /// the process the completion flag itself followed. It is a **separate seam rather than a
    /// second file in the completion seam**: the two answer different questions (has onboarding
    /// finished; what did the user choose in Settings), are read at different moments, and the
    /// one-file-per-seam rule is what stops "we already have a UserDefaults file" from becoming
    /// the argument for putting the next one there too. Its decisions — the on-disk spellings and
    /// the tolerant decode — live above it in `VoccaCore/PersistedSettings.swift`, which is why
    /// the file below it is thin enough for the rule to cost nothing.
    /// `systemShortcuts` is the third seam, added by the `shortcut-conflicts` aspect
    /// (`plan_20260830.md` §1) and shipping in the same commit as the file that needs it. It is a
    /// **separate seam rather than a third file in an existing one** for the reason the paragraph
    /// above already gives and this aspect makes concrete: it answers a different question — what
    /// has the *system* already claimed — reads a domain Vocca does not own
    /// (`com.apple.symbolichotkeys`, Apple's, undocumented), and is read at a different moment,
    /// while a chord is being recorded. Putting it in the settings seam because "we already have a
    /// UserDefaults file" is exactly the reasoning that comment forbids.
    ///
    /// It is also the first row whose file is in an **adapter module rather than `VoccaUI`**, and
    /// it has to be: `VoccaUI` may import only `VoccaCore` (`ModuleBoundaryTests`), so the reader
    /// cannot live beside the recorder that asks it. Its decisions live above it in
    /// `VoccaCore/SymbolicHotkeyDecoding.swift` and `VoccaHotkey/SystemShortcutProjection.swift`,
    /// which is why the file itself is thin enough for the rule to cost nothing.
    private static let filesPermittedToNameUserDefaultsIdentifiersBySeam: [String: Set<String>] = [
        "completion": ["VoccaUI/Onboarding/CompletionFlagStore.swift"],
        "settings": ["VoccaUI/Settings/UserDefaultsSettingsStore.swift"],
        "systemShortcuts": ["VoccaHotkey/SystemShortcutReader.swift"],
    ]

    /// The UserDefaults table flattened — every permitted file in every seam. The tree-wide scan
    /// is aimed at this set.
    private static var filesPermittedToNameUserDefaultsIdentifiers: Set<String> {
        Set(filesPermittedToNameUserDefaultsIdentifiersBySeam.values.flatMap { $0 })
    }

    /// The identifier prefixes that constitute the UserDefaults family: the one type, whole.
    /// There is nothing else to list, which is why the prefix rule costs nothing here — it is
    /// the same shape as the other families', applied to a family with one member.
    private static let userDefaultsIdentifierPrefixes = ["UserDefaults"]

    /// Every occurrence of a UserDefaults identifier in `source`, comments removed first.
    ///
    /// A pure function over a string, so it can be run against source that violates the rule —
    /// which is the only way to know it would catch one. See
    /// ``testTheUserDefaultsLintDetectsAPlantedIdentifier``.
    private static func userDefaultsIdentifiers(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        let pattern = "\\b(" + userDefaultsIdentifierPrefixes.joined(separator: "|")
            + ")[A-Za-z0-9_]*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range, in: code).map { String(code[$0]) }
        }
    }

    /// The tree-wide scan, aimed at the UserDefaults table: no `UserDefaults` identifier is
    /// named outside the family's one permitted file.
    ///
    /// The completion flag's whole point is that its decisions run headless over an injected
    /// suite; a second file naming the family is a decision that moved into the half CI cannot
    /// reach — the same shape as the pasteboard scan above, for the family
    /// `CompletionFlagStore` is the one file for.
    func testNoUserDefaultsIdentifierEscapesTheUserDefaultsSeamTable() throws {
        let root = try sourcesRoot()
        for seam in Self.filesPermittedToNameUserDefaultsIdentifiersBySeam.keys.sorted() {
            guard let files = Self.filesPermittedToNameUserDefaultsIdentifiersBySeam[seam] else {
                continue
            }
            for relativePath in files {
                let directory = root.appendingPathComponent(relativePath)
                    .deletingLastPathComponent()
                guard FileManager.default.fileExists(atPath: directory.path) else {
                    throw InjectionSeamTestError.seamDirectoryMissing(expectedAt: directory.path)
                }
            }
        }

        let sightings = try Self.sightings(
            under: root,
            permitting: Self.filesPermittedToNameUserDefaultsIdentifiers,
            identifiersIn: Self.userDefaultsIdentifiers)

        XCTAssertEqual(
            sightings, [],
            """
            A UserDefaults identifier is named outside its seam's permitted file: \
            \(sightings.map(\.description).joined(separator: "; ")). Every decision about the \
            persisted flag must live above the one-file adapter, where a headless suite can \
            drive it; a second naming file is a decision that escaped CI forever.
            """)
    }

    /// The "one file per seam" claim for the UserDefaults family, enforced rather than asserted
    /// in a comment — the sibling of ``testEachSeamPermitsExactlyOneFile``, for the family table.
    func testEachUserDefaultsSeamPermitsExactlyOneFile() {
        XCTAssertFalse(
            Self.filesPermittedToNameUserDefaultsIdentifiersBySeam.isEmpty,
            """
            The UserDefaults seam table must not be empty — an empty table passes "no file names \
            the family" vacuously, and a seam with no file is a seam whose adapter has moved \
            without the amendment noticing.
            """)
        for seam in Self.filesPermittedToNameUserDefaultsIdentifiersBySeam.keys.sorted() {
            XCTAssertEqual(
                Self.filesPermittedToNameUserDefaultsIdentifiersBySeam[seam]?.count, 1,
                """
                The UserDefaults family permits one file per seam. The \(seam) seam permits \
                \(Self.filesPermittedToNameUserDefaultsIdentifiersBySeam[seam]?.sorted().joined(separator: ", ") ?? "none"). \
                A second entry means a persistence decision has moved below the seam, where no CI \
                run can reach it.
                """)
        }
    }

    /// **Every permitted UserDefaults file actually names its family** — the two-sided pin, in
    /// the same shape as ``testEachPermittedFileActuallyNamesItsFamily``.
    ///
    /// Two independent claims, because either one failing alone still passes a one-sided check:
    /// "no other file names the family" passes if the permitted file *also* lost its
    /// implementation (the family used everywhere else — vacuous), and "the permitted file names
    /// the family" passes if several do (the seam has sprung a leak). The exact-set half walks
    /// the whole tree with `permitting: []`, so the set of sighting-bearing files must be
    /// exactly the table's union.
    func testEachPermittedUserDefaultsFileActuallyNamesItsFamily() throws {
        let root = try sourcesRoot()
        let permitted = Self.filesPermittedToNameUserDefaultsIdentifiers
        XCTAssertFalse(
            permitted.isEmpty,
            "the permitted set must not be empty — an empty set passes 'no file names it' vacuously")

        for relativePath in permitted.sorted() {
            let source = try String(
                contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
            XCTAssertFalse(
                Self.userDefaultsIdentifiers(inSource: source).isEmpty,
                """
                \(relativePath) is permitted to name UserDefaults, but names none. A permitted \
                file that does not name its family means the family moved somewhere else and the \
                lint cannot see it.
                """)
        }

        let allSightings = try Self.sightings(
            under: root, permitting: [], identifiersIn: Self.userDefaultsIdentifiers)
        XCTAssertEqual(
            Set(allSightings.map(\.file)), permitted,
            """
            exactly the permitted set may name UserDefaults: \
            \(permitted.sorted().joined(separator: ", ")), got \
            \(Set(allSightings.map(\.file)).sorted().joined(separator: ", ")). A file outside the \
            table with a sighting is a leak; a permitted file without one is a vacuous pin.
            """)
    }

    /// The UserDefaults family's planted-tree negative control: the scan reaches a
    /// `UserDefaults` identifier planted inside a fabricated root, and stops at it.
    ///
    /// The real check's own walk (`sightings(under:permitting:identifiersIn:)`) is run against
    /// a planted tree — the `InjectionBoundaryPins.swift:364-405` shape — rooted at a fabricated
    /// `Sources` beside a control file outside it. The planted file is sighted and the outside
    /// file is not: that is what proves the tree-wide root actually reaches the tree it claims
    /// to guard, instead of scanning nothing or wandering beyond it.
    func testTheUserDefaultsScanSeesAPlantedIdentifierAtTheSourcesRoot() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-userdefaults-\(UUID().uuidString)")
        let sourcesRoot = scratch.appendingPathComponent("Sources")
        let outsideRoot = scratch.appendingPathComponent("Outside")
        try FileManager.default.createDirectory(at: sourcesRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        try "let defaults = UserDefaults.standard\n".write(
            to: sourcesRoot.appendingPathComponent("Planted.swift"), atomically: true,
            encoding: .utf8)
        try "let defaults = UserDefaults.standard\n".write(
            to: outsideRoot.appendingPathComponent("Control.swift"), atomically: true,
            encoding: .utf8)

        let sightings = try Self.sightings(
            under: sourcesRoot, permitting: [], identifiersIn: Self.userDefaultsIdentifiers)

        XCTAssertEqual(
            Set(sightings.map(\.file)), ["Planted.swift"],
            """
            The Sources-rooted scan must see the planted identifier and stop at the root: got \
            \(Set(sightings.map(\.file)).sorted().joined(separator: ", ")). A file outside the \
            root that is flagged proves the scan wanders; a planted file that is not flagged \
            proves the scan does not reach the tree it claims to guard.
            """)
        XCTAssertTrue(
            sightings.allSatisfy { $0.identifier == "UserDefaults" },
            """
            The sighted identifier must be the planted family member: got \
            \(Set(sightings.map(\.identifier)).sorted().joined(separator: ", ")).
            """)
    }

    /// The UserDefaults family's negative control: planted source is caught.
    func testTheUserDefaultsLintDetectsAPlantedIdentifier() {
        XCTAssertEqual(
            Self.userDefaultsIdentifiers(
                inSource: "let defaults = UserDefaults.standard"),
            ["UserDefaults"],
            "The standard defaults is the family's front door — the leak that matters most.")

        XCTAssertEqual(
            Self.userDefaultsIdentifiers(
                inSource: "func read(_ defaults: UserDefaults) -> Bool { false }"),
            ["UserDefaults"],
            "A signature phrased in the type needs the defaults system to read, exactly like an event type.")
    }

    /// Comments are stripped before the scan, and that is load-bearing rather than incidental:
    /// the one-file adapter's documentation has to be able to name the family it translates
    /// (`CompletionFlagStore`'s does, at length, and should).
    func testTheUserDefaultsLintIgnoresIdentifiersInComments() {
        XCTAssertEqual(
            Self.userDefaultsIdentifiers(
                inSource: """
                    /// The one file permitted to name UserDefaults, deliberately.
                    let store = CompletionFlagStore()
                    """),
            [],
            "A doc comment naming the family must not trip the lint.")

        XCTAssertEqual(
            Self.userDefaultsIdentifiers(
                inSource: """
                    /// The one file permitted to name UserDefaults.
                    let defaults = UserDefaults.standard
                    """),
            ["UserDefaults"],
            """
            ...but stripping comments must not make the lint blind to real code beside them. \
            Without this, the previous assertion could be satisfied by a scan that gives up on \
            any file containing a comment.
            """)
    }

    // MARK: - The Calendar family (usage-wiring Phase 2)

    /// Files allowed to name `Calendar`, `TimeZone` or `DateComponents`, relative to `Sources/`,
    /// keyed by seam.
    ///
    /// **One file per seam, and nothing else ever joins a seam's entry** — the H7 rule, stated
    /// for the calendar family the usage ledger's day resolution needs.
    /// `SystemCalendarDayProvider` is the adapter: a wall-clock instant in, a `CalendarDay` out,
    /// with both of the decisions that resolution carries — the day is *local* rather than UTC,
    /// and the calendar is fixed Gregorian rather than the user's locale's — visible in one
    /// twelve-line function that ``CalendarDayProviderTests`` drives from a table of hardcoded
    /// epoch seconds. This was the first `Calendar`-naming file in the repository (`Calendar`,
    /// `TimeZone` and `DateComponents` appeared only in `VoccaCore`'s doc comments before it,
    /// explaining their own absence), and the family ships with its row so the "one file per
    /// seam" claim is explicit and enforced from day one — the reviewed amendment the pasteboard
    /// and `UserDefaults` families both began with.
    ///
    /// The rule earns its place here rather than being ceremony: a second file resolving a day
    /// is how "which day did this dictation happen on" quietly becomes two answers — one for the
    /// fold and one for the tab — and a disagreement between them is a wrong number in a report,
    /// not a crash anything would notice.
    private static let filesPermittedToNameCalendarIdentifiersBySeam: [String: Set<String>] = [
        "usageDay": ["VoccaUsage/SystemCalendarDayProvider.swift"]
    ]

    /// The Calendar table flattened — every permitted file in every seam. The tree-wide scan is
    /// aimed at this set.
    private static var filesPermittedToNameCalendarIdentifiers: Set<String> {
        Set(filesPermittedToNameCalendarIdentifiersBySeam.values.flatMap { $0 })
    }

    /// The identifier prefixes that constitute the calendar family: the zone type and the
    /// components type, each whole, in the shape every other family's table uses.
    private static let calendarIdentifierPrefixes = ["TimeZone", "DateComponents"]

    /// The calendar family's **exact** names — `Calendar` and nothing that merely starts with it.
    ///
    /// This is the one family where the prefix rule the others use would be actively wrong. The
    /// tree owns `CalendarDay`, a pure `VoccaCore` value type with its own integer arithmetic and
    /// no Foundation anywhere near it, named in five files by design; a prefix rule would flag
    /// every one of them, and the only way to make the lint pass again would be to weaken it. So
    /// `Calendar` is matched whole — `Calendar.current` and `Calendar(identifier:)` are sightings,
    /// `CalendarDay` is not — and ``testTheCalendarLintDoesNotFlagTheTreesOwnCalendarDay`` pins
    /// exactly that distinction, because it is the one a future edit is most likely to lose.
    private static let calendarExactIdentifiers = ["Calendar"]

    /// `Date` is deliberately not in this family, and the omission is a finding rather than an
    /// oversight.
    ///
    /// A tree-wide `Date` claim is impossible: `Date` is already named in
    /// `VoccaBootstrap/AppBootstrap.swift` and in four `VoccaNetworkProbe` drives (run-loop
    /// deadlines), so the family would ship red or ship with five exemptions, which is a table
    /// that permits everything. A per-module `Date` claim — the `FileManager` family's shape —
    /// would be enforceable but would guard nothing this seam cares about: `Date` is the
    /// *instant*, and an instant carries no decision. The decisions the seam exists to confine
    /// are which zone and which calendar the instant is read through, and those are spelled
    /// `TimeZone` and `Calendar`. This constant exists to say so where the next person will look.
    private static let identifiersDeliberatelyOutsideTheCalendarFamily = ["Date"]

    /// Every occurrence of a calendar identifier in `source`, comments removed first.
    ///
    /// A pure function over a string, so it can be run against source that violates the rule —
    /// which is the only way to know it would catch one. See
    /// ``testTheCalendarLintDetectsAPlantedIdentifier``.
    private static func calendarIdentifiers(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        let whole = "\\b(" + calendarExactIdentifiers.joined(separator: "|") + ")\\b"
        let prefixed = "\\b(" + calendarIdentifierPrefixes.joined(separator: "|")
            + ")[A-Za-z0-9_]*"
        guard let regex = try? NSRegularExpression(pattern: whole + "|" + prefixed) else {
            return []
        }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range, in: code).map { String(code[$0]) }
        }
    }

    /// The tree-wide scan, aimed at the Calendar table: no calendar identifier is named outside
    /// the family's one permitted file.
    ///
    /// The day provider's whole point is that its two decisions run headless over hardcoded
    /// instants and named zones; a second file naming the family is a decision that escaped CI
    /// forever — the same shape as the `UserDefaults` scan above, for the family
    /// `SystemCalendarDayProvider` is the one file for.
    func testNoCalendarIdentifierEscapesTheCalendarSeamTable() throws {
        let root = try sourcesRoot()
        for seam in Self.filesPermittedToNameCalendarIdentifiersBySeam.keys.sorted() {
            guard let files = Self.filesPermittedToNameCalendarIdentifiersBySeam[seam] else {
                continue
            }
            for relativePath in files {
                let directory = root.appendingPathComponent(relativePath)
                    .deletingLastPathComponent()
                guard FileManager.default.fileExists(atPath: directory.path) else {
                    throw InjectionSeamTestError.seamDirectoryMissing(expectedAt: directory.path)
                }
            }
        }

        let sightings = try Self.sightings(
            under: root,
            permitting: Self.filesPermittedToNameCalendarIdentifiers,
            identifiersIn: Self.calendarIdentifiers)

        XCTAssertEqual(
            sightings, [],
            """
            A calendar identifier is named outside its seam's permitted file: \
            \(sightings.map(\.description).joined(separator: "; ")). Which zone and which \
            calendar a wall-clock instant is read through are the usage ledger's two day \
            decisions; a second naming file is a second answer to "what day is it", and two \
            answers disagreeing is a wrong number in a report rather than a crash.
            """)
    }

    /// The "one file per seam" claim for the calendar family, enforced rather than asserted in a
    /// comment — the sibling of ``testEachSeamPermitsExactlyOneFile``, for the family table.
    func testEachCalendarSeamPermitsExactlyOneFile() {
        XCTAssertFalse(
            Self.filesPermittedToNameCalendarIdentifiersBySeam.isEmpty,
            """
            The calendar seam table must not be empty — an empty table passes "no file names the \
            family" vacuously, and a seam with no file is a seam whose adapter has moved without \
            the amendment noticing.
            """)
        for seam in Self.filesPermittedToNameCalendarIdentifiersBySeam.keys.sorted() {
            XCTAssertEqual(
                Self.filesPermittedToNameCalendarIdentifiersBySeam[seam]?.count, 1,
                """
                The calendar family permits one file per seam. The \(seam) seam permits \
                \(Self.filesPermittedToNameCalendarIdentifiersBySeam[seam]?.sorted().joined(separator: ", ") ?? "none"). \
                A second entry means a day-resolution decision has moved below the seam, where no \
                CI run can reach it.
                """)
        }
    }

    /// **Every permitted calendar file actually names its family** — the two-sided pin, in the
    /// same shape as ``testEachPermittedFileActuallyNamesItsFamily``.
    ///
    /// Two independent claims, because either one failing alone still passes a one-sided check:
    /// "no other file names the family" passes if the permitted file *also* lost its
    /// implementation (vacuous), and "the permitted file names the family" passes if several do
    /// (the seam has sprung a leak). The exact-set half walks the whole tree with
    /// `permitting: []`, so the set of sighting-bearing files must be exactly the table's union.
    func testEachPermittedCalendarFileActuallyNamesItsFamily() throws {
        let root = try sourcesRoot()
        let permitted = Self.filesPermittedToNameCalendarIdentifiers
        XCTAssertFalse(
            permitted.isEmpty,
            "the permitted set must not be empty — an empty set passes 'no file names it' vacuously")

        for relativePath in permitted.sorted() {
            let source = try String(
                contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
            XCTAssertFalse(
                Self.calendarIdentifiers(inSource: source).isEmpty,
                """
                \(relativePath) is permitted to name the calendar family, but names none. A \
                permitted file that does not name its family means the family moved somewhere \
                else and the lint cannot see it.
                """)
        }

        let allSightings = try Self.sightings(
            under: root, permitting: [], identifiersIn: Self.calendarIdentifiers)
        XCTAssertEqual(
            Set(allSightings.map(\.file)), permitted,
            """
            exactly the permitted set may name the calendar family: \
            \(permitted.sorted().joined(separator: ", ")), got \
            \(Set(allSightings.map(\.file)).sorted().joined(separator: ", ")). A file outside the \
            table with a sighting is a leak; a permitted file without one is a vacuous pin.
            """)
    }

    /// The calendar family's planted-tree negative control: the scan reaches a `Calendar`
    /// identifier planted inside a fabricated root, and stops at it.
    func testTheCalendarScanSeesAPlantedIdentifierAtTheSourcesRoot() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-calendar-\(UUID().uuidString)")
        let sourcesRoot = scratch.appendingPathComponent("Sources")
        let outsideRoot = scratch.appendingPathComponent("Outside")
        try FileManager.default.createDirectory(at: sourcesRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        try "let today = Calendar.current.startOfDay(for: instant)\n".write(
            to: sourcesRoot.appendingPathComponent("Planted.swift"), atomically: true,
            encoding: .utf8)
        try "let today = Calendar.current.startOfDay(for: instant)\n".write(
            to: outsideRoot.appendingPathComponent("Control.swift"), atomically: true,
            encoding: .utf8)

        let sightings = try Self.sightings(
            under: sourcesRoot, permitting: [], identifiersIn: Self.calendarIdentifiers)

        XCTAssertEqual(
            Set(sightings.map(\.file)), ["Planted.swift"],
            """
            The Sources-rooted scan must see the planted identifier and stop at the root: got \
            \(Set(sightings.map(\.file)).sorted().joined(separator: ", ")). A file outside the \
            root that is flagged proves the scan wanders; a planted file that is not flagged \
            proves the scan does not reach the tree it claims to guard.
            """)
        XCTAssertTrue(
            sightings.allSatisfy { $0.identifier == "Calendar" },
            """
            The sighted identifier must be the planted family member: got \
            \(Set(sightings.map(\.identifier)).sorted().joined(separator: ", ")).
            """)
    }

    /// The calendar family's negative control: planted source is caught, across all three names.
    func testTheCalendarLintDetectsAPlantedIdentifier() {
        XCTAssertEqual(
            Self.calendarIdentifiers(inSource: "let calendar = Calendar.current"),
            ["Calendar"],
            "the current calendar is the family's front door — the leak that matters most.")

        XCTAssertEqual(
            Self.calendarIdentifiers(inSource: "let zone = TimeZone.autoupdatingCurrent"),
            ["TimeZone"],
            "the zone is half of the day decision; a second file reading it is a second answer.")

        XCTAssertEqual(
            Self.calendarIdentifiers(
                inSource: "func day(_ parts: DateComponents) -> Int { parts.day ?? 0 }"),
            ["DateComponents"],
            "a signature phrased in the components type needs the calendar to produce one.")

        XCTAssertEqual(
            Self.calendarIdentifiers(
                inSource: """
                    var calendar = Calendar(identifier: .gregorian)
                    calendar.timeZone = TimeZone(identifier: "UTC")!
                    """),
            ["Calendar", "TimeZone"],
            "every sighting is reported, in source order — a leak is rarely one line.")
    }

    /// **`CalendarDay` is not a sighting**, and this is the assertion the family is most likely
    /// to lose.
    ///
    /// ``CalendarDay`` is `VoccaCore`'s own pure value type — no Foundation, no clock, integer
    /// arithmetic it wrote itself — and it is named in five shipping files by design. The other
    /// families match by prefix; if this one ever does, every one of those files becomes a
    /// violation and the only way to get the suite green again is to weaken the lint. Matching
    /// `Calendar` whole is what keeps the rule enforceable, so the distinction is pinned in both
    /// directions rather than left to the regex being read carefully.
    func testTheCalendarLintDoesNotFlagTheTreesOwnCalendarDay() {
        XCTAssertEqual(
            Self.calendarIdentifiers(
                inSource: """
                    let day = CalendarDay(year: 2026, month: 9, day: 7)
                    let days = CalendarDayProvider.self
                    """),
            [],
            """
            CalendarDay is the tree's own pure type, named in five files by design. A prefix rule \
            would flag all of them and force the lint to be weakened to get green again.
            """)

        XCTAssertEqual(
            Self.calendarIdentifiers(
                inSource: """
                    let day = CalendarDay(year: 2026, month: 9, day: 7)
                    let calendar = Calendar(identifier: .gregorian)
                    """),
            ["Calendar"],
            """
            ...but the whole-word rule must still see the real thing beside it. Without this, the \
            assertion above could be satisfied by a lint that gave up on any line mentioning a day.
            """)

        for identifier in Self.identifiersDeliberatelyOutsideTheCalendarFamily {
            XCTAssertEqual(
                Self.calendarIdentifiers(inSource: "let instant = \(identifier)()"),
                [],
                """
                \(identifier) is outside this family on purpose — see \
                identifiersDeliberatelyOutsideTheCalendarFamily for why. If it is ever added, it \
                is added with the exemptions its existing call sites need, not silently.
                """)
        }
    }

    /// Comments are stripped before the scan, and that is load-bearing rather than incidental:
    /// the one-file adapter's documentation has to be able to name the family it translates, and
    /// `CalendarDay`'s own doc comment explains at length why it has no `Calendar`, no
    /// `TimeZone` and no `DateComponents` — a file that would otherwise be a permanent violation.
    func testTheCalendarLintIgnoresIdentifiersInComments() {
        XCTAssertEqual(
            Self.calendarIdentifiers(
                inSource: """
                    /// There is no Calendar, no DateComponents and no TimeZone to borrow this
                    /// arithmetic from.
                    let day = CalendarDay(year: 2026, month: 9, day: 7)
                    """),
            [],
            "VoccaCore's own explanation of why it has no calendar must not trip the lint.")

        XCTAssertEqual(
            Self.calendarIdentifiers(
                inSource: """
                    /// The one file permitted to name Calendar.
                    let calendar = Calendar(identifier: .gregorian)
                    """),
            ["Calendar"],
            """
            ...but stripping comments must not make the lint blind to real code beside them. \
            Without this, the previous assertion could be satisfied by a scan that gives up on \
            any file containing a comment.
            """)
    }

    // MARK: - The NSWorkspace family (resolver-fallback S1)

    /// Files allowed to name `NSWorkspace`, relative to **the seam's own module root**, keyed by
    /// seam.
    ///
    /// **One file per seam, and nothing else ever joins a seam's entry** — the H7 rule, stated
    /// for the frontmost-app family the Chromium fallback needs. `SystemFrontmostApp` is the
    /// seam's adapter: `NSWorkspace.shared.frontmostApplication` → the bundle identifier and
    /// activation policy, translated into plain data, with every decision (the `.regular` gate,
    /// the seeded no-field set, the M6 read-count discipline) above it in ``TargetResolution``
    /// over the injected ``FrontmostAppReading`` seam (`plan_20260912.md` §2, T2).
    ///
    /// **The family is scoped per module, and that is the FileManager family's correction,
    /// applied to a second family.** `NSWorkspace` is already named in `VoccaUI`
    /// (`WidgetView.swift`, `AppRelaunch.swift`, `SystemSettingsPane.swift`) and `VoccaBootstrap`
    /// (`AppBootstrap.swift`), so a tree-wide "exactly one file names `NSWorkspace`" claim is
    /// impossible. The claim this family enforces is the one that matters: within `VoccaInject`
    /// — the module that owns the seam — exactly the seam's one file names the family, and the
    /// seam's logic names none of it. The scan root is the module
    /// (``workspaceSeamModuleRoots``), the table is keyed on module-relative paths.
    ///
    /// The prefix is exactly `NSWorkspace`, and that is a deliberate scope: `AXSource`'s
    /// focused-app read names `NSRunningApplication` (`AXSource.swift:174`), which predates the
    /// family and stays — a broader AppKit prefix would flag it, and the family exists to
    /// confine the frontmost-app fact, not the whole of AppKit.
    private static let filesPermittedToNameWorkspaceIdentifiersBySeam: [String: Set<String>] = [
        "frontmost": ["Accessibility/SystemFrontmostApp.swift"],
    ]

    /// The module root the NSWorkspace seam scans, keyed by the same seam names as
    /// ``filesPermittedToNameWorkspaceIdentifiersBySeam``. The table's paths are
    /// module-relative, so each row needs its own root — the frontmost row scans
    /// `VoccaInject`, and stops at it.
    private static let workspaceSeamModuleRoots: [String: String] = [
        "frontmost": "VoccaInject",
    ]

    /// The NSWorkspace table flattened — every permitted file in every seam. The module-wide
    /// scan is aimed at this set.
    private static var filesPermittedToNameWorkspaceIdentifiers: Set<String> {
        Set(filesPermittedToNameWorkspaceIdentifiersBySeam.values.flatMap { $0 })
    }

    /// The identifier prefixes that constitute the NSWorkspace family: the one type, whole.
    /// There is nothing else to list, which is why the prefix rule costs nothing here — it is
    /// the same shape as the other families', applied to a family with one member.
    private static let workspaceIdentifierPrefixes = ["NSWorkspace"]

    /// Every occurrence of a NSWorkspace identifier in `source`, comments removed first.
    ///
    /// A pure function over a string, so it can be run against source that violates the rule —
    /// which is the only way to know it would catch one. See
    /// ``testTheWorkspaceScanSeesAPlantedIdentifierInAnotherVoccaInjectFile``.
    private static func workspaceIdentifiers(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        let pattern = "\\b(" + workspaceIdentifierPrefixes.joined(separator: "|")
            + ")[A-Za-z0-9_]*"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range, in: code).map { String(code[$0]) }
        }
    }

    /// The module scan, aimed at the NSWorkspace table: within `VoccaInject`, no `NSWorkspace`
    /// identifier is named outside the seam's permitted file.
    ///
    /// The frontmost adapter's whole point is that its decisions run headless over the injected
    /// ``FrontmostAppReading`` seam; a second file naming the family in the same module is a
    /// decision that moved into the half CI cannot reach — the same shape as the FileManager
    /// scan above, for the family `SystemFrontmostApp` is the one file for.
    func testNoWorkspaceIdentifierEscapesTheWorkspaceSeamTable() throws {
        let sources = try sourcesRoot()
        for seam in Self.filesPermittedToNameWorkspaceIdentifiersBySeam.keys.sorted() {
            guard
                let files = Self.filesPermittedToNameWorkspaceIdentifiersBySeam[seam],
                let module = Self.workspaceSeamModuleRoots[seam]
            else {
                continue
            }
            let root = sources.appendingPathComponent(module)
            for relativePath in files {
                let directory = root.appendingPathComponent(relativePath)
                    .deletingLastPathComponent()
                guard FileManager.default.fileExists(atPath: directory.path) else {
                    throw InjectionSeamTestError.seamDirectoryMissing(expectedAt: directory.path)
                }
            }

            let sightings = try Self.sightings(
                under: root,
                permitting: files,
                identifiersIn: Self.workspaceIdentifiers)

            XCTAssertEqual(
                sightings, [],
                """
                NSWorkspace is named outside \(module)'s permitted NSWorkspace file: \
                \(sightings.map(\.description).joined(separator: "; ")). Every decision about \
                the frontmost application must live above the one-file adapter, where a headless \
                suite can drive it; a file naming the family in \(module) beyond the seam table \
                is a decision that escaped CI forever.
                """)
        }
    }

    /// The "one file per seam" claim for the NSWorkspace family, enforced rather than asserted
    /// in a comment — the sibling of ``testEachSeamPermitsExactlyOneFile``, for the family
    /// table.
    ///
    /// The keys-equal assertion is the FileManager family's review'd form of the same claim: the
    /// module-root table and the seam table must name exactly the same seams, or a seam whose
    /// adapter moved without its root following would scan the wrong module.
    func testEachWorkspaceSeamPermitsExactlyOneFile() {
        XCTAssertFalse(
            Self.filesPermittedToNameWorkspaceIdentifiersBySeam.isEmpty,
            """
            The NSWorkspace seam table must not be empty — an empty table passes "no file names \
            the family" vacuously, and a seam with no file is a seam whose adapter has moved \
            without the amendment noticing.
            """)
        XCTAssertEqual(
            Set(Self.workspaceSeamModuleRoots.keys),
            Set(Self.filesPermittedToNameWorkspaceIdentifiersBySeam.keys),
            """
            The module-root table and the NSWorkspace seam table must name exactly the same \
            seams: root-only seams and seam-only roots are both a table the other half never \
            enforces.
            """)
        for seam in Self.filesPermittedToNameWorkspaceIdentifiersBySeam.keys.sorted() {
            XCTAssertEqual(
                Self.filesPermittedToNameWorkspaceIdentifiersBySeam[seam]?.count, 1,
                """
                The NSWorkspace family permits one file per seam. The \(seam) seam permits \
                \(Self.filesPermittedToNameWorkspaceIdentifiersBySeam[seam]?.sorted().joined(separator: ", ") ?? "none"). \
                A second entry means a frontmost-app decision has moved below the seam, where no \
                CI run can reach it.
                """)
        }
    }

    /// **Every permitted NSWorkspace file actually names its family** — the two-sided pin, in
    /// the same shape as ``testEachPermittedFileActuallyNamesItsFamily``.
    ///
    /// Two independent claims, because either one failing alone still passes a one-sided check:
    /// "no other file names the family" passes if the permitted file *also* lost its
    /// implementation (vacuous), and "the permitted file names the family" passes if several do
    /// (the seam has sprung a leak). The exact-set half walks the seam's module with
    /// `permitting: []`, so the set of sighting-bearing files must be exactly the table's
    /// union.
    func testEachPermittedWorkspaceFileActuallyNamesItsFamily() throws {
        let sources = try sourcesRoot()
        let permitted = Self.filesPermittedToNameWorkspaceIdentifiers
        XCTAssertFalse(
            permitted.isEmpty,
            "the permitted set must not be empty — an empty set passes 'no file names it' vacuously")

        for seam in Self.filesPermittedToNameWorkspaceIdentifiersBySeam.keys.sorted() {
            guard
                let files = Self.filesPermittedToNameWorkspaceIdentifiersBySeam[seam],
                let module = Self.workspaceSeamModuleRoots[seam]
            else {
                continue
            }
            let root = sources.appendingPathComponent(module)
            for relativePath in files.sorted() {
                let source = try String(
                    contentsOf: root.appendingPathComponent(relativePath), encoding: .utf8)
                XCTAssertFalse(
                    Self.workspaceIdentifiers(inSource: source).isEmpty,
                    """
                    \(relativePath) is permitted to name NSWorkspace, but names none. A \
                    permitted file that does not name its family means the family moved \
                    somewhere else and the lint cannot see it.
                    """)
            }
        }

        var allSightings: [EventTypeSighting] = []
        for seam in Self.filesPermittedToNameWorkspaceIdentifiersBySeam.keys.sorted() {
            guard let module = Self.workspaceSeamModuleRoots[seam] else { continue }
            allSightings += try Self.sightings(
                under: sources.appendingPathComponent(module),
                permitting: [],
                identifiersIn: Self.workspaceIdentifiers)
        }
        XCTAssertEqual(
            Set(allSightings.map(\.file)), permitted,
            """
            exactly the permitted set may name NSWorkspace within the NSWorkspace seam's module: \
            \(permitted.sorted().joined(separator: ", ")), got \
            \(Set(allSightings.map(\.file)).sorted().joined(separator: ", ")). A file outside \
            the table with a sighting is a leak; a permitted file without one is a vacuous pin.
            """)
    }

    /// The NSWorkspace family's planted-tree negative control: the scan catches an
    /// `NSWorkspace.shared` use planted in a **copy of a real `VoccaInject` file**.
    ///
    /// The real check's own walk (`sightings(under:permitting:identifiersIn:)`) is run against a
    /// fabricated `VoccaInject` root holding the shipped `TargetResolution.swift` — the
    /// decision file that must never name the family — with a planted `NSWorkspace.shared` use
    /// appended. The planted file is sighted: that is what proves the module-rooted scan would
    /// catch the leak the row exists to prevent, even inside a realistic, comment-heavy file the
    /// scanner has to strip before it can see the violation.
    func testTheWorkspaceScanSeesAPlantedIdentifierInAnotherVoccaInjectFile() throws {
        let scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-workspace-\(UUID().uuidString)")
        let injectRoot = scratch.appendingPathComponent("VoccaInject")
        try FileManager.default.createDirectory(
            at: injectRoot.appendingPathComponent("Accessibility"),
            withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: scratch) }

        let shipped = try sourcesRoot().appendingPathComponent(
            "VoccaInject/Accessibility/TargetResolution.swift")
        var planted = try String(contentsOf: shipped, encoding: .utf8)
        planted += "\nfunc plantedLeak() async { _ = NSWorkspace.shared.frontmostApplication }\n"
        try planted.write(
            to: injectRoot.appendingPathComponent("Accessibility/TargetResolution.swift"),
            atomically: true,
            encoding: .utf8)

        let sightings = try Self.sightings(
            under: injectRoot, permitting: [], identifiersIn: Self.workspaceIdentifiers)

        XCTAssertEqual(
            Set(sightings.map(\.file)), ["Accessibility/TargetResolution.swift"],
            """
            The VoccaInject-rooted scan must see the planted NSWorkspace use inside a copy of \
            the shipped resolver file: got \
            \(Set(sightings.map(\.file)).sorted().joined(separator: ", ")). A scan that misses \
            it permits the frontmost-app read to escape the seam's one file.
            """)
        XCTAssertEqual(
            sightings.map(\.identifier), ["NSWorkspace"],
            """
            The sighted identifier must be the planted family member: got \
            \(Set(sightings.map(\.identifier)).sorted().joined(separator: ", ")).
            """)
    }

    /// Comments are stripped before the scan, and that is load-bearing rather than incidental:
    /// the one-file adapter's documentation has to be able to name the family it translates
    /// (`SystemFrontmostApp`'s does, at length, and should).
    func testTheWorkspaceLintIgnoresIdentifiersInComments() {
        XCTAssertEqual(
            Self.workspaceIdentifiers(
                inSource: """
                    /// The only file in VoccaInject permitted to name NSWorkspace.
                    let app = SystemFrontmostApp()
                    """),
            [],
            "A doc comment naming the family must not trip the lint.")

        XCTAssertEqual(
            Self.workspaceIdentifiers(
                inSource: """
                    /// The only file permitted to name NSWorkspace.
                    let app = NSWorkspace.shared.frontmostApplication
                    """),
            ["NSWorkspace"],
            """
            ...but stripping comments must not make the lint blind to real code beside them. \
            Without this, the previous assertion could be satisfied by a scan that gives up on \
            any file containing a comment.
            """)
    }

    // MARK: - Laundering routes, re-aimed at the table

    /// Every `typealias` declared in any file that is permitted to name event types.
    ///
    /// The reason this is a rule at all: the lint matches identifier *text*, so once a seam's
    /// adapter file is on the permitted list, `public typealias TapHandle = CFMachPort` declared
    /// **there** and used anywhere else in `Sources/` is invisible to it. Review verified that —
    /// `eventTypeIdentifiers(inSource: "func arm(_ h: TapHandle) -> RawKeyEvent? { nil }")` returns
    /// nothing. The permitted file is the one place a rename like that would be both legal and
    /// useless to detect afterwards, so the permission to name the types comes with a prohibition on
    /// re-exporting them under another name.
    ///
    /// No permitted file declares an alias today, so the real-tree run is a clean pass rather than a
    /// demonstration — which is why it has a positive control below as well.
    private static func typealiasNames(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        guard
            let regex = try? NSRegularExpression(
                pattern: "\\btypealias\\s+([A-Za-z_][A-Za-z0-9_]*)")
        else { return [] }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range(at: 1), in: code).map { String(code[$0]) }
        }
    }

    func testAPermittedFileMayNotReExportAnEventTypeUnderAnotherName() throws {
        let root = try sourcesRoot()
        for relativePath in Self.filesPermittedToNameEventTypes.sorted() {
            let file = root.appendingPathComponent(relativePath)
            let aliases = Self.typealiasNames(
                inSource: try String(contentsOf: file, encoding: .utf8))
            XCTAssertEqual(
                aliases, [],
                """
                \(relativePath) is permitted to name CoreGraphics event types, so a typealias \
                declared there launders one past this lint everywhere else in Sources/. Found: \
                \(aliases.joined(separator: ", ")). Express the seam in VoccaCore types instead.
                """)
        }
    }

    /// Every re-export of something that is not ours.
    ///
    /// **This is a rule and not a list of frameworks, and the difference was earned twice.**
    ///
    /// The first version of this check held five names that say what they are — CoreGraphics,
    /// CoreFoundation, ApplicationServices, Carbon, IOKit. Review broke it: `@_exported import
    /// AppKit` planted in the real tree left the suite green at 182/0, because AppKit re-exports
    /// CoreGraphics and is the import a macOS app is overwhelmingly more likely to write. The
    /// proposed fix was five more names. Probing the SDK before adopting them showed the list
    /// approach is worse than it looks in *both* directions — measured with
    /// `swiftc -swift-version 6 -target arm64-apple-macos15 -typecheck` over `import <F>` plus each
    /// forbidden type, 2026-08-05:
    ///
    /// | Re-exporting this | brings in |
    /// |---|---|
    /// | CoreGraphics, ApplicationServices, Carbon, AppKit, Cocoa, Quartz, QuartzCore, **SwiftUI** | the whole family — `CGEventFlags`, `CGKeyCode`, `CFMachPort`, `CFRunLoopSource` |
    /// | CoreFoundation, **Foundation**, IOKit, CoreServices | the tap-handle half — `CFMachPort`, `CFRunLoopSource`, but no `CGEvent*` |
    /// | Combine, Darwin | nothing |
    ///
    /// So the proposed list would have added `CoreServices`, which carries no `CGEvent` type at all,
    /// while still missing **SwiftUI** — the one import `VoccaUI` certainly will have — and
    /// **Foundation**, which carries `CFMachPort`, the tap handle itself. A list of frameworks is an
    /// exclusion list that needs maintaining, and it had already gone stale twice before anyone
    /// wrote a second module.
    ///
    /// The general rule costs nothing, because **it fires only on `@_exported`**. Every module here
    /// may `import AppKit`, `import SwiftUI` and `import Foundation` as freely as it likes; what it
    /// may not do is hand them on to its own importers. Nothing in `Sources/` re-exports anything
    /// today, and there is no reason it ever should.
    ///
    /// Separated into a named function rather than inlined for a second measured reason: the
    /// real-tree check walks a clean tree, so a predicate answering "never a violation" left it
    /// passing. That mutation survived until this and ``coreGraphicsTypesExtended(inSource:)`` were
    /// pulled out to where a positive control can run them against source that violates the rule.
    private static func forbiddenReExports(inSource source: String) -> [String] {
        reExportedModules(inSource: source).filter { !isVoccaModule($0) }
    }

    /// A **re-exported** import makes the imported module's whole API visible to everything that
    /// imports the re-exporting module — with no import line in any of those files for a lint to
    /// see.
    ///
    /// `SwiftSourceScanner` already surfaces this (``SwiftSourceScanner/ImportStatement/isReExported``)
    /// because `CoreBoundaryTests` needed it; H7 needs it for a different reason. The identifier scan
    /// is blind to it in the direction that matters here: `@_exported import CoreGraphics` contains no
    /// forbidden identifier at all, because the *module* is not called `CGEvent`.
    private static func reExportedModules(inSource source: String) -> [String] {
        SwiftSourceScanner.importStatements(inSource: source).filter(\.isReExported).map(\.module)
    }

    /// Whether a module is one of this package's own.
    ///
    /// The only re-exports permitted anywhere in `Sources/`. Re-exporting a *Vocca* module is a
    /// module-boundary question — `CoreBoundaryTests` and `ModuleBoundaryTests` already own it, and
    /// `SwiftSourceScanner` surfaces `isReExported` for exactly that reason — and it cannot carry a
    /// CoreGraphics type in, because no Vocca module may name one.
    private static func isVoccaModule(_ module: String) -> Bool {
        module.hasPrefix("Vocca") || module.hasPrefix("CVocca")
    }

    func testNoFileInSourcesReExportsAModuleThatIsNotOurs() throws {
        let root = try sourcesRoot()
        let files = SwiftSourceScanner.swiftFiles(under: root)
        guard !files.isEmpty else {
            throw InjectionSeamTestError.noSwiftFilesScanned(under: root.path)
        }

        var offenders: [String] = []
        for file in files {
            let relativePath = file.path.replacingOccurrences(of: root.path + "/", with: "")
            for module in Self.forbiddenReExports(
                inSource: try String(contentsOf: file, encoding: .utf8))
            {
                offenders.append("\(relativePath): @_exported import \(module)")
            }
        }

        XCTAssertEqual(
            offenders, [],
            """
            A file re-exports a module that is not ours: \(offenders.joined(separator: "; ")). \
            Every module that imports this one now has that framework's types in scope without an \
            import line of its own — and for AppKit, Cocoa, Quartz, QuartzCore, SwiftUI, Carbon and \
            ApplicationServices those types include the whole CGEvent family, while Foundation and \
            CoreFoundation carry CFMachPort. That is a hole the identifier scan structurally cannot \
            see, because the line that opens it contains no forbidden identifier. Import it \
            normally instead: a plain `import` is unaffected by this rule.
            """)
    }

    /// The permitted files are held to the stricter form: they may re-export **nothing at all**.
    ///
    /// Each is one of the files that legitimately speaks CoreGraphics, so each is a file where a
    /// re-export would look natural and would be maximally damaging. Vacuous today, and paired with
    /// a positive control for exactly that reason.
    func testAPermittedFileMayNotReExportAnythingAtAll() throws {
        let root = try sourcesRoot()
        for relativePath in Self.filesPermittedToNameEventTypes.sorted() {
            let file = root.appendingPathComponent(relativePath)
            let reExports = Self.reExportedModules(
                inSource: try String(contentsOf: file, encoding: .utf8))
            XCTAssertEqual(
                reExports, [],
                """
                \(relativePath) is permitted to name CoreGraphics event types, and re-exports \
                \(reExports.joined(separator: ", )")). That hands the types it is trusted with to \
                every module that imports this one. Express the seam in VoccaCore types instead.
                """)
        }
    }

    /// Every type an `extension` extends, by name.
    ///
    /// The laundering route the `typealias` rule does not cover, and the one a reviewer reaches for
    /// next. In a permitted file, `extension CFMachPort: TapHandle {}` names the type legally — and
    /// from then on `any TapHandle` reaches it from anywhere in `Sources/` under a name the
    /// identifier scan has no reason to object to. It is the typealias hole wearing a protocol.
    private static func extendedTypeNames(inSource source: String) -> [String] {
        let code = SwiftSourceScanner.stripComments(from: source)
        guard
            let regex = try? NSRegularExpression(
                pattern: "\\bextension\\s+([A-Za-z_][A-Za-z0-9_.]*)")
        else { return [] }
        let range = NSRange(code.startIndex..<code.endIndex, in: code)
        return regex.matches(in: code, range: range).compactMap {
            Range($0.range(at: 1), in: code).map { String(code[$0]) }
        }
    }

    /// The violations, for the same reason ``forbiddenReExports(inSource:)`` is separated out: the
    /// files this is applied to declare no extension at all, so a predicate that never reports a
    /// violation passes the real-tree check — measured, as a surviving mutant, before it was pulled
    /// out here.
    private static func coreGraphicsTypesExtended(inSource source: String) -> [String] {
        extendedTypeNames(inSource: source).filter { name in
            forbiddenIdentifierPrefixes.contains { name.hasPrefix($0) }
        }
    }

    func testAPermittedFileMayNotExtendACoreGraphicsTypeUnderALocalProtocol() throws {
        let root = try sourcesRoot()
        for relativePath in Self.filesPermittedToNameEventTypes.sorted() {
            let file = root.appendingPathComponent(relativePath)
            let extended = Self.coreGraphicsTypesExtended(
                inSource: try String(contentsOf: file, encoding: .utf8))
            XCTAssertEqual(
                extended, [],
                """
                \(relativePath) extends \(extended.joined(separator: ", ")). A conformance declared \
                there gives the extended CoreGraphics type a second name — the protocol's — that \
                every other file in Sources/ may use without naming the type at all.
                """)
        }
    }

    // MARK: - Positive controls

    /// A rule that has only ever run against a tree satisfying it is a rule nobody has watched
    /// work. Each shape below is one somebody would plausibly write.
    func testTheLintDetectsAPlantedEventType() {
        XCTAssertEqual(
            Self.eventTypeIdentifiers(inSource: "func f(flags: CGEventFlags) {}"),
            ["CGEventFlags"],
            "A type in a signature is the leak that matters most — it escapes to every caller.")

        XCTAssertEqual(
            Self.eventTypeIdentifiers(inSource: "let tap: CFMachPort? = nil"),
            ["CFMachPort"],
            "The tap handle is as much a part of the seam as the event is.")

        XCTAssertEqual(
            Self.eventTypeIdentifiers(
                inSource: "func cb(_ proxy: CGEventTapProxy, _ type: CGEventType) {}"),
            ["CGEventTapProxy", "CGEventType"],
            "The prefix rule must cover the whole family without anyone listing its members.")

        XCTAssertEqual(
            Self.eventTypeIdentifiers(
                inSource: "func attach(_ src: CFRunLoopSource, _ code: CGKeyCode) {}"),
            ["CFRunLoopSource", "CGKeyCode"],
            """
            The two review found would carry the seam anyway. CGKeyCode is only a UInt16 typealias, \
            but a signature phrased in it still needs CoreGraphics to read.
            """)
    }

    /// The positive control for the `typealias` rule, which is otherwise vacuous until a permitted
    /// file declares one.
    ///
    /// The second assertion is the one that matters: it demonstrates the *hole* the rule closes —
    /// the aliased use site is invisible to the identifier scan, which is precisely why the alias
    /// has to be forbidden at its declaration instead.
    func testTheTypealiasRuleDetectsALaunderedEventType() {
        XCTAssertEqual(
            Self.typealiasNames(inSource: "public typealias TapHandle = CFMachPort"),
            ["TapHandle"],
            "An alias declared in a permitted file is what the rule is for.")

        XCTAssertEqual(
            Self.eventTypeIdentifiers(inSource: "func arm(_ h: TapHandle) -> RawKeyEvent? { nil }"),
            [],
            """
            And this is why: the aliased use site is invisible to the identifier scan. Without the \
            declaration-site rule, one typealias in a permitted file reopens H7 across the whole \
            of Sources/ with this suite green.
            """)

        XCTAssertEqual(
            Self.typealiasNames(inSource: "// typealias TapHandle = CFMachPort"),
            [],
            "A commented-out alias is not a declaration.")
    }

    /// **A nested alias, and the extension in another file that uses it.**
    ///
    /// The composite a reviewer constructs next: the alias is not at file scope, so a rule that
    /// looked for a top-level declaration would miss it, and the use site is an `extension` in a
    /// different file — which is where the type would have been named if it had been named at all.
    ///
    /// Three assertions, and the middle one is why the first is not optional: with the declaration
    /// undetected, both use sites scan clean and H7 is reopened across the whole tree with this
    /// suite green.
    func testTheTypealiasRuleSeesANestedDeclarationAndTheExtensionThatUsesIt() {
        XCTAssertEqual(
            Self.typealiasNames(
                inSource: """
                    public enum Seam {
                        public typealias Handle = CFMachPort
                    }
                    """),
            ["Handle"],
            "An alias nested inside a type launders just as completely as one at file scope.")

        XCTAssertEqual(
            Self.eventTypeIdentifiers(inSource: "extension Seam.Handle { func arm() {} }"),
            [],
            """
            The extension on the nested alias is invisible to the identifier scan — which is the \
            whole reason the alias has to be caught at its declaration instead.
            """)

        XCTAssertEqual(
            Self.eventTypeIdentifiers(inSource: "extension CFMachPort { func arm() {} }"),
            ["CFMachPort"],
            "...while an extension that names the type outright is still caught, in any file.")
    }

    /// The positive controls for the two rules added with the seam. Both would otherwise be clean
    /// passes rather than demonstrations: the permitted files re-export and extend nothing, and
    /// nothing in `Sources/` re-exports anything at all.
    func testTheReExportAndExtensionRulesDetectTheirOwnLaunderingRoutes() {
        XCTAssertEqual(
            Self.reExportedModules(inSource: "@_exported import CoreGraphics"),
            ["CoreGraphics"],
            "A re-exported framework is the hole the identifier scan structurally cannot see.")

        XCTAssertEqual(
            Self.eventTypeIdentifiers(inSource: "@_exported import CoreGraphics"),
            [],
            """
            ...and this is why it needs its own rule: the module is not called CGEvent, so the \
            identifier scan finds nothing to object to in the line that opens the hole.
            """)

        XCTAssertEqual(
            Self.reExportedModules(inSource: "import CoreGraphics"),
            [],
            "An ordinary import re-exports nothing and must not be reported as if it did.")

        XCTAssertEqual(
            Self.extendedTypeNames(inSource: "extension CFMachPort: TapHandle {}"),
            ["CFMachPort"],
            "A conformance declared on a CoreGraphics type is the typealias hole wearing a protocol.")

        XCTAssertEqual(
            Self.eventTypeIdentifiers(inSource: "func arm(_ handle: any TapHandle) {}"),
            [],
            "And the use site of that protocol is invisible, exactly as the aliased one is.")

        XCTAssertEqual(
            Self.extendedTypeNames(inSource: "extension SessionMachine {}"),
            ["SessionMachine"],
            """
            The extension scan must see ordinary extensions too, or the filter below would be \
            applied to an empty list and the rule would pass for any file.
            """)

        // And the two **predicates**, not only the scans they are built on. Both real-tree checks
        // iterate an empty permitted list or a clean tree, so a predicate that answered "never a
        // violation" left them passing — measured, as two surviving mutants, before these ran.
        XCTAssertEqual(
            Self.coreGraphicsTypesExtended(inSource: "extension CFMachPort: TapHandle {}"),
            ["CFMachPort"],
            "The extension rule's predicate reported no violation for an outright violation.")
        XCTAssertEqual(
            Self.coreGraphicsTypesExtended(inSource: "extension SessionMachine {}"),
            [],
            "...and it must not report one for an ordinary extension, or every file is an offender.")
        XCTAssertEqual(
            Self.forbiddenReExports(inSource: "@_exported import CoreGraphics"),
            ["CoreGraphics"],
            "The re-export rule's predicate reported no violation for an outright violation.")

        // The three review planted in the real tree and watched pass, plus the two the probe found
        // that its proposed fix would still have missed. Each is asserted by name rather than as a
        // count, because the defect was a *specific* framework being absent from a list — and a
        // count over a list is satisfied by any five names at all.
        for framework in ["AppKit", "Cocoa", "Quartz", "SwiftUI", "Foundation"] {
            XCTAssertEqual(
                Self.forbiddenReExports(inSource: "@_exported import \(framework)"),
                [framework],
                """
                `@_exported import \(framework)` was not reported. Measured against the SDK: it \
                brings CoreGraphics event types or CFMachPort into scope for every importer, with \
                no forbidden identifier on the line that does it.
                """)
        }

        XCTAssertEqual(
            Self.forbiddenReExports(inSource: "@_exported import VoccaCore"),
            [],
            """
            A re-export of a Vocca module is a module-boundary question that CoreBoundaryTests and \
            ModuleBoundaryTests already own, and it cannot carry a CoreGraphics type in, because no \
            Vocca module may name one.
            """)
        XCTAssertEqual(
            Self.forbiddenReExports(inSource: "import AppKit"),
            [],
            """
            A plain import must not be reported. This rule fires only on `@_exported`, and that is \
            what makes listing AppKit, SwiftUI and Foundation free: every module may import them.
            """)
    }

    /// **The scan reaches subdirectories**, proven by planting a violation in one and requiring the
    /// real scanning code to report it.
    ///
    /// `Sources/VoccaHotkey/` is flat today and `ARCHITECTURE.md` §3 lays every other module out with
    /// subdirectories, so a seam's adapter will very likely land in one — the keystroke adapter
    /// already does. If the walk stopped at the top level — a plausible edit, `contentsOfDirectory`
    /// for `enumerator` — every H7 test in this file would keep passing while enforcing nothing
    /// about the file that matters most.
    func testTheScanReachesAViolationPlantedInASubdirectory() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("vocca-h7-\(UUID().uuidString)")
        let nested = root.appendingPathComponent("VoccaHotkey/Tap/Deep")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try "let tap: CFMachPort? = nil\n".write(
            to: nested.appendingPathComponent("Buried.swift"), atomically: true, encoding: .utf8)
        try "let flags: CGEventFlags = []\n".write(
            to: root.appendingPathComponent("VoccaHotkey/Shallow.swift"), atomically: true,
            encoding: .utf8)

        XCTAssertEqual(
            try Self.sightings(under: root, permitting: []).sorted(by: { $0.file < $1.file }),
            [
                EventTypeSighting(
                    file: "VoccaHotkey/Shallow.swift", identifier: "CGEventFlags"),
                EventTypeSighting(
                    file: "VoccaHotkey/Tap/Deep/Buried.swift", identifier: "CFMachPort"),
            ],
            "A CoreGraphics type buried in a subdirectory was not reported.")

        // And the permission is keyed to the full relative path, so permitting the shallow file
        // does not accidentally permit the deep one — or the reverse.
        XCTAssertEqual(
            try Self.sightings(under: root, permitting: ["VoccaHotkey/Shallow.swift"]),
            [
                EventTypeSighting(
                    file: "VoccaHotkey/Tap/Deep/Buried.swift", identifier: "CFMachPort")
            ],
            "Permitting one file permitted another, or failed to permit the one named.")
    }

    /// Comments are stripped before the scan, and that is load-bearing rather than incidental: the
    /// translation's documentation has to be able to name the type it translates from, or the
    /// reason the constants are transcribed by hand cannot be written down at all.
    func testTheLintIgnoresEventTypesNamedInComments() {
        XCTAssertEqual(
            Self.eventTypeIdentifiers(
                inSource: """
                    /// Transcribed from CGEventFlags, deliberately not imported.
                    // See CGEventTypes.h.
                    let controlBit: UInt64 = 0x0004_0000
                    """),
            [],
            "A doc comment naming the type must not trip the lint.")

        XCTAssertEqual(
            Self.eventTypeIdentifiers(
                inSource: """
                    /// Transcribed from CGEventFlags.
                    let flags: CGEventFlags = []
                    """),
            ["CGEventFlags"],
            """
            ...but stripping comments must not make the lint blind to real code beside them. \
            Without this, the previous assertion could be satisfied by a scan that gives up on any \
            file containing a comment.
            """)
    }
}
