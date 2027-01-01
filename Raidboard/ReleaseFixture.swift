// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


#if DEBUG && targetEnvironment(simulator)
import Foundation

/// A disconnected GraphQL and WebGUI pair for exercising the real power model.
enum ReleaseFixture {
    static var enabled: Bool {
        SimulatorServer.enabled && ProcessInfo.processInfo.arguments.contains("-RBReleaseWire")
    }

    static func probe(_ endpoint: ServerEndpoint, _ expected: ServerCertificate?) async throws -> ProbeResult {
        guard enabled, endpoint.url.host == "dashboard.invalid" else { throw ReadFailure.identity }
        let result = try await SimulatorServer.probe(endpoint, expected: expected)
        guard case .ready(let channel) = result else { return result }
        return .ready(VerifiedServer(certificate: channel.certificate, transfer: { request in
            guard request.url == endpoint.url, let body = request.httpBody,
                  let fields = try JSONSerialization.jsonObject(with: body) as? [String:Any] else { throw ReadFailure.invalid }
            guard fields["operationName"] as? String == "PowerCheck" else { return try await channel.transfer(request) }
            let status = ProcessInfo.processInfo.arguments.contains("-RBParityBusy") ? "RUNNING" : "COMPLETED"
            let data = """
            {"data":{"info":{"id":"info:lab","os":{"hostname":"Lab North"},"versions":{"core":{"unraid":"7.3.1"}}},
            "me":{"roles":["ADMIN"]},"array":{"state":"STARTED","parityCheckStatus":{"status":"\(status)",
            "running":null,"paused":null,"progress":0}}}}
            """
            return ServerReply(url: endpoint.url, status: 200, mime: "application/json", data: Data(data.utf8))
        }))
    }

    static func web(_ req: URLRequest) async throws -> PluginWeb.Reply {
        guard enabled, req.url?.host == "dashboard.invalid" else { throw ReadFailure.identity }
        switch req.url?.path {
        case "/login": return .init(status: 302, cookie: "unraid_lab=one; Path=/", data: Data())
        case "/Tools": return .init(status: 200, cookie: nil, data: Data("csrf_token = 'abc'".utf8))
        case "/webGui/include/Boot.php":
            guard req.httpBody == Data("cmd=reboot&csrf_token=abc".utf8) else { throw ReadFailure.invalid }
            return .init(status: 200, cookie: nil, data: Data(#"<body onload="reboot_now()">"#.utf8))
        case "/logout": return .init(status: 302, cookie: nil, data: Data())
        default: throw ReadFailure.invalid
        }
    }
}
#endif
