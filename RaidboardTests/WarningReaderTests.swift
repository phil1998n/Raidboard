// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

private actor WarningAPI {
    enum Mode: CaseIterable { case ok, wrongPin, otherID, viewer, changedRoute, redirected, duplicate, archive, partial }
    let mode: Mode
    private(set) var operations = [String]()
    let signal: @Sendable () -> Void
    init(_ mode: Mode, signal: @escaping @Sendable () -> Void) { self.mode = mode; self.signal = signal }

    func probe(_ endpoint: ServerEndpoint, _ pin: ServerCertificate?) async throws -> ProbeResult {
        guard endpoint.url.host == "lab.invalid", endpoint.url.scheme == "https" else { throw ReadFailure.identity }
        let cert = ServerCertificate(endpoint: endpoint,
            fingerprint: Array(repeating: mode == .wrongPin ? "CD" : "AB", count: 32).joined(separator: ":"),
            expiry: .distantFuture, system: true)
        return .ready(VerifiedServer(certificate: cert, transfer: query))
    }

    private func query(_ request: URLRequest) async throws -> ServerReply {
        guard let url = request.url, url.absoluteString == "https://lab.invalid/graphql",
              let data = request.httpBody, let fields = try JSONSerialization.jsonObject(with: data) as? [String:Any],
              let op = fields["operationName"] as? String,
              let query = fields["query"] as? String, query.hasPrefix("query "),
              request.value(forHTTPHeaderField: "x-api-key") != nil else { throw ReadFailure.invalid }
        operations.append(op)
        let result: String
        switch op {
        case "Identity":
            let id = mode == .otherID ? "other" : "info:local"
            result = #"{"info":{"id":"\#(id)","os":{"hostname":"Test Lab"},"versions":{"core":{"unraid":"7.2.0"}}}}"#
        case "Me":
            result = mode == .viewer
                ? #"{"me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]}]}}"#
                : #"{"me":{"roles":["ADMIN"]}}"#
            if mode == .changedRoute { signal() }
        case "NotificationList":
            guard let vars = fields["variables"] as? [String:Any], vars["type"] as? String == "UNREAD",
                  vars["limit"] as? Int == 50 else { throw ReadFailure.invalid }
            let kind = mode == .archive ? "ARCHIVE" : "UNREAD"
            let item = #"{"id":"one","type":"\#(kind)","importance":"ALERT","subject":"","title":"","description":""}"#
            let other = mode == .duplicate ? item : #"{"id":"two","type":"UNREAD","importance":"INFO","subject":"","title":"","description":""}"#
            result = #"{"notifications":{"list":[\#(item),\#(other)]}}"#
        default: throw ReadFailure.invalid
        }
        let error = mode == .partial && op == "NotificationList" ? #","errors":[{"message":"missing"}]"# : ""
        let destination = mode == .redirected ? URL(string: "https://other.invalid/graphql")! : url
        return .init(url: destination, status: 200, mime: "application/json", data: Data("{\"data\":\(result)\(error)}".utf8))
    }
}

extension ConnectedToolsTests {
    func testReadOnlyWarningRouteCertificateAccountAndPageChecks() async throws {
        let server = try await environment(ChannelFixture([1])).target.server
        for mode in WarningAPI.Mode.allCases {
            let path = ServerPathWatch(source: ServerPathWatch.immediate, onLoss: {})
            let api = WarningAPI(mode, signal: path.signal)
            let source = ServerExtras(target: try ReadingTarget(server), watch: path, store: vault, probe: api.probe)
            do {
                let rows = try await source.unreadWarnings()
                XCTAssertEqual(mode, .ok)
                XCTAssertEqual(rows.map(\.id), ["one"])
            } catch { XCTAssertNotEqual(mode, .ok) }
            let calls = await api.operations
            switch mode {
            case .wrongPin: XCTAssertTrue(calls.isEmpty)
            case .otherID, .redirected: XCTAssertEqual(calls, ["Identity"])
            case .viewer, .changedRoute: XCTAssertEqual(calls, ["Identity","Me"])
            default: XCTAssertEqual(calls, ["Identity","Me","NotificationList"])
            }
        }
        let api = WarningAPI(.ok, signal: {})
        let reader = WarningReader(store: vault, source: { _ in ServerPathWatch.immediate }, probe: api.probe)
        let rows = try await reader.read(server)
        XCTAssertEqual(rows.map(\.id), ["one"])
        do { _ = try await reader.read(server.renewed()); XCTFail() } catch {}
        let calls = await api.operations
        XCTAssertEqual(calls, ["Identity","Me","NotificationList"])
    }
}
