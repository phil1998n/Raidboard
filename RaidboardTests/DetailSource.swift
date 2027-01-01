// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
actor DetailSource {
    let body: String?
    let replace: String
    let hold: Bool
    var calls: [String] = []
    private var gate: CheckedContinuation<Void, Never>?

    init(_ body: String? = nil, replace: String = "ContainerSizes", hold: Bool = false) {
        self.body = body
        self.replace = replace
        self.hold = hold
    }

    func wait() async {
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while gate == nil && ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertNotNil(gate)
    }
    func release() { gate?.resume(); gate = nil }

    func probe(_ target: ServerEndpoint, _ expected: ServerCertificate?) async throws -> ProbeResult {
        calls.append("probe")
        guard case .ready(let channel) = try await SimulatorServer.probe(target, expected: expected) else {
            throw ReadFailure.invalid
        }
        return .ready(VerifiedServer(certificate: channel.certificate, transfer: transfer))
    }

    func transfer(_ request: URLRequest) async throws -> ServerReply {
        let fields = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
        let op = fields?["operationName"] as? String ?? ""
        calls.append(op)
        if op == "ContainerSizes" {
            XCTAssertEqual(fields?["query"] as? String, "query ContainerSizes { docker { id containers { id sizeRootFs sizeRw sizeLog } } }")
            XCTAssertEqual((fields?["variables"] as? [String: Any])?.count, 0)
        }
        if hold && op == replace { await withCheckedContinuation { gate = $0 } }
        let reply = try await SimulatorServer.reply(request)
        guard let body, op == replace else { return reply }
        return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(body.utf8))
    }
}
#endif
