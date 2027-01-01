// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
private actor ExtensionFixture {
    enum Mode { case ok, stale, unavailable, denied, foreign, badHistory }
    let mode: Mode
    let cert: ServerCertificate
    var names = [String]()
    init(_ mode: Mode, _ cert: ServerCertificate) { self.mode = mode; self.cert = cert }
    func probe(_ endpoint: ServerEndpoint, _ pin: ServerCertificate?) -> ProbeResult {
        .ready(VerifiedServer(certificate: cert, transfer: respond))
    }
    func respond(_ request: URLRequest) async throws -> ServerReply {
        guard request.url == cert.endpoint.url, request.value(forHTTPHeaderField: "x-api-key") == "synthetic",
              let raw = request.httpBody, let payload = try JSONSerialization.jsonObject(with: raw) as? [String:Any],
              let op = payload["operationName"] as? String, let query = payload["query"] as? String,
              query.hasPrefix("query ") else { throw ReadFailure.invalid }
        names.append(op)
        let values: [String: Any]
        switch op {
        case "Identity": return try await SimulatorServer.reply(request)
        case "Me":
            if mode == .denied { return try await SimulatorServer.reply(request) }
            values = ["me":["roles":["ADMIN"]]]
        case "WakeInterfaces":
            guard query.contains("macAddress") else { throw ReadFailure.invalid }
            values = ["info":["id":"info:local","networkInterfaces":[["name":"eth0","macAddress":"021020304050"]]]]
        case "Plugins": values = ["installedUnraidPlugins": mode == .unavailable ? [] : ["raidboard.plg"]]
        case "LastLogLine":
            guard let file = (payload["variables"] as? [String:String])?["file"] else { throw ReadFailure.invalid }
            names.append(file)
            let object: [String:Any]
            if file == "raidboard.json" {
                object = ["schema":1,"version":"test","time":mode == .stale ? 10 : 1_800_000_000,"interval":60,
                          "features":["fans":["state":"ok"],"gpu":["state":"off"],"history":["state":"ok"]],
                          "fans":[["name":"fan","rpm":530],["name":"bad","rpm":-1],["rpm":"unreadable"]],
                          "gpu":[["name":"old","asleep":true]]]
            } else if file == "raidboard-day.json" {
                object = ["schema":1,"step":300,"start":1_800_000_000 - 287*300,
                          "series":["cpu":Array(repeating: 12, count: 288)]]
            } else if file == "raidboard-week.json" && mode == .badHistory { throw ReadFailure.denied }
            else { object = [:] }
            values = ["logFile":["content":String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)]]
        default: throw ReadFailure.invalid
        }
        let url = mode == .foreign && op == "Plugins" ? URL(string:"https://other.invalid/graphql")! : cert.endpoint.url
        return ServerReply(url: url, status: 200, mime: "application/json",
                           data: try JSONSerialization.data(withJSONObject: ["data":values]))
    }
}

@MainActor
final class ServerExtrasTests: XCTestCase {
    let store = DeviceKeychain(profileNamespace: UUID())
    private func reader(_ mode: ExtensionFixture.Mode) async throws -> (ServerExtras, ExtensionFixture) {
        let cert = ServerCertificate(endpoint: try ServerEndpoint("https://lab.invalid"),
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
        let row = try SavedServer(name: "Profile", certificate: cert, identity: .init(id: "info:local", hostname: "Test Lab"))
        try await store.write(row, key: Data("synthetic".utf8), replacing: nil)
        let lab = ExtensionFixture(mode, cert)
        return (ServerExtras(target: try ReadingTarget(row), watch: ServerPathWatch(source: ServerPathWatch.immediate, onLoss: {}),
                             store: store, probe: { endpoint, pin in await lab.probe(endpoint, pin) }), lab)
    }
    override func tearDown() async throws {
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }
    func testPluginReadsExactFilesAndRejectsBadHardwareWithoutHidingOtherSeries() async throws {
        let (reader, lab) = try await reader(.ok)
        guard case .active(let values) = try await reader.plugin(now: 1_800_000_000) else { return XCTFail() }
        XCTAssertEqual(values.report.fans.map(\.rpm), [530])
        XCTAssertTrue(values.report.gpus.isEmpty)
        XCTAssertEqual(values.report.histories[.day]?.series["cpu"]?.count, 288)
        XCTAssertEqual(values.report.histories.count, 1)
        let calls = await lab.names
        XCTAssertEqual(calls, ["Identity","Me","Plugins","LastLogLine","raidboard.json","LastLogLine","raidboard-day.json",
                               "LastLogLine","raidboard-week.json","LastLogLine","raidboard-weeks.json"])
    }
    func testWakeReadsMACOnlyOnVerifiedProfile() async throws {
        let (reader, _) = try await reader(.ok)
        let plan = try await reader.wakeAddresses()
        XCTAssertEqual(plan.addresses.map(\.formatted), ["02:10:20:30:40:50"])
        reader.watch.signal()
        do { _ = try await reader.wakeAddresses(); XCTFail() } catch ReadFailure.connectionLost {}
    }
    func testStaleAndAbsentSkipHistory() async throws {
        for mode in [ExtensionFixture.Mode.stale, .unavailable] {
            let (api, lab) = try await reader(mode)
            guard case .state(let state) = try await api.plugin(now: 1_800_000_000) else { return XCTFail() }
            XCTAssertEqual(state, mode == .stale ? .stale : .absent)
            let calls = await lab.names
            XCTAssertEqual(calls.count, mode == .stale ? 5 : 3)
            try await store.removeProfile(api.target.server)
        }
    }
    func testTransportOrGrantFailureEvenInOptionalHistoryInvalidatesRead() async throws {
        for mode in [ExtensionFixture.Mode.foreign, .denied, .badHistory] {
            let (api, _) = try await reader(mode)
            do { _ = try await api.plugin(now: 1_800_000_000); XCTFail() }
            catch let failure as ReadFailure { XCTAssertEqual(failure, mode == .foreign ? .identity : .denied) }
            try await store.removeProfile(api.target.server)
        }
    }
}
#endif
