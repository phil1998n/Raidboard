// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class ContainerTests: XCTestCase {
    let target = "docker:immich"

    func testMissingOrInvalidLogTimeAndOversizeLineCannotAppearAsValidLogs() throws {
        let original = String(decoding: try DemoReader().bytes(.logs), as: UTF8.self)
        for text in [
            original.replacingOccurrences(of: "2026-12-30T09:54:00Z", with: "2026-02-30T09:54:00Z"),
            original.replacingOccurrences(of: "timestamp", with: "missing"),
            original.replacingOccurrences(of: "demo: request 1 handled in 20 ms", with: String(repeating: "a", count: 16_385))
        ] {
            let reader = DemoReader(overrides: [.logs: Data(text.utf8)])
            XCTAssertThrowsError(try reader.logs(for: target))
        }
    }

    func testContainerLogsRenderUntrustedControlsAsText() throws {
        let original = String(decoding: try DemoReader().bytes(.logs), as: UTF8.self)
        let text = original.replacingOccurrences(of: "demo: request 1 handled in 20 ms", with: #"message\nfake\u001B[31m\u202E"#)
        let log = try DemoReader(overrides: [.logs: Data(text.utf8)]).logs(for: target)
        XCTAssertEqual(log.first?.message, #"message\nfake\u{1B}[31m\u{202E}"#)
    }

    func testSizeRowsRejectAmbiguousInventoryAndMissingRequestedFields() throws {
        let original = String(decoding: try DemoReader().bytes(.sizes), as: UTF8.self)
        for text in [
            original.replacingOccurrences(of: "docker:adguard-home", with: "docker:home-assistant"),
            original.replacingOccurrences(of: "docker:adguard-home", with: " "),
            original.replacingOccurrences(of: "sizeLog", with: "omitted")
        ] {
            let reader = DemoReader(overrides: [.sizes: Data(text.utf8)])
            XCTAssertThrowsError(try reader.usage(for: target))
        }
    }

    func testOtherProfileCannotOpenLogsOrMeasure() throws {
        let studio = DemoReader(profile: .studio)
        XCTAssertThrowsError(try studio.logs(for: target)) { XCTAssertEqual($0 as? ReadFailure, .denied) }
        XCTAssertThrowsError(try studio.usage(for: target)) { XCTAssertEqual($0 as? ReadFailure, .denied) }
        XCTAssertThrowsError(try DemoReader().logs(for: "unknown"))
        XCTAssertThrowsError(try DemoReader().usage(for: "unknown"))
    }

    func testBrokenInventoryCannotExposeSiblingLogsOrUsage() async throws {
        for id in ["docker:adguard-home", "  "] {
            let json = String(decoding: try DemoReader().bytes(.services), as: UTF8.self)
                .replacingOccurrences(of: "docker:home-assistant", with: id)
            let reader = DemoReader(overrides: [.services: Data(json.utf8)])
            let value = try await reader.read()
            XCTAssertFalse(value.dockerAvailable)
            XCTAssertTrue(value.vmsAvailable)
            XCTAssertThrowsError(try reader.usage(for: target))
            XCTAssertThrowsError(try reader.logs(for: target))
        }
    }

    func testWrongContainerIsRejected() throws {
        let sample = try DemoReader().bytes(.logs)
        let wrong = String(decoding: sample, as: UTF8.self)
            .replacingOccurrences(of: #""containerId": "docker:immich""#, with: #""containerId": "docker:wrong""#)
        let reader = DemoReader(overrides: [.logs: Data(wrong.utf8)])
        XCTAssertThrowsError(try reader.logs(for: target)) { XCTAssertEqual($0 as? ReadFailure, .identity) }
    }

    func testBrokenSizesAndLogsDoNotBreakOverview() async throws {
        let error = Data(#"{"errors":[{"message":"PRIVATE"}]}"#.utf8)
        let reader = DemoReader(overrides: [.sizes: error, .logs: error])
        let snapshot = try await reader.read()
        XCTAssertEqual(snapshot.containers.count, 8)
        XCTAssertThrowsError(try reader.logs(for: target)) { XCTAssertEqual($0 as? ReadFailure, .partial) }
        XCTAssertThrowsError(try reader.usage(for: target)) { XCTAssertEqual($0 as? ReadFailure, .partial) }
    }

    func testCombinedSearchFiltersAndPinsUseStableIDs() async throws {
        let tower = try await DemoReader().read()
        let paused = Overview.Service(id: "paused", name: "Alpha", state: .paused, update: true)
        let all = tower.containers + [paused]
        let pins: Set<String> = [target, "paused", "stale"]
        func catalog(_ filter: ContainerCatalog.Filter, _ query: String = "") -> ContainerCatalog {
            ContainerCatalog(all, pins: pins, query: query, filter: filter)
        }
        let visible = catalog(.running)
        XCTAssertEqual(visible.pinned.map(\.name), ["Alpha", "immich"])
        XCTAssertEqual(visible.running.count, 6)
        XCTAssertTrue(visible.stopped.isEmpty)
        XCTAssertFalse(paused.running)
        XCTAssertEqual(catalog(.stopped).stopped.map(\.name), ["minecraft"])
        XCTAssertTrue(catalog(.stopped, " ImMi ").empty)
        XCTAssertEqual(catalog(.updates, "   ImMi \n").pinned.map(\.id), [target])
        XCTAssertTrue(catalog(.all, "ghcr.io").empty)
        XCTAssertEqual(catalog(.updates).running.map(\.name), ["jellyfin"])
        XCTAssertFalse(catalog(.all, "\t  ").searching)
        XCTAssertEqual(catalog(.stopped).updates.count, 3)
    }

    @MainActor func testUpdateCannotReplayAfterCancellationReloadOrProfileSwitch() async throws {
        let store = OverviewStore()
        await store.reload(for: store.sessionID)
        let scope = try XCTUnwrap(store.containerScope)
        store.beginUpdate(.one("docker:minecraft"), from: scope)
        XCTAssertNil(store.updates.job)
        store.beginUpdate(.all, from: scope)
        let first = try XCTUnwrap(store.updates.job)
        XCTAssertEqual(first.targets.map(\.name), ["immich", "jellyfin"])
        await store.finishUpdate(first)
        XCTAssertTrue(store.updates.applied.isEmpty)
        store.cancelUpdate(first)
        store.beginUpdate(.one(target), from: scope)
        let next = try XCTUnwrap(store.updates.job)
        store.confirmUpdate(first)
        XCTAssertFalse(store.updates.running)
        store.confirmUpdate(next)
        store.cancelUpdate(first)
        await store.finishUpdate(first)
        XCTAssertTrue(store.updates.applied.isEmpty)
        await store.finishUpdate(next)
        XCTAssertEqual(store.updates.applied, [target])
        store.beginUpdate(.one(target), from: scope)
        XCTAssertNil(store.updates.job)
        store.beginUpdate(.all, from: scope)
        let rest = try XCTUnwrap(store.updates.job)
        XCTAssertEqual(rest.targets.map(\.name), ["jellyfin"])
        store.confirmUpdate(rest)
        store.suspend()
        store.resume(at: Date())
        await store.finishUpdate(rest)
        XCTAssertTrue(store.updates.applied.isEmpty)
        store.beginUpdate(.all, from: scope)
        XCTAssertNil(store.updates.job)
        let fresh = try XCTUnwrap(store.containerScope)
        store.beginUpdate(.check, from: fresh)
        let check = try XCTUnwrap(store.updates.job)
        await store.finishUpdate(check)
        XCTAssertTrue(store.updates.checked)
        store.beginUpdate(.all, from: fresh)
        let last = try XCTUnwrap(store.updates.job)
        store.confirmUpdate(last)
        store.switchTo(DemoReader(profile: .studio))
        await store.reload(for: store.sessionID)
        await store.finishUpdate(last)
        XCTAssertNil(store.containerScope)
        XCTAssertNil(store.updates.job)
        XCTAssertFalse(store.updates.checked)
        XCTAssertTrue(store.updates.applied.isEmpty)
    }

    @MainActor func testReplacedUpdateSetAndRevokedRightsInvalidateSheet() async throws {
        for change in ContainerChange.Mode.allCases {
            let backend = ContainerChange()
            let store = OverviewStore(reader: DemoReader(send: { try await backend.read($0) }))
            await store.reload(for: store.sessionID)
            let scope = try XCTUnwrap(store.containerScope)
            store.beginUpdate(.all, from: scope)
            let old = try XCTUnwrap(store.updates.job)
            store.confirmUpdate(old)
            await backend.set(change)
            await store.reload(for: store.sessionID)
            XCTAssertNotEqual(store.containerRevision, scope.revision)
            XCTAssertNil(store.updates.job)
            await store.finishUpdate(old)
            store.beginUpdate(.one(target), from: scope)
            XCTAssertNil(store.updates.job)
            XCTAssertTrue(store.updates.applied.isEmpty)
            guard case .ready(let value) = store.phase else { return XCTFail() }
            XCTAssertTrue(value.vmsAvailable)
            switch change {
            case .logs:
                XCTAssertFalse(value.canReadLogs)
                XCTAssertNotNil(store.containerScope)
            case .docker:
                XCTAssertFalse(value.canReadLogs)
                XCTAssertNil(store.containerScope)
            case .updates:
                XCTAssertFalse(value.containers.contains(where: \.update))
                store.beginUpdate(.all, from: try XCTUnwrap(store.containerScope))
                XCTAssertNil(store.updates.job)
            }
        }
    }

    func testDemoLogAndByteUnits() throws {
        let reader = DemoReader()
        XCTAssertEqual(try reader.usage(for: "docker:home-assistant").sizeLog?.value, 1_340_000_000)
        let logs = try reader.logs(for: target)
        XCTAssertEqual(logs.count, 12)
        XCTAssertEqual(logs.last?.message, "demo: request 12 handled in 53 ms")
    }
}

private actor ContainerChange {
    enum Mode: CaseIterable { case logs, docker, updates }
    private var mode: Mode?
    func set(_ mode: Mode) { self.mode = mode }
    func read(_ request: SampleRequest) throws -> Data {
        let bytes = try request.bundled()
        let json = String(decoding: bytes, as: UTF8.self)
        switch (request.operation, mode) {
        case (.me, .docker): return Data(json.replacingOccurrences(of: "DOCKER", with: "NONE").utf8)
        case (.me, .logs): return Data(json.replacingOccurrences(of: "LOGS", with: "NONE").utf8)
        case (.services, .updates):
            return Data(json.replacingOccurrences(of: #""isUpdateAvailable": true"#,
                                                   with: #""isUpdateAvailable": false"#).utf8)
        default: return bytes
        }
    }
}
