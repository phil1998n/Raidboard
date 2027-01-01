// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
import UIKit
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class ServerControlTests: XCTestCase {
    func testRichAndLegacyInventoryFollowAndroidFields() throws {
        for query in [ServerQuery.containers, .containersBasic] {
            let request = try query.request(for: ServerEndpoint("https://dashboard.invalid"), key: "synthetic")
            let fields = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            let text = try XCTUnwrap(fields?["query"] as? String)
            for field in ["status", "autoStart", "iconUrl", "webUiUrl", "isUpdateAvailable"] {
                XCTAssertEqual(text.contains(field), query == .containers || ["status", "autoStart"].contains(field), field)
            }
        }
    }

    func testMovingUptimeKeepsLogOpenButAChangedImageClosesIt() async throws {
        let store = DeviceKeychain(profileNamespace: UUID())
        let owner = ServerAccess(store: store)
        owner.select(try ServerEndpoint("https://dashboard.invalid"))
        await owner.check(SimulatorServer.probe)?.value
        owner.key = "synthetic"
        await owner.read(.save("North"))?.value
        let path = try XCTUnwrap(owner.path)
        await owner.startUpdates(path, area: .containers, probe: SimulatorServer.probe)?.value
        let run = try XCTUnwrap(owner.updatesID)
        let item = try XCTUnwrap(owner.value?.containers.first)
        owner.navigation[.containers] = [.container(item.id)]
        await owner.openLogs(path, item: item, probe: SimulatorServer.probe)?.value
        let id = try XCTUnwrap(owner.detail?.id)
        for replacement in ["Up 13 minutes", "new-image"] {
            let reader = try ServerReader(endpoint: ServerEndpoint("https://dashboard.invalid"), key: Data("synthetic".utf8)) { request in
                let reply = try await SimulatorServer.reply(request)
                let old = replacement == "new-image" ? "lab/image:v3" : "Up 12 minutes"
                let text = String(decoding: reply.data, as: UTF8.self).replacingOccurrences(of: old, with: replacement)
                return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(text.utf8))
            }
            owner.acceptUpdate(run, value: try await reader.read(), stale: false)
            if replacement == "new-image" { XCTAssertNil(owner.detail) }
            else {
                XCTAssertEqual(owner.detail?.id, id)
                await owner.refreshLogs(id, probe: SimulatorServer.probe)?.value
                XCTAssertNotNil(owner.detail?.logs)
            }
        }
        owner.reset()
        for profile in try await store.profiles() { try await store.removeProfile(profile) }
    }

    func testMissingVMNameFallsBackToStableIDWithoutDiscardingTheWholeList() async throws {
        let reader = try ServerReader(endpoint: ServerEndpoint("https://dashboard.invalid"),
                                      key: Data("synthetic".utf8)) { request in
            let reply = try await SimulatorServer.reply(request)
            let raw = String(decoding: reply.data, as: UTF8.self)
                .replacingOccurrences(of: #""Lab Guest""#, with: "null")
            return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(raw.utf8))
        }
        let value = try await reader.read()
        XCTAssertTrue(value.vmsAvailable)
        XCTAssertEqual(value.machines.first?.name, "vm:1")
    }

    func testProgramBrandSelectionAndBundledCredits() {
        XCTAssertEqual(ServiceBrand.all.count, 73)
        for brand in ServiceBrand.all {
            XCTAssertNotNil(UIImage(named: "Container_" + brand.name), brand.name)
        }
        XCTAssertEqual(ServiceBrand.find("Ubuntu 24.04", system: true)?.name, "ubuntu")
        XCTAssertNil(ServiceBrand.find("Ubuntu 24.04"))
        XCTAssertNil(ServiceBrand.find("custom", image: "linuxserver/other:immich"))
        XCTAssertEqual(ServiceBrand.find("custom", image: "linuxserver/nginx-proxy-manager:23")?.name, "nginxproxymanager")
        XCTAssertNotNil(Bundle.main.url(forResource: "ProgramLogos", withExtension: "txt"))
    }

    func testEveryVMCommandRequiresExactBooleanAndCorrectPowerState() throws {
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        for (phase, expected) in [(Overview.Service.State.stopped,[VMAction.start]), (.crashed,[.start]),
                                  (.paused,[.resume,.forceStop]), (.running,[.stop,.pause,.restart,.forceStop]), (.unknown,[])] {
            let item = Overview.Service(id: "vm:1", name: "One", state: phase, update: false)
            XCTAssertEqual(VMAction.allCases.filter { $0.applies(to: item) }, expected)
            for kind in expected {
                let action = ServerAction.vm(kind, item)
                let request = try action.request(for: endpoint, key: "synthetic")
                let json = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
                XCTAssertEqual(json?["query"] as? String, "mutation \(kind.rawValue) ($id: PrefixedID!) { vm { \(kind.field)(id: $id) } }")
                XCTAssertEqual(json?["variables"] as? [String: String], ["id": item.id])
                XCTAssertEqual(action.needsConfirmation, [.stop, .restart, .forceStop].contains(kind))
                for flag in ["true", "false", "1", "null"] {
                    let data = Data(#"{"data":{"vm":{"\#(kind.field)":\#(flag)}}}"#.utf8)
                    let reply = ServerReply(url: endpoint.url, status: 200, mime: "application/json", data: data)
                    if flag == "true" { try action.validate(reply, endpoint: endpoint) }
                    else { XCTAssertThrowsError(try action.validate(reply, endpoint: endpoint)) }
                }
            }
        }
    }

    func testArrayQueryIncludesEncryptionAndOngoingCheckIdentity() throws {
        let request = try ServerQuery.array.request(for: ServerEndpoint("https://dashboard.invalid"), key: "synthetic")
        let fields = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
        let text = try XCTUnwrap(fields?["query"] as? String)
        for field in ["fsType", "paused", "running", "device"] { XCTAssertTrue(text.contains(field), field) }
    }

    func testArchiveTargetsCannotBeRetypedReusedOrSilentlyExpanded() throws {
        func item(_ id: String, _ type: String = "UNREAD", subject: String = "Lab") -> Notice {
            Notice(id: id, title: "Test", subject: subject, description: "Local", importance: "ALERT", type: type, timestamp: nil)
        }
        let one = item("a")
        let two = item("b")
        let single = ServerAction.archive(one)
        let all = ServerAction.archiveAll([one, two])
        XCTAssertFalse(single.needsConfirmation)
        XCTAssertTrue(all.needsConfirmation)
        XCTAssertTrue(single.matchesUnread([one, two]))
        XCTAssertTrue(all.matchesUnread([two, one]))
        XCTAssertFalse(single.matchesUnread([item("a", "ARCHIVE")]))
        XCTAssertFalse(single.matchesUnread([item("a", subject: "Replaced")]))
        XCTAssertFalse(single.matchesUnread([one, one]))
        XCTAssertFalse(all.matchesUnread([one, two, item("c")]))
        XCTAssertFalse(all.matchesUnread([one]))
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        for (command, good, bad) in [
            (single, #"{"data":{"archiveNotification":{"id":"a"}}}"#, #"{"data":{"archiveNotification":{"id":"b"}}}"#),
            (all, #"{"data":{"archiveAll":{"unread":{"total":0}}}}"#, #"{"data":{"archiveAll":{"unread":{"total":2}}}}"#)
        ] {
            func reply(_ data: String) -> ServerReply {
                ServerReply(url: endpoint.url, status: 200, mime: "application/json", data: Data(data.utf8))
            }
            try command.validate(reply(good), endpoint: endpoint)
            XCTAssertThrowsError(try command.validate(reply(bad), endpoint: endpoint))
        }
    }

    func testCpuChannelsUseChipNamesAndExcludeFansVoltageAndDisks() throws {
        func sensor(_ channel: String, _ name: String, _ type: String) throws -> Double? {
            let raw = Data(#"{"metrics":{"temperature":{"sensors":[{"id":"chip:label:\#(channel)","name":"\#(name)","type":"\#(type)","current":{"value":68,"unit":"CELSIUS","status":"WARNING"}}]}}}"#.utf8)
            return try JSONDecoder().decode(Sensors.self, from: raw).cpuCelsius
        }
        for name in ["k10temp-pci", "zenpower", "coretemp-isa", "CPU edge"] {
            XCTAssertEqual(try sensor("temp1_input",name,"OTHER"),68)
        }
        for channel in ["fan1_input","in0_input","power1_input"] {
            XCTAssertNil(try sensor(channel, "CPU", "CPU_PACKAGE"))
        }
        XCTAssertNil(try sensor("temp2_input", "CPU", "NVME"))
        let endpoint = try ServerEndpoint("https://dashboard.invalid")
        for (kind, needed) in [(ServerQuery.temperatures, ["id name type", "unit status"]), (.system, ["uptime"])] {
            let request = try kind.request(for: endpoint, key: "synthetic")
            let fields = try JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any]
            let text = try XCTUnwrap(fields?["query"] as? String)
            for field in needed { XCTAssertTrue(text.contains(field), field) }
        }
    }

    func testWebLinksRejectCredentialsNonHTTPAndOtherApplications() {
        for input in ["file:///tmp/notes", "javascript:void(0)", "https://a@notes.invalid", "http://", "https://notes.invalid:99000/"] {
            XCTAssertNil(ServicesReply.Docker.Container.webAddress(input))
        }
        XCTAssertEqual(ServicesReply.Docker.Container.webAddress("https://notes.invalid:8443/path")?.port, 8443)
    }
}

#endif
