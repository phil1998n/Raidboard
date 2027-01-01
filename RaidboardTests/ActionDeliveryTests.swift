// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
private actor ControlLab {
    enum Fault { case none, revoke, swap, partial, drop, error, wrongID, redirect, slow, batch, delayedRefresh, delayedReply }
    var fault: Fault = .none
    let pending: Fault
    func arm() { fault = pending; names.removeAll() }
    var names: [String] = []
    var sent: [String] = []
    private var gate: CheckedContinuation<Void, Never>?
    init(_ fault: Fault) { pending = fault }

    func wait() async throws {
        for _ in 0..<500 where gate == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(gate)
    }
    func release() { gate?.resume(); gate = nil }

    func transfer(_ request: URLRequest) async throws -> ServerReply {
        let fields = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
        let op = try XCTUnwrap(fields?["operationName"] as? String)
        let doc = try XCTUnwrap(fields?["query"] as? String)
        names.append(op)
        func result(_ body: String, status: Int = 200) throws -> ServerReply {
            ServerReply(url: try XCTUnwrap(request.url), status: status, mime: "application/json", data: Data(body.utf8))
        }
        if doc.hasPrefix("mutation ") {
            let id = (fields?["variables"] as? [String: String])?["id"] ?? ""
            sent.append(op + "/" + id)
            XCTAssertFalse(doc.contains("docker:"))
            XCTAssertTrue(doc.hasPrefix("mutation " + op))
            if fault == .delayedReply {
                fault = .none
                await withCheckedContinuation { gate = $0 }
            }
            if fault == .drop { throw ReadFailure.unavailable }
            if fault == .redirect { return try result("{}", status: 307) }
            let errors = fault == .error ? #", "errors":[{}]"# : ""
            let replyID = fault == .wrongID ? "other" : id
            let field = op == "ContainerStart" ? "start" : "restart"
            return try result(#"{"data":{"docker":{"\#(field)":{"id":"\#(replyID)"}}}\#(errors)}"#)
        }
        if op == "Me", fault == .revoke {
            return try result(#"{"data":{"me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]},{"resource":"DOCKER","actions":["READ_ANY"]}]}}}"#)
        }
        let response = try await SimulatorServer.reply(request)
        if op.hasPrefix("Containers") {
            if pending == .batch {
                return try result(String(decoding: response.data, as: UTF8.self)
                    .replacingOccurrences(of: "EXITED", with: "RUNNING"))
            }
            if fault == .delayedRefresh, !sent.isEmpty {
                fault = .none
                await withCheckedContinuation { gate = $0 }
            }
            if fault == .slow { fault = .none; await withCheckedContinuation { gate = $0 } }
            let raw = String(decoding: response.data, as: UTF8.self)
            if fault == .swap { return try result(raw.replacingOccurrences(of: "lab/image:v3", with: "lab/image:v4")) }
            if fault == .partial { return try result(raw.replacingOccurrences(of: #""data":"#, with: #""errors":[{}],"data":"#)) }
        }
        return response
    }
}

@MainActor
final class ActionDeliveryTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())
    private func ready(_ lab: ControlLab) async throws -> (ServerAccess, ServerUpdates, Overview.Service) {
        let access = ServerAccess(store: store)
        access.select(try ServerEndpoint("https://dashboard.invalid"))
        await access.check(SimulatorServer.probe)?.value
        access.key = "synthetic"
        await access.read(.save("North"))?.value
        let path = try XCTUnwrap(access.path)
        let probe: ServerAccess.Probe = { endpoint, certificate in
            guard case .ready(let channel) = try await SimulatorServer.probe(endpoint, expected: certificate) else {
                throw ReadFailure.invalid
            }
            return .ready(VerifiedServer(certificate: channel.certificate, transfer: lab.transfer))
        }
        await access.startUpdates(path, area: .containers, probe: probe)?.value
        let run = try XCTUnwrap(access.updates)
        await lab.arm()
        return (access, run, try XCTUnwrap(access.value?.containers.first))
    }

    private func clean(_ access: ServerAccess) async throws {
        access.reset()
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }

    func testRequiresFreshGrantAndTargetAndNeverRetriesAfterIndeterminateReply() async throws {
        for fault in [ControlLab.Fault.revoke, .swap, .partial, .drop, .wrongID, .error, .redirect, .none] {
            let lab = ControlLab(fault)
            let (access, run, item) = try await ready(lab)
            run.propose(.containers(.restart, [item]))
            let ticket = try XCTUnwrap(run.confirmation)
            let task = try XCTUnwrap(run.confirm(ticket))
            XCTAssertNil(run.confirm(ticket))
            await task.value
            let sent = await lab.sent
            XCTAssertEqual(sent, [.revoke, .swap, .partial].contains(fault) ? [] : ["ContainerRestart/docker:1"], "\(fault)")
            XCTAssertEqual(run.outcome == .completed, fault == .none, "\(fault)")
            try await clean(access)
        }
    }

    func testCancelledApprovalChangedProfileAndLateInventoryCannotSend() async throws {
        for reset in [true, false] {
            let lab = ControlLab(.slow)
            let (access, run, item) = try await ready(lab)
            run.propose(.containers(.restart, [item]))
            let old = try XCTUnwrap(run.confirmation)
            run.dismissConfirmation()
            XCTAssertNil(run.confirm(old))
            run.propose(.containers(.restart, [item]))
            XCTAssertNil(run.confirm(old))
            let task = try XCTUnwrap(run.confirm(try XCTUnwrap(run.confirmation)))
            try await lab.wait()
            if reset { access.reset() }
            else { try await store.removeProfile(XCTUnwrap(access.selected)) }
            await lab.release()
            await task.value
            let sent = await lab.sent
            XCTAssertTrue(sent.isEmpty)
            try await clean(access)
        }
    }

    func testBatchVerifiesEachContainerAndConfirmsOnlyOnce() async throws {
        let lab = ControlLab(.batch)
        let (access, run, _) = try await ready(lab)
        let items = try XCTUnwrap(access.value?.containers)
        XCTAssertEqual(items.count, 2)
        run.propose(.containers(.restart, items))
        let ticket = try XCTUnwrap(run.confirmation)
        let job = try XCTUnwrap(run.confirm(ticket))
        XCTAssertNil(run.confirm(ticket))
        XCTAssertNil(run.propose(.containers(.restart, items)))
        XCTAssertNil(run.confirmation)
        await job.value
        let sent = await lab.sent
        let names = await lab.names
        XCTAssertEqual(sent, items.map { "ContainerRestart/" + $0.id })
        let step = ["Identity", "Me", "Containers", "ContainerRestart"]
        XCTAssertEqual(Array(names.prefix(8)), step + step)
        XCTAssertEqual(run.outcome, .completed)
        try await clean(access)
    }

    func testTabRoundTripDoesNotAllowAnotherRestartWhileReplyIsPending() async throws {
        let lab = ControlLab(.delayedReply)
        let (access, run, item) = try await ready(lab)
        run.propose(.containers(.restart, [item]))
        let job = try XCTUnwrap(run.confirm(try XCTUnwrap(run.confirmation)))
        try await lab.wait()
        await run.show(.overview)?.value
        await run.show(.containers)?.value
        XCTAssertTrue(run.executing)
        run.propose(.containers(.restart, [item]))
        XCTAssertNil(run.confirmation)
        await lab.release()
        await job.value
        let sent = await lab.sent
        XCTAssertEqual(sent, ["ContainerRestart/docker:1"])
        XCTAssertFalse(run.executing)
        try await clean(access)
    }

    func testSlowFirstRefreshCannotUnlockBeforeSecondInventory() async throws {
        let lab = ControlLab(.delayedRefresh)
        let (access, run, item) = try await ready(lab)
        run.propose(.containers(.restart, [item]))
        let job = try XCTUnwrap(run.confirm(try XCTUnwrap(run.confirmation)))
        try await lab.wait()
        try await Task.sleep(for: .milliseconds(2100))
        XCTAssertTrue(run.executing)
        await lab.release()
        await job.value
        let names = await lab.names
        XCTAssertEqual(names.filter { $0 == "Containers" }.count, 3)
        XCTAssertEqual(names.filter { $0 == "ContainerRestart" }.count, 1)
        XCTAssertFalse(run.executing)
        try await clean(access)
    }

    func testDockerRulesAndMutationReplies() throws {
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        for (phase, allowed) in [(Overview.Service.State.running, [DockerAction.stop, .restart, .pause, .update]),
                                 (.stopped, [.start, .update]), (.paused, [.stop, .resume, .update]), (.unknown, [.update])] {
            let item = Overview.Service(id: "docker:one", name: "One", state: phase, update: true)
            XCTAssertEqual(DockerAction.allCases.filter { $0.applies(to: item) }, allowed)
            for kind in allowed {
                let action = ServerAction.containers(kind, [item])
                XCTAssertEqual(action.needsConfirmation, [.stop, .restart, .update].contains(kind))
                let request = try action.request(for: endpoint, key: "synthetic")
                let json = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
                XCTAssertEqual(json?["query"] as? String, "mutation \(kind.rawValue) ($id: PrefixedID!) { docker { \(kind.field)(id: $id) { id } } }")
                XCTAssertEqual(json?["variables"] as? [String: String], ["id": item.id])
                let data = Data(#"{"data":{"docker":{"\#(kind.field)":{"id":"docker:one"}}}}"#.utf8)
                try action.validate(ServerReply(url: endpoint.url, status: 200, mime: "application/json", data: data), endpoint: endpoint)
            }
        }
        let one = Overview.Service(id: "docker:1", name: "one", state: .running, update: true)
        let two = Overview.Service(id: "docker:2", name: "two", state: .running, update: true)
        let all = ServerAction.updateAll([one, two])
        XCTAssertTrue(all.needsConfirmation)
        XCTAssertTrue(all.matches([two, one]))
        XCTAssertFalse(all.matches([one]))
        XCTAssertFalse(ServerAction.updateAll([one]).matches([one, two]))
        XCTAssertFalse(ServerAction.checkForUpdates.needsConfirmation)
        func reply(_ data: String) -> ServerReply {
            ServerReply(url: endpoint.url, status: 200, mime: "application/json", data: Data(data.utf8))
        }
        try all.validate(reply(#"{"data":{"docker":{"updateAllContainers":[{"id":"a"},{"id":"b"}]}}}"#), endpoint: endpoint)
        XCTAssertThrowsError(try all.validate(reply(#"{"data":{"docker":{"updateAllContainers":[]}}}"#), endpoint: endpoint))
        for rows in [#"[{"id":"a"}]"#, #"[{"id":"a"},{"id":"a"}]"#, #"[{"id":"a"},{"id":"b"},{"id":"c"}]"#] {
            XCTAssertThrowsError(try all.validate(reply(#"{"data":{"docker":{"updateAllContainers":\#(rows)}}}"#), endpoint: endpoint))
        }
        try ServerAction.checkForUpdates.validate(reply(#"{"data":{"refreshDockerDigests":true}}"#), endpoint: endpoint)
        XCTAssertThrowsError(try ServerAction.checkForUpdates.validate(reply(#"{"data":{"refreshDockerDigests":false}}"#), endpoint: endpoint))
    }

    func testLostFreshnessDuringInventoryCannotBeUndoneByAnotherPoll() async throws {
        let lab = ControlLab(.slow)
        let (access, run, item) = try await ready(lab)
        run.propose(.containers(.restart, [item]))
        let job = try XCTUnwrap(run.confirm(try XCTUnwrap(run.confirmation)))
        try await lab.wait()
        access.acceptUpdate(run.id, value: nil, stale: true)
        access.acceptUpdate(run.id, value: access.value, stale: false)
        await lab.release()
        await job.value
        let sent = await lab.sent
        XCTAssertTrue(sent.isEmpty)
        try await clean(access)
    }

    func testLostFreshnessInvalidatesApprovalEvenAfterRecovery() async throws {
        let lab = ControlLab(.none)
        let (access, run, item) = try await ready(lab)
        run.propose(.containers(.restart, [item]))
        let old = try XCTUnwrap(run.confirmation)
        access.acceptUpdate(run.id, value: nil, stale: true)
        XCTAssertNil(run.confirmation)
        access.acceptUpdate(run.id, value: access.value, stale: false)
        XCTAssertNil(run.confirm(old))
        try await clean(access)
    }

    func testCannotActOnStaleDataWrongStateOrDuplicates() async throws {
        let lab = ControlLab(.none)
        let (access, run, item) = try await ready(lab)
        for command in [ServerAction.containers(.start, [item]), .containers(.restart, [item, item]), .containers(.pause, [])] {
            XCTAssertNil(run.propose(command))
            XCTAssertNil(run.confirmation)
        }
        access.acceptUpdate(run.id, value: nil, stale: true)
        XCTAssertNil(run.propose(.containers(.restart, [item])))
        XCTAssertNil(run.confirmation)
        let sent = await lab.names
        XCTAssertTrue(sent.isEmpty)
        try await clean(access)
    }
}
#endif
