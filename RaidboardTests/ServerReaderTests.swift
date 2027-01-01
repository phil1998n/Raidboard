// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class ServerReaderTests: XCTestCase {
    func testVerifiedAccountKeepsScopedUpdatesWithoutGrantingExtraReads() throws {
        typealias Rule = Account.User.Rule
        let raw = Account(me: .init(roles: ["VIEWER"], permissions: [
            Rule(resource: "INFO", actions: ["READ_ANY"]),
            Rule(resource: "ARRAY", actions: ["READ_ANY", "UPDATE_OWN"]),
            Rule(resource: "VMS", actions: ["UPDATE_ANY"]),
            Rule(resource: "DOCKER", actions: ["READ_ANY"]),
            Rule(resource: "DOCKER", actions: ["UPDATE_ANY"]),
            Rule(resource: "NOTIFICATIONS", actions: ["READ_ANY", "UPDATE_ANY"])
        ]))
        let account = try raw.serverReadAccess()
        XCTAssertTrue(account.canRead("DOCKER"))
        XCTAssertFalse(account.canRead("VMS"))
        XCTAssertEqual(Set((account.me.permissions ?? []).filter { $0.actions.contains("UPDATE_ANY") }
            .map(\.resource)), ["DOCKER", "VMS", "NOTIFICATIONS"])
        XCTAssertThrowsError(try account.requireViewer())
    }

    func testAddressIsOneExplicitHTTPSAuthority() throws {
        for input in ["http://nas.invalid", "https:", "nas.invalid", "https://u@nas.invalid",
                      "https://nas.invalid@other.invalid", "https://nas.invalid:0", "https://nas.invalid:65536",
                      "https://nas.invalid:", "https://nas.invalid:00443", "https://nas.invalid#",
                      "https://nas.invalid?", "https://nas.invalid/%2f", "https://nas.invalid/graphql",
                      "https://nas.invalid\\other", "https://nas.invalid\n", "https://bad..invalid",
                      "https://-bad.invalid", "https://%61.invalid", "https://[::1", "https://1.2.3",
                      "https://0177.0.0.1", "https://127.00.0.1", "https://0x7f.0.0.1", "https://0x7f000001", "https://2130706433", "https://1.2.3.999"] {
            XCTAssertThrowsError(try ServerEndpoint(input), input)
        }
        for input in ["nas.invalid", "nas.local:8443", "192.0.2.25", "[2001:db8::1]:444"] {
            let url = try ServerEndpoint("https://" + input + "/").url
            XCTAssertEqual(url.absoluteString, "https://" + input + "/graphql")
        }
    }

    func testHeaderInjectionEmptyAndBinarySecretsAreRefused() throws {
        for key in ["", " ", "s\n", "x\r\nother: value", "nul\u{0}l", "ä", String(repeating: "a", count: 8193)] {
            XCTAssertThrowsError(try ServerTrace().reader(key: key))
        }
    }

    func testRequestsAreBoundReadOnlyAndDoNotLoadExpensiveDetails() async throws {
        let trace = ServerTrace()
        let reader = try trace.reader()
        XCTAssertFalse(String(reflecting: reader).contains("test-value-only"))
        let view = try await reader.read()
        let calls = await trace.calls
        XCTAssertEqual(Array(calls.prefix(4)), ["Identity", "Me", "System", "Array"])
        XCTAssertTrue(calls.contains("Temperatures"))
        XCTAssertTrue(calls.contains("VirtualMachines"))
        XCTAssertTrue(calls.contains("Containers"))
        XCTAssertFalse(calls.contains("ContainersBasic"))
        XCTAssertFalse(calls.contains("ContainerSizes"))
        XCTAssertFalse(calls.contains("ContainerLogs"))
        XCTAssertFalse(calls.contains("ParityHistory"))
        XCTAssertEqual(view.name, "Lab")
        XCTAssertEqual(view.controlAreas, Set(ServerArea.allCases))
        XCTAssertEqual(view.free, 6144)
        XCTAssertEqual(view.containers.first?.name, "notes")
        XCTAssertEqual(view.machines.first?.name, "Guest")
        XCTAssertEqual(view.cpuCelsius, 45)
        XCTAssertNil(view.sampleUptimeDays)
        XCTAssertEqual(view.shares.items?.first?.free, 5120)
        XCTAssertEqual(view.unread.items?.count, 1)
        XCTAssertEqual(view.archived.items?.count, 0)
    }

    func testUnavailableSystemOrArrayCannotHideIndependentFirstReadings() async throws {
        for fault in [Fault.systemDown, .arrayDown, .bothDown] {
            let view = try await ServerTrace(fault).reader().read()
            XCTAssertEqual(view.cpu, fault == .arrayDown ? 34 : nil)
            XCTAssertEqual(view.free, fault == .systemDown ? 6144 : nil)
            XCTAssertEqual(view.name, "Lab")
            XCTAssertEqual(view.cpuCelsius, 45)
            XCTAssertEqual(view.containers.first?.name, "notes")
            XCTAssertEqual(view.machines.first?.name, "Guest")
            XCTAssertEqual(view.shares.items?.first?.free, 5120)
            XCTAssertEqual(view.unread.items?.count, 1)
        }
    }

    func testUsableQueryDataSurvivesOptionalResolverErrorButNeverAnAuthError() async throws {
        let view = try await ServerTrace(.partialService).reader().read()
        XCTAssertTrue(view.dockerAvailable)
        XCTAssertEqual(view.containers.first?.name, "worker")
        let denied = try await ServerTrace(.partialForbidden).reader().read()
        XCTAssertFalse(denied.canReadContainers)
        XCTAssertTrue(denied.containers.isEmpty)
        try await rejected(.partialUnauthorized, expected: .denied)
        try await rejected(.partialGrant, expected: .partial)
    }

    func testReplyFromAnotherEndpointOrDemoIsNeverAccepted() async throws {
        for fault in [Fault.redirect, .wrongURL, .fixture, .mixedSystem, .wrongID] {
            try await rejected(fault, expected: .identity)
        }
        for fault in [Fault.large, .html, .invalid] { try await rejected(fault, expected: .invalid) }
        try await rejected(.partial, expected: .partial)
        try await rejected(.oldOS, expected: .unsupported)
    }

    func testForbiddenAndExpiredKeysStopWithoutFallbackOrPartialData() async throws {
        for fault in [Fault.forbidden, .expired, .noRead, .revoked, .unauthorized] {
            let trace = try await rejected(fault, expected: .denied)
            let operations = await trace.calls
            XCTAssertFalse(operations.contains("ContainersBasic"))
            if fault == .noRead { XCTAssertEqual(operations, ["Identity", "Me"]) }
        }
    }

    func testRightsAndVersionGateSuppressRequests() async throws {
        let trace = ServerTrace(.limited)
        let view = try await trace.reader().read()
        let calls = await trace.calls
        XCTAssertEqual(calls, ["Identity", "Me", "System", "Array", "VirtualMachines"])
        XCTAssertFalse(view.canReadContainers)
        XCTAssertTrue(view.vmsAvailable)
        XCTAssertNil(view.cpuCelsius)
        XCTAssertEqual(view.shares, .unavailable(.denied))
        XCTAssertEqual(view.unread, .unavailable(.denied))
    }

    func testOptionalFailuresAreIsolatedAndBasicRetryRequiresSchemaError() async throws {
        for fault in [Fault.legacy, .dockerUnavailable, .malformedVM, .deniedDocker, .archiveConflict] {
            let trace = ServerTrace(fault)
            let view = try await trace.reader().read()
            let calls = await trace.calls
            XCTAssertEqual(calls.filter { $0 == "ContainersBasic" }.count, fault == .legacy ? 1 : 0)
            XCTAssertEqual(view.vmsAvailable, fault != .malformedVM)
            XCTAssertEqual(view.dockerAvailable, ![Fault.dockerUnavailable, .deniedDocker].contains(fault))
            if fault == .legacy { XCTAssertEqual(view.containers.first?.update, false) }
            if fault == .archiveConflict { XCTAssertEqual(view.archived, .unavailable(.invalid)) }
            XCTAssertEqual(view.free, 6144)
        }
    }

    func testServiceDenialsOverrideEarlierGrantsWithoutLosingIndependentSections() async throws {
        for fault in [Fault.deniedDocker, .deniedMachines, .deniedNetwork] {
            let view = try await ServerTrace(fault).reader().read()
            XCTAssertEqual(view.controlAreas.contains(.docker), fault != .deniedDocker)
            XCTAssertEqual(view.controlAreas.contains(.vms), fault != .deniedMachines)
            XCTAssertEqual(view.canReadContainers, fault != .deniedDocker)
            XCTAssertEqual(view.canReadLogs, fault != .deniedDocker)
            XCTAssertEqual(view.canReadVMs, fault != .deniedMachines)
            XCTAssertEqual(view.canReadNetwork, fault != .deniedNetwork)
            XCTAssertEqual(view.shares.items?.count, 1)
        }
    }

    func testNotificationDenialAppliesToBothListsAndStopsFurtherReads() async throws {
        for fault in [Fault.deniedInbox, .deniedArchive] {
            let trace = ServerTrace(fault)
            let view = try await trace.reader().read()
            let calls = await trace.calls
            XCTAssertEqual(calls.filter { $0 == "NotificationList" }.count, fault == .deniedInbox ? 1 : 2)
            XCTAssertFalse(view.controlAreas.contains(.notifications))
            XCTAssertEqual(view.unread, .unavailable(.denied))
            XCTAssertEqual(view.archived, .unavailable(.denied))
            XCTAssertTrue(view.vmsAvailable)
            XCTAssertEqual(view.shares.items?.count, 1)
        }
    }

    func testDashboardPrefersActiveAdapterToUnconfirmedLinkWithAddress() async throws {
        let view = try await ServerTrace(.uncertainAdapter).reader().read()
        XCTAssertEqual(view.interfaces?.items?.map(\.name), ["eth0", "eth2"])
        XCTAssertEqual(view.linkMbps, 1000)
    }

    func testNetworkIdentityAndAmbiguousSpeedCannotContaminateOverview() async throws {
        try await rejected(.networkIdentity, expected: .identity)
        let duplicate = try await ServerTrace(.duplicateAdapter).reader().read()
        XCTAssertNil(duplicate.linkMbps)
        XCTAssertTrue(duplicate.vmsAvailable)
        let view = try await ServerTrace(.physicalAdapter).reader().read()
        XCTAssertEqual(view.linkMbps, 1000)
    }

    #if DEBUG && targetEnvironment(simulator)
    func testDashboardFixtureContainsOnlyThisSnapshotWithoutSyntheticRates() async throws {
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        let reader = try ServerReader(endpoint: endpoint, key: Data("synthetic".utf8), send: SimulatorServer.reply)
        let view = try await reader.read()
        XCTAssertEqual(view.name, "Lab North")
        XCTAssertNil(view.sampleUptimeDays)
        XCTAssertEqual(view.free, 3_000_000_000_000)
        XCTAssertEqual(view.warnings.first?.name, "disk3")
        XCTAssertEqual(view.shares.items?.first?.rawName, "media")
        XCTAssertEqual(view.unread.items?.first?.description, "Laboratory event")
        XCTAssertEqual(view.interfaces?.items?.map(\.name), ["eth2"])
        XCTAssertNil(view.interfaces?.items?.first?.rates)
        XCTAssertEqual(view.linkMbps, 1000)
        XCTAssertEqual(view.battery, 82)
        XCTAssertEqual(view.containers.first?.image, "lab/image:v3")
        XCTAssertEqual(view.machines.first?.id, "vm:1")
        XCTAssertEqual(view.machines.first?.state, .stopped)
    }
    #endif

    func testKnownIdentityIsCheckedBeforeReadingPermissions() async throws {
        let trace = ServerTrace()
        let other = ServerReader.ServerIdentity(id: "info:old", hostname: "Lab")
        let reader = try trace.reader(expected: other)
        do { _ = try await reader.read(); XCTFail() }
        catch { XCTAssertEqual(error as? ReadFailure, .identity) }
        let calls = await trace.calls
        XCTAssertEqual(calls, ["Identity"])
    }

    func testOptionalCredentialAndTargetFailuresAreFatal() async throws {
        let trace = try await rejected(.issuerLost, expected: .tlsIssuer)
        let calls = await trace.calls
        XCTAssertEqual(calls.last, "Shares")
        try await rejected(.expiredShare, expected: .denied)
        try await rejected(.foreignArchive, expected: .identity)
    }

    func testDeadlineStopsNoncooperativeIdentityBeforeMe() async throws {
        let trace = ServerTrace(.late)
        let reader = try trace.reader(timeout: .milliseconds(50))
        do { _ = try await reader.read(); XCTFail() }
        catch { XCTAssertEqual(error as? ReadFailure, .unavailable) }
        await trace.release()
        let calls = await trace.calls
        XCTAssertEqual(calls, ["Identity"])
    }

    @MainActor func testSwitchWhileWaitingForVMsDiscardsOldProfileAndCancelsNextRead() async throws {
        let trace = ServerTrace(.blockedVM)
        let store = OverviewStore(reader: try trace.reader())
        let old = Task { [id = store.sessionID] in await store.reload(for: id) }
        for _ in 0..<200 {
            if await trace.blocked { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let paused = await trace.blocked
        XCTAssertTrue(paused)
        store.switchTo(DemoReader(profile: .studio))
        await store.reload(for: store.sessionID)
        await trace.release()
        await old.value
        let calls = await trace.calls
        XCTAssertEqual(calls.last, "VirtualMachines")
        guard case .ready(let value) = store.phase else { return XCTFail() }
        XCTAssertEqual(value.name, "Demo-Studio")
        XCTAssertNil(store.machineScope)
        XCTAssertNil(store.containerScope)
    }

    @discardableResult
    private func rejected(_ fault: Fault, expected: ReadFailure) async throws -> ServerTrace {
        let trace = ServerTrace(fault)
        let reader = try trace.reader()
        do { _ = try await reader.read(); XCTFail("Accepted \(fault)") }
        catch { XCTAssertEqual(error as? ReadFailure, expected, "\(fault)") }
        return trace
    }
}

private enum Fault {
    case none, redirect, wrongURL, fixture, mixedSystem, wrongID, large, html, invalid, partial, oldOS
    case forbidden, expired, noRead, revoked, unauthorized, limited, legacy, dockerUnavailable, deniedDocker
    case systemDown, arrayDown, bothDown, partialService, partialForbidden, partialUnauthorized, partialGrant
    case deniedInbox, deniedArchive, uncertainAdapter
    case deniedMachines, deniedNetwork, networkIdentity, duplicateAdapter, physicalAdapter
    case malformedVM, late, blockedVM, archiveConflict, expiredShare, foreignArchive, issuerLost
}

private actor ServerTrace {
    private let fault: Fault
    private(set) var calls: [String] = []
    private var gate: CheckedContinuation<Void, Never>?
    private var released = false
    var blocked: Bool { gate != nil }
    func release() { released = true; gate?.resume(); gate = nil }
    init(_ fault: Fault = .none) { self.fault = fault }

    nonisolated func reader(key: String = "test-value-only", expected: ServerReader.ServerIdentity? = nil,
                            timeout: Duration = .seconds(3)) throws -> ServerReader {
        let endpoint = try ServerEndpoint("https://lab.invalid:8443/")
        return try ServerReader(endpoint: endpoint, key: Data(key.utf8), expected: expected, timeout: timeout,
                                send: { try await self.receive($0) })
    }

    private func receive(_ request: URLRequest) async throws -> ServerReply {
        let url = try XCTUnwrap(request.url)
        XCTAssertEqual(url.absoluteString, "https://lab.invalid:8443/graphql")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "test-value-only")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let bytes = try XCTUnwrap(request.httpBody)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let doc = try XCTUnwrap(body["query"] as? String)
        let op = try XCTUnwrap(body["operationName"] as? String)
        XCTAssertTrue(doc.hasPrefix("query " + op))
        XCTAssertFalse(doc.contains("test-value-only") || doc.contains("mutation") || doc.contains("subscription"))
        XCTAssertFalse(doc.contains("fixtureProfile") || doc.contains("sampleUptimeDays"))
        calls.append(op)
        if !released && ((fault == .late && op == "Identity") || (fault == .blockedVM && op == "VirtualMachines")) {
            await withCheckedContinuation { gate = $0 }
        }
        func reply(_ text: String, status: Int = 200) -> ServerReply {
            ServerReply(url: fault == .wrongURL ? URL(string: "https://other.invalid/graphql")! : url,
                        status: status, mime: fault == .html ? "text/html" : "application/json", data: Data(text.utf8))
        }
        func data(_ text: String) -> ServerReply { reply(#"{"data":{\#(text)}}"#) }
        let host = op == "System" && fault == .mixedSystem ? "Other" : "Lab"
        let id = op == "System" && fault == .wrongID ? "other" : "info:1"
        let os = fault == .oldOS ? "7.1.9" : "7.3.1"
        let api = fault == .limited ? "4.37.5" : "4.37.6"
        let info = #""info":{"id":"\#(id)","os":{"hostname":"\#(host)"},"versions":{"core":{"unraid":"\#(os)","api":"\#(api)"}}}"#
        switch (op, fault) {
        case ("Identity", .redirect): return reply("{}", status: 307)
        case ("Identity", .fixture): return reply(#"{"data":{\#(info)},"extensions":{"fixtureProfile":"tower"}}"#)
        case ("Identity", .large): return reply(String(repeating: " ", count: 1_048_577) + #"{"data":{\#(info)}}"#)
        case ("Identity", .partial): return reply(#"{"data":{\#(info)},"errors":[{"message":"PRIVATE"}]}"#)
        case ("Identity", .invalid): return reply("<html>")
        case ("Identity", .forbidden): return reply("{}", status: 403)
        case ("Identity", _): return data(info)
        case ("Me", .partialGrant):
            return reply(#"{"data":{"me":{"roles":["ADMIN"]}},"errors":[{"message":"missing rules"}]}"#)
        case ("System", .systemDown), ("Array", .arrayDown), ("System", .bothDown), ("Array", .bothDown):
            return reply("{}", status: 503)
        case ("Containers", .partialService), ("Containers", .partialForbidden), ("Containers", .partialUnauthorized):
            let code = fault == .partialService ? "INTERNAL_SERVER_ERROR" :
                (fault == .partialForbidden ? "FORBIDDEN" : "UNAUTHENTICATED")
            return reply(#"{"data":{"docker":{"containers":[{"id":"docker:1","state":"RUNNING","names":["/worker"]}]}},"errors":[{"extensions":{"code":"\#(code)"}}]}"#)
        case ("Me", .expired): return reply("{}", status: 401)
        case ("Me", .noRead): return data(#""me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["UPDATE_ANY"]}]}"#)
        case ("Me", .limited):
            return data(#""me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]},{"resource":"VMS","actions":["READ_ANY"]},{"resource":"DOCKER","actions":["READ_OWN"]}]}"#)
        case ("Me", _): return data(#""me":{"roles":["ADMIN"]}"#)
        case ("System", _): return data(info + #","metrics":{"cpu":{"percentTotal":34}}"#)
        case ("Array", _):
            return data(#""array":{"state":"STARTED","capacity":{"kilobytes":{"total":"10","used":"4","free":"6"}},"parities":[],"disks":[],"caches":[],"parityCheckStatus":{"status":"NEVER_RUN"}}"#)
        case ("Temperatures", _):
            return data(#""metrics":{"temperature":{"sensors":[{"type":"CPU_PACKAGE","current":{"value":45,"unit":"CELSIUS"}}]}}"#)
        case ("Containers", .legacy): return reply(#"{"errors":[{"extensions":{"code":"GRAPHQL_VALIDATION_FAILED"}}]}"#, status: 400)
        case ("Containers", .dockerUnavailable): return reply("{}", status: 503)
        case ("Containers", .unauthorized): return reply(#"{"errors":[{"extensions":{"code":"UNAUTHORIZED"}}]}"#)
        case ("Containers", .revoked): return reply(#"{"errors":[{"extensions":{"code":"UNAUTHENTICATED"}}]}"#)
        case ("Containers", .deniedDocker): return reply(#"{"errors":[{"extensions":{"code":"FORBIDDEN"}}]}"#)
        case ("Containers", _), ("ContainersBasic", _):
            XCTAssertEqual(doc.contains("isUpdateAvailable"), op == "Containers")
            return data(#""docker":{"containers":[{"id":"docker:1","state":"RUNNING","names":["/notes"]}]}"#)
        case ("VirtualMachines", .deniedMachines), ("Network", .deniedNetwork):
            return reply(#"{"errors":[{"extensions":{"code":"FORBIDDEN"}}]}"#)
        case ("VirtualMachines", .malformedVM): return data(#""vms":{"domains":[{}]}"#)
        case ("VirtualMachines", _): return data(#""vms":{"domains":[{"id":"vm:1","state":"SHUTOFF","name":"Guest"}]}"#)
        case ("Network", .uncertainAdapter):
            return data(#""info":{"id":"info:1","networkInterfaces":[{"name":"eth0","speed":100,"ipAddress":"192.0.2.10"},{"name":"eth2","speed":1000}]},"metrics":{"network":[{"id":"net1","name":"eth0","bytesReceived":"50","bytesSent":"20"},{"id":"net2","name":"eth2","operstate":"up","bytesReceived":"51","bytesSent":"21"}]}"#)
        case ("Network", .networkIdentity), ("Network", .duplicateAdapter), ("Network", .physicalAdapter):
            let id = fault == .networkIdentity ? "info:other" : "info:1"
            let adapter = fault == .physicalAdapter ? "eth2" : "eth0"
            let extra = fault == .duplicateAdapter ? #",{"name":"eth0","speed":100}"# : ""
            return data(#""info":{"id":"\#(id)","networkInterfaces":[{"name":"\#(adapter)","speed":1000}\#(extra)]},"metrics":{"network":[{"id":"net1","name":"\#(adapter)","operstate":"up","bytesReceived":"50","bytesSent":"20"}]}"#)
        case ("Network", _): return data(#""info":{"id":"info:1","networkInterfaces":[]},"metrics":{"network":[]}"#)
        case ("Ups", _): return data(#""upsDevices":[]"#)
        case ("Shares", .issuerLost): throw ReadFailure.tlsIssuer
        case ("Shares", .expiredShare): return reply("{}", status: 401)
        case ("Shares", _): return data(#""shares":[{"id":"share:1","name":"Media","free":"5"}]"#)
        case ("NotificationList", _):
            let variables = try XCTUnwrap(body["variables"] as? [String: Any])
            let type = try XCTUnwrap(variables["type"] as? String)
            if (type == "UNREAD" && fault == .deniedInbox) || (type == "ARCHIVE" && fault == .deniedArchive) {
                return reply(#"{"errors":[{"extensions":{"code":"FORBIDDEN"}}]}"#)
            }
            if type == "ARCHIVE" && fault == .foreignArchive { return reply("{}", status: 301) }
            if type == "ARCHIVE" && fault != .archiveConflict { return data(#""notifications":{"list":[]}"#) }
            return data(#""notifications":{"list":[{"id":"n1","type":"\#(type)","title":"A","subject":"S","description":"D","importance":"ALERT"}]}"#)
        default: XCTFail("Unexpected operation \(op)"); return reply("{}", status: 500)
        }
    }
}
