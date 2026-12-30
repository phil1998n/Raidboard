// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class ProfileTests: XCTestCase {
    func testOtherProfileIdentityCannotReplaceRequestedProfile() async throws {
        let tower = DemoReader()
        for op in [ReadOperation.identity, .system] {
            let mixed = DemoReader(profile: .studio, overrides: [op: try tower.bytes(op)])
            do {
                _ = try await mixed.read()
                XCTFail("Accepted the wrong profile")
            } catch { XCTAssertEqual(error as? ReadFailure, .identity) }
        }
    }

    @MainActor func testLateReadCannotReplaceCurrentProfile() async throws {
        let delayed = DelayedReader()
        let store = OverviewStore(reader: delayed)
        let pending = Task { [id = store.sessionID] in await store.reload(for: id) }
        await delayed.waitForRead()
        store.switchTo(DemoReader(profile: .studio))
        XCTAssertEqual(store.phase, .loading)
        await store.reload(for: store.sessionID)
        await delayed.resume()
        await pending.value
        guard case .ready(let result) = store.phase else { return XCTFail() }
        XCTAssertEqual(result.name, "Demo-Studio")
        XCTAssertTrue(result.warnings.isEmpty)
    }

    @MainActor func testCancellationNeverPublishesLateData() async {
        let delayed = DelayedReader()
        let store = OverviewStore(reader: delayed)
        let pending = Task { [id = store.sessionID] in await store.reload(for: id) }
        await delayed.waitForRead()
        pending.cancel()
        await delayed.resume()
        await pending.value
        XCTAssertEqual(store.phase, .loading)
    }
    @MainActor func testLockDropsLateReplyAndRejectsQueuedReload() async {
        let delayed = DelayedReader()
        let store = OverviewStore(reader: delayed)
        let session = store.sessionID
        let pending = Task { await store.reload(for: session) }
        await delayed.waitForRead()
        store.lockDemo(for: session)
        await delayed.resume()
        await pending.value
        XCTAssertEqual(store.phase, .loading)
        XCTAssertNil(store.lastConfirmed)
        XCTAssertTrue(store.demoLock.locked)
    }

}

private actor DelayedReader: OverviewReading {
    private var gate: CheckedContinuation<Void, Never>?
    private var started: CheckedContinuation<Void, Never>?

    func read() async throws -> Overview {
        let result = Task { try await DemoReader().read() }
        await withCheckedContinuation { continuation in
            gate = continuation
            started?.resume()
            started = nil
        }
        return try await result.value
    }

    func waitForRead() async {
        if gate == nil { await withCheckedContinuation { started = $0 } }
    }

    func resume() {
        gate?.resume()
        gate = nil
    }
}
