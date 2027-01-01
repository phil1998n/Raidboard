// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

private struct SameNameReader: OverviewReading {
    func read() async throws -> Overview { try await DemoReader().read() }
}

@MainActor
final class MachineTests: XCTestCase {
    func testPracticeCannotTargetReplacedServicesOrDifferentReader() async throws {
        let json = String(decoding: try DemoReader().bytes(.services), as: UTF8.self)
        for (old, new) in [("vm:1", "vm:new"), ("Windows 11", "Guest"),
                           ("SHUTOFF", "UNKNOWN"), ("docker:immich", "docker:replacement"),
                           ("/immich\"", "/photos\"")] {
            let changed = json.replacingOccurrences(of: old, with: new)
            XCTAssertNotEqual(json, changed)
            let store = OverviewStore(reader: DemoReader(overrides: [.services: Data(changed.utf8)]))
            await store.reload(for: store.sessionID)
            guard case .ready(let value) = store.phase else { return XCTFail() }
            XCTAssertTrue(value.dockerAvailable && value.vmsAvailable)
            XCTAssertFalse(store.canPractice, old)
        }
        let other = OverviewStore(reader: SameNameReader())
        await other.reload(for: other.sessionID)
        XCTAssertFalse(other.canPractice)
    }

    func testStateMappingAndPermittedTransitions() async throws {
        typealias Command = MachineDemo.Command
        let examples: [(String, Overview.Service.State, Command?, [Command])] = [
            ("RUNNING", .running, .stop, [.restart, .pause, .forceStop]),
            ("IDLE", .running, .stop, [.restart, .pause, .forceStop]),
            ("SHUTDOWN", .running, .stop, [.restart, .pause, .forceStop]),
            ("PAUSED", .paused, .resume, [.forceStop]), ("PMSUSPENDED", .paused, .resume, [.forceStop]),
            ("SHUTOFF", .stopped, .start, []), ("CRASHED", .crashed, .start, []),
            ("NEW_STATUS", .unknown, nil, [])
        ]
        for (raw, state, primary, menu) in examples {
            let data = String(decoding: try DemoReader().bytes(.services), as: UTF8.self)
                .replacingOccurrences(of: "SHUTOFF", with: raw)
            let store = OverviewStore(reader: DemoReader(overrides: [.services: Data(data.utf8)]))
            await store.reload(for: store.sessionID)
            let scope = try XCTUnwrap(store.machineScope)
            let vm = try XCTUnwrap(scope.machines.last)
            XCTAssertEqual(vm.state, state)
            XCTAssertEqual(Command.primary(state), primary)
            XCTAssertEqual(Command.more(state), menu)
            for action in Command.allCases {
                store.beginMachine(action, on: vm, from: scope)
                if action == primary || menu.contains(action) {
                    store.cancelMachine(try XCTUnwrap(store.machineDemo.pending))
                }
                XCTAssertNil(store.machineDemo.pending)
            }
        }
    }

    func testCancellationReplayAndIndependentReset() async throws {
        let store = OverviewStore()
        await store.reload(for: store.sessionID)
        let initial = try XCTUnwrap(store.machineScope)
        let vm = try XCTUnwrap(initial.machines.first)
        store.beginMachine(.pause, on: vm, from: initial)
        let aborted = try XCTUnwrap(store.machineDemo.pending)
        store.cancelMachine(aborted)
        store.beginMachine(.restart, on: vm, from: initial)
        let restart = try XCTUnwrap(store.machineDemo.pending)
        store.confirmMachine(aborted)
        store.cancelMachine(aborted)
        store.resetMachines(from: initial)
        XCTAssertEqual(store.machineDemo.pending, restart)
        store.confirmMachine(restart)
        XCTAssertEqual(store.machineDemo.last, restart)
        store.beginMachine(.stop, on: vm, from: initial)
        XCTAssertNil(store.machineDemo.pending)
        let second = try XCTUnwrap(store.machineScope)
        store.beginMachine(.pause, on: vm, from: second)
        store.confirmMachine(try XCTUnwrap(store.machineDemo.pending))
        store.resetUpdates(from: try XCTUnwrap(store.containerScope))
        await store.reload(for: store.sessionID)
        let third = try XCTUnwrap(store.machineScope)
        XCTAssertEqual(third.machines.first?.state, .paused)
        XCTAssertEqual(third.machines.last?.state, .stopped)
        store.beginMachine(.stop, on: vm, from: third)
        XCTAssertNil(store.machineDemo.pending)
        store.resetMachines(from: third)
        XCTAssertEqual(store.machineScope?.machines, initial.machines)
        XCTAssertNil(store.machineDemo.last)
    }

    func testChangedInventoryOrRightsInvalidateDetailsAndKeepDocker() async throws {
        for mode in MachineChange.Mode.allCases {
            let source = MachineChange()
            let store = OverviewStore(reader: DemoReader(send: { try await source.read($0) }))
            await store.reload(for: store.sessionID)
            let scope = try XCTUnwrap(store.machineScope)
            let docker = try XCTUnwrap(store.containerScope)
            let vm = try XCTUnwrap(scope.machines.last)
            store.beginMachine(.start, on: vm, from: scope)
            let request = try XCTUnwrap(store.machineDemo.pending)
            await source.change(mode)
            await store.reload(for: store.sessionID)
            XCTAssertEqual(store.containerScope, docker)
            XCTAssertNotEqual(store.machineRevision, scope.revision)
            XCTAssertNil(store.machineDemo.pending)
            store.confirmMachine(request)
            store.beginMachine(.start, on: vm, from: scope)
            XCTAssertNil(store.machineDemo.last)
            XCTAssertNil(store.machineDemo.pending)
            switch mode {
            case .denied, .duplicate: XCTAssertNil(store.machineScope)
            case .replaced: XCTAssertEqual(store.machineScope?.machines.last?.id, "vm:new")
            case .renamed: XCTAssertEqual(store.machineScope?.machines.last?.name, "Guest")
            case .status: XCTAssertEqual(store.machineScope?.machines.last?.state, .crashed)
            }
        }
    }

    func testLifecycleFailureAndReaderBoundaries() async throws {
        for action in ["suspend", "lock", "close", "switch", "failed", "sameName"] {
            let store = OverviewStore()
            await store.reload(for: store.sessionID)
            let old = try XCTUnwrap(store.machineScope)
            let vm = try XCTUnwrap(old.machines.last)
            store.beginMachine(.start, on: vm, from: old)
            let token = try XCTUnwrap(store.machineDemo.pending)
            switch action {
            case "suspend": store.suspend()
            case "close": store.close()
            case "lock": store.lockDemo(for: store.sessionID)
            case "failed": store.simulateFailure()
            case "sameName": store.switchTo(SameNameReader())
            default: store.switchTo(DemoReader(profile: .studio))
            }
            XCTAssertNil(store.machineScope)
            XCTAssertNil(store.machineDemo.pending)
            if action == "suspend" { store.resume(at: Date()) }
            await store.reload(for: store.sessionID)
            if action == "switch" || action == "sameName" { XCTAssertNil(store.machineScope) }
            store.confirmMachine(token)
            store.beginMachine(.start, on: vm, from: old)
            XCTAssertNil(store.machineDemo.pending)
            XCTAssertNil(store.machineDemo.last)
        }
    }
}

private actor MachineChange {
    enum Mode: CaseIterable { case denied, duplicate, replaced, renamed, status }
    private var mode: Mode?
    func change(_ mode: Mode) { self.mode = mode }
    func read(_ request: SampleRequest) throws -> Data {
        let bytes = try request.bundled()
        func replace(_ old: String, _ new: String) -> Data {
            Data(String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: old, with: new).utf8)
        }
        switch (request.operation, mode) {
        case (.me, .denied): return replace("VMS", "NONE")
        case (.services, .duplicate): return replace("vm:1", "vm:0")
        case (.services, .replaced): return replace("vm:1", "vm:new")
        case (.services, .renamed): return replace("Windows 11", "Guest")
        case (.services, .status): return replace("SHUTOFF", "CRASHED")
        default: return bytes
        }
    }
}
