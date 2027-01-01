// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ProfileRenameTests: XCTestCase {
    private let namespace = UUID()
    private lazy var store = DeviceKeychain(profileNamespace: namespace)

    private func profile(_ name: String = "Work", paired: Bool = false) async throws -> SavedServer {
        let session = ServerAccess(store: store)
        session.select(try ServerEndpoint("https://lab.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "synthetic"
        await session.read(.save(name))?.value
        let first = try XCTUnwrap(session.selected)
        guard paired else { return first }
        try session.prepareAlternate(first, target: ServerEndpoint("https://vpn.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "remote-test"
        await session.read(.attach)?.value
        return try XCTUnwrap(session.selected)
    }

    private func reject(_ item: SavedServer, _ name: String, _ expected: ProfileIssue) async {
        do { _ = try await store.rename(item, to: name); XCTFail("Unexpected update") }
        catch { XCTAssertEqual(error as? ProfileIssue, expected) }
    }

    func testRenamePreservesBothCredentialsAndIdentityAndInvalidatesPreviousAccess() async throws {
        let original = try await profile(paired: true)
        let session = ServerAccess(store: store)
        try session.choose(original, alternate: true)
        await session.check(SimulatorServer.probe)?.value
        let updated = try await store.rename(original, to: "  Taller  ")
        XCTAssertEqual(updated.name, "Taller")
        XCTAssertEqual(original.id, updated.id)
        XCTAssertNotEqual(original.revision, updated.revision)
        XCTAssertEqual(original.identity, updated.identity)
        XCTAssertEqual(original.origin, updated.origin)
        XCTAssertEqual(original.fingerprint, updated.fingerprint)
        XCTAssertEqual(original.system, updated.system)
        XCTAssertEqual(original.alternate, updated.alternate)
        let reopened = DeviceKeychain(profileNamespace: namespace)
        let rows = try await reopened.profiles()
        let main = try await reopened.secret(for: updated)
        let other = try await reopened.alternateSecret(for: updated)
        XCTAssertEqual(rows, [updated])
        XCTAssertEqual(main, Data("synthetic".utf8))
        XCTAssertEqual(other, Data("remote-test".utf8))
        await session.read(.saved)?.value
        XCTAssertEqual(session.issue, .changed)
        XCTAssertNil(session.value)
        do { try await store.removeProfile(original); XCTFail() }
        catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
        try await reopened.removeProfile(updated)
    }

    func testDuplicateCaseAndCanonicalEquivalenceAreCheckedAcrossProfilesOnly() async throws {
        let first = try await profile("Café")
        let second = try await profile("Home")
        for duplicate in ["  cAFé ", "Cafe\u{301}", "CAFE\u{301}"] {
            await reject(second, duplicate, .duplicate)
        }
        let same = try await store.rename(first, to: " Cafe\u{301} ")
        XCTAssertEqual(same, first)
        let changed = try await store.rename(first, to: "CAFÉ")
        XCTAssertEqual(changed.name, "CAFÉ")
        XCTAssertNotEqual(changed.revision, first.revision)
        let reused = try await store.rename(changed, to: "Office")
        let last = try await store.rename(second, to: "Café")
        let rows = try await store.profiles()
        XCTAssertEqual(rows, [last, reused])
        try await store.removeProfile(last)
        try await store.removeProfile(reused)
    }

    func testConflictingDraftCannotBeSubmittedAgainUntilEdited() async throws {
        let first = try await profile("Work")
        let second = try await profile("Office")
        let draft = ProfileRename(server: second)
        draft.text = "WORK"
        await draft.submit(to: store)?.value
        XCTAssertEqual(draft.issue, .duplicate)
        XCTAssertFalse(draft.canSave)
        XCTAssertNil(draft.submit(to: store))
        draft.text = "Spare"
        XCTAssertNil(draft.issue)
        XCTAssertTrue(draft.canSave)
        await draft.submit(to: store)?.value
        let result = try XCTUnwrap(draft.saved)
        XCTAssertEqual(result.id, second.id)
        try await store.removeProfile(first)
        try await store.removeProfile(result)
    }

    func testInvalidOrSecretNamesCannotAlterAnyBinding() async throws {
        let original = try await profile(paired: true)
        for value in [" ", "abc\nname", "a\u{202E}b", "\u{3164}", String(repeating: "a", count: 51),
                      "a" + String(repeating: "\u{0301}", count: 105),
                      "Room synthetic", "remote-test user"] {
            await reject(original, value, .name)
        }
        let rows = try await store.profiles()
        XCTAssertEqual(rows, [original])
        let updated = try await store.rename(original, to: String(repeating: "🌕", count: 50))
        XCTAssertEqual(updated.name.utf8.count, 200)
        try await store.removeProfile(updated)
    }

    func testCompetingRevisionRemovalAndSameNameRecreationInvalidateDraft() async throws {
        let original = try await profile(paired: true)
        let draft = ProfileRename(server: original)
        draft.text = "Pending"
        let unpaired = try await store.changeAlternate(original, .detach)
        await draft.submit(to: store)?.value
        XCTAssertNil(draft.saved)
        XCTAssertEqual(draft.issue, .changed)
        XCTAssertFalse(draft.canSave)
        try await store.removeProfile(unpaired)
        let new = try await profile()
        await reject(unpaired, "Replacement", .changed)
        let rows = try await store.profiles()
        XCTAssertEqual(rows, [new])
        try await store.removeProfile(new)
    }

    func testCancelledTaskAndEditorCannotWriteOrPublishLateSuccess() async throws {
        let original = try await profile()
        let task = Task {
            try await store.rename(original, to: "Cancelled")
        }
        task.cancel()
        do { _ = try await task.value; XCTFail() } catch is CancellationError {}
        let delayed = LockedProfiles(delay: true)
        let draft = ProfileRename(server: original)
        draft.text = "Pending"
        let submitted = try XCTUnwrap(draft.submit(to: delayed))
        await delayed.waitForLookup()
        XCTAssertNil(draft.submit(to: store))
        draft.cancel()
        await delayed.release()
        await submitted.value
        XCTAssertNil(draft.saved)
        XCTAssertNil(draft.issue)
        XCTAssertTrue(draft.text.isEmpty)
        draft.text = "Late"
        XCTAssertNil(draft.submit(to: store))
        let rows = try await store.profiles()
        XCTAssertEqual(rows, [original])
        try await store.removeProfile(original)
    }

    func testLockedStoreAndInvalidDraftCanBeRetriedWithoutLosingTarget() async throws {
        let original = try await profile()
        let draft = ProfileRename(server: original)
        for text in [" Work ", "\n", String(repeating: "é", count: 51)] {
            draft.text = text
            XCTAssertFalse(draft.canSave)
            XCTAssertNil(draft.submit(to: store))
        }
        draft.text = "Den"
        await draft.submit(to: LockedProfiles())?.value
        XCTAssertEqual(draft.issue, .locked)
        XCTAssertNil(draft.saved)
        await draft.submit(to: store)?.value
        let result = try XCTUnwrap(draft.saved)
        XCTAssertEqual(result.id, original.id)
        XCTAssertEqual(result.name, "Den")
        XCTAssertNil(draft.issue)
        XCTAssertNil(draft.submit(to: store))
        try await store.removeProfile(result)
    }
}
#endif
