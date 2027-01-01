// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerSizeTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())

    private func ready(saved: Bool = true) async throws -> (ServerAccess, UUID, Overview.Service) {
        let owner = ServerAccess(store: store)
        owner.select(try ServerEndpoint("https://dashboard.invalid"))
        await owner.check(SimulatorServer.probe)?.value
        owner.key = "synthetic"
        await owner.read(saved ? .save("Office") : .guest)?.value
        let target = try XCTUnwrap(owner.value?.containers.first)
        owner.navigation[.containers] = [.container(target.id)]
        return (owner, try XCTUnwrap(owner.path), target)
    }

    private func clean(_ owner: ServerAccess) async throws {
        owner.reset()
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }

    func testFreshChecksThenOnlySelectedContainerInBytesWithoutChangingOverview() async throws {
        let (owner, path, item) = try await ready()
        let timestamp = owner.readAt
        let source = DetailSource()
        XCTAssertFalse(ServerQuery.containerSizes.needed(in: nil))
        XCTAssertFalse(ServerQuery.containerSizes.needed(in: .containers))
        XCTAssertNil(ServerQuery.containerSizes.interval)
        XCTAssertNil(owner.openUsage(UUID(), item: item, probe: source.probe))
        var changed = item
        changed.image = "other"
        XCTAssertNil(owner.openUsage(path, item: changed, probe: source.probe))
        owner.navigation[.containers] = []
        XCTAssertNil(owner.openUsage(path, item: item, probe: source.probe))
        owner.navigation[.containers] = [.container(item.id)]
        let task = try XCTUnwrap(owner.openUsage(path, item: item, probe: source.probe))
        XCTAssertNil(owner.openHistory(path, probe: source.probe))
        XCTAssertNil(owner.openUsage(path, item: item, probe: source.probe))
        await task.value
        let calls = await source.calls
        XCTAssertEqual(calls, ["probe", "Identity", "Me", "ContainersBasic", "ContainerSizes"])
        let sheet = try XCTUnwrap(owner.detail)
        let size = try XCTUnwrap(sheet.usage).get()
        XCTAssertEqual(size.id, item.id)
        XCTAssertEqual(size.sizeRootFs?.value, 1_500_000_000)
        XCTAssertEqual(size.sizeRw?.value, 24_000_000)
        XCTAssertEqual(size.sizeLog?.value, 0)
        XCTAssertEqual(owner.readAt, timestamp)
        owner.closeDetail(sheet.id)
        XCTAssertNil(sheet.usage)
        XCTAssertNil(owner.detail)
        try await clean(owner)
    }

    func testGuestCannotTriggerMeasurement() async throws {
        let (owner, path, item) = try await ready(saved: false)
        XCTAssertFalse(owner.canMeasure)
        XCTAssertNil(owner.openUsage(path, item: item, probe: SimulatorServer.probe))
        try await clean(owner)
    }

    func testExplicitNullIsUnknownButMissingDuplicateOverflowAndPartialAreNotMeasurements() async throws {
        let (owner, path, item) = try await ready()
        let row = #"{"id":"docker:1","sizeRootFs":null,"sizeRw":"9223372036854775807","sizeLog":0}"#
        func body(_ rows: String) -> String {
            #"{"data":{"docker":{"id":"docker:lab","containers":[\#(rows)]}}}"#
        }
        await owner.openUsage(path, item: item, probe: DetailSource(body(row)).probe)?.value
        let sheet = try XCTUnwrap(owner.detail)
        let size = try XCTUnwrap(sheet.usage).get()
        XCTAssertNil(size.sizeRootFs)
        XCTAssertEqual(size.sizeRw?.value, Int64.max)
        owner.closeDetail(sheet.id)
        let sibling = row.replacingOccurrences(of: "docker:1", with: "docker:2")
        for raw in [
            body(row + "," + row), body([row, sibling, sibling].joined(separator: ",")),
            body(row.replacingOccurrences(of: "sizeRw", with: "missing")),
            body(row.replacingOccurrences(of: "5807", with: "5808")),
            body(row.replacingOccurrences(of: ":0", with: ":-1")),
            body(row.replacingOccurrences(of: ":0", with: ":1.5")),
            body(row.replacingOccurrences(of: ":0", with: ":true")),
            body(row + "," + sibling.replacingOccurrences(of: "docker:2", with: " ")),
            body(row).replacingOccurrences(of: "docker:lab", with: ""),
            body(row).replacingOccurrences(of: #""data":"#, with: #""errors":[{"message":"PRIVATE"}],"data":"#),
            #"{"data":{"docker":null}}"#, String(repeating: " ", count: 1_048_577)
        ] {
            await owner.openUsage(path, item: item, probe: DetailSource(raw).probe)?.value
            let current = try XCTUnwrap(owner.detail)
            guard case .failure = current.usage else { return XCTFail("Accepted invalid size reply") }
            XCTAssertNotNil(owner.value)
            owner.closeDetail(current.id)
        }
        try await clean(owner)
    }

    func testIdentityLostRightsOrSameNameReplacementEndsReadWithoutExposingSizes() async throws {
        for (op, body, expected) in [
            ("Identity", #"{"data":{"info":{"id":"other","os":{"hostname":"Lab North"},"versions":{"core":{"unraid":"7.3.1","api":"4.37.6"}}}}}"#, ReadFailure.identity),
            ("Me", #"{"data":{"me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]}]}}}"#, .denied),
            ("ContainersBasic", #"{"data":{"docker":{"containers":[{"id":"docker:9","names":["/notes"],"state":"RUNNING","image":"lab/image:v3"}]}}}"#, .identity),
            ("ContainerSizes", #"{"data":{"docker":{"id":"docker:lab","containers":[{"id":"docker:2","sizeRootFs":0,"sizeRw":0,"sizeLog":0}]}}}"#, .identity),
            ("ContainerSizes", #"{"errors":[{"message":"PRIVATE","extensions":{"code":"FORBIDDEN"}}]}"#, .denied),
            ("ContainerSizes", #"{"errors":[{"message":"PRIVATE","extensions":{"code":"UNAUTHORIZED"}}]}"#, .denied),
            ("ContainerSizes", #"{"extensions":{"fixtureProfile":"tower"},"data":null}"#, .identity)
        ] {
            let (owner, path, item) = try await ready()
            let source = DetailSource(body, replace: op)
            await owner.openUsage(path, item: item, probe: source.probe)?.value
            let calls = await source.calls
            XCTAssertEqual(calls.last, op)
            XCTAssertNil(owner.detail)
            XCTAssertNil(owner.value)
            XCTAssertEqual(owner.failure, expected)
            try await clean(owner)
        }
    }

    func testAutoRefreshDropsPendingMeasurementWhenContainerIsReplacedOrOverviewGoesStale() async throws {
        for replaced in [true, false] {
            let (owner, path, item) = try await ready()
            let source = DetailSource(hold: true)
            let task = try XCTUnwrap(owner.openUsage(path, item: item, probe: source.probe))
            await source.wait()
            let old = try XCTUnwrap(owner.detail)
            if replaced {
                let body = #"{"data":{"docker":{"containers":[{"id":"docker:9","names":["/notes"],"state":"RUNNING","image":"lab/image:v3"}]}}}"#
                let updates = DetailSource(body, replace: "Containers")
                await owner.startUpdates(path, area: .containers, probe: updates.probe)?.value
                let calls = await updates.calls
                XCTAssertFalse(calls.contains("ContainerSizes"))
                XCTAssertEqual(owner.value?.containers.first?.id, "docker:9")
                XCTAssertEqual(owner.navigation[.containers], [])
            } else {
                await owner.startUpdates(path, area: .containers) { _, _ in throw ReadFailure.unavailable }?.value
                XCTAssertTrue(owner.stale)
            }
            await source.release()
            await task.value
            XCTAssertNil(owner.detail)
            XCTAssertNil(old.usage)
            XCTAssertNil(owner.openUsage(path, item: item, probe: SimulatorServer.probe))
            try await clean(owner)
        }
    }

    func testCancelledInventoryCheckNeverInitiatesExpensiveMeasurement() async throws {
        let (owner, path, item) = try await ready()
        let source = DetailSource(replace: "ContainersBasic", hold: true)
        let task = try XCTUnwrap(owner.openUsage(path, item: item, probe: source.probe))
        await source.wait()
        owner.closeDetail(try XCTUnwrap(owner.detail).id)
        await source.release()
        await task.value
        let calls = await source.calls
        XCTAssertEqual(calls, ["probe", "Identity", "Me", "ContainersBasic"])
        XCTAssertNil(owner.detail)
        XCTAssertNotNil(owner.value)
        try await clean(owner)
    }

    func testDelayedSizesCannotRestoreClosedReopenedOrSwitchedSessions() async throws {
        for event in ["reopen", "loss", "switch", "rename", "cancel", "back"] {
            let (owner, path, item) = try await ready()
            let source = DetailSource(hold: true)
            let task = try XCTUnwrap(owner.openUsage(path, item: item, probe: source.probe))
            await source.wait()
            let old = try XCTUnwrap(owner.detail)
            switch event {
            case "reopen":
                owner.closeDetail(old.id)
                await owner.openUsage(path, item: item, probe: SimulatorServer.probe)?.value
                owner.closeDetail(old.id)
            case "loss": owner.networkChanged(path)
            case "switch": owner.select(try ServerEndpoint("https://other.invalid"))
            case "rename": _ = try await store.rename(XCTUnwrap(owner.selected), to: "Another")
            case "back": owner.navigation[.containers] = []
            default: task.cancel()
            }
            await source.release()
            await task.value
            XCTAssertNil(old.usage, event)
            if event == "reopen" {
                XCTAssertEqual(try owner.detail?.usage?.get().id, item.id)
            } else { XCTAssertNil(owner.detail, event) }
            if event == "rename" { XCTAssertEqual(owner.issue, .changed) }
            if ["rename", "switch", "loss"].contains(event) { XCTAssertNil(owner.value) }
            try await clean(owner)
        }
    }
}
#endif
