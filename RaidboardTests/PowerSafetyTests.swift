// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import XCTest
@testable import Raidboard

private actor PowerLab {
    enum Mode { case ok, lost, wrongAnswer, foreign, changedIdentity, denied, active, paused, missing, viewOnly, rerouted }
    let mode: Mode
    let cert: ServerCertificate
    let path = ServerPathWatch(source: ServerPathWatch.immediate, onLoss: {})
    private var checks = 0
    private(set) var commands = [String]()

    init(_ mode: Mode, _ endpoint: ServerEndpoint) {
        self.mode = mode
        cert = ServerCertificate(endpoint: endpoint,
            fingerprint: Array(repeating: "AB", count: 32).joined(separator: ":"), expiry: .distantFuture, system: true)
    }

    nonisolated func source(_ env: ToolEnvironment) -> ServerExtras {
        ServerExtras(target: env.target, watch: path, store: env.vault, probe: { [self] _, _ in
            .ready(VerifiedServer(certificate: cert, transfer: query))
        })
    }

    func query(_ request: URLRequest) async throws -> ServerReply {
        guard request.url == cert.endpoint.url,
              let form = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String:Any],
              let op = form["operationName"] as? String else { throw ReadFailure.invalid }
        let info = #""info":{"id":"info:local","os":{"hostname":"Test Lab"},"versions":{"core":{"unraid":"7.2.0"}}}"#
        let admin = #""me":{"roles":["ADMIN"]}"#
        let payload: String
        var url = cert.endpoint.url
        switch op {
        case "Identity": payload = info
        case "Me": payload = admin
        case "PowerCheck":
            checks += 1
            var value = info + "," + admin + #","array":{"state":"STARTED","parityCheckStatus":{"status":"COMPLETED","running":null,"paused":null,"progress":0}}"#
            if checks == 3 {
                switch mode {
                case .active: value = value.replacingOccurrences(of: "COMPLETED", with: "RUNNING")
                case .paused: value = value.replacingOccurrences(of: "COMPLETED", with: "PAUSED")
                case .missing: value = value.replacingOccurrences(of: "STARTED", with: "UNKNOWN")
                case .foreign: url = URL(string: "https://foreign.invalid/graphql")!
                case .changedIdentity: value = value.replacingOccurrences(of: "Test Lab", with: "Other")
                case .denied: value = value.replacingOccurrences(of: "ADMIN", with: "VIEWER")
                case .viewOnly: UserDefaults.standard.set(true, forKey: "server.viewOnly")
                case .rerouted: path.signal()
                default: break
                }
            }
            payload = value
        default: throw ReadFailure.invalid
        }
        return ServerReply(url: url, status: 200, mime: "application/json", data: Data("{\"data\":{\(payload)}}".utf8))
    }

    func send(_ request: URLRequest) async throws -> PluginWeb.Reply {
        guard request.url?.host == "lab.invalid", request.url?.scheme == "https",
              request.value(forHTTPHeaderField: "x-api-key") == nil else { throw ReadFailure.identity }
        switch request.url?.path {
        case "/login": return .init(status: 302, cookie: "unraid_lab=one; Path=/", data: Data())
        case "/Tools": return .init(status: 200, cookie: nil, data: Data("csrf_token = 'abc'".utf8))
        case "/logout": return .init(status: 302, cookie: nil, data: Data())
        case "/webGui/include/Boot.php":
            guard request.httpMethod == "POST", request.value(forHTTPHeaderField: "Cookie") == "unraid_lab=one"
            else { throw ReadFailure.invalid }
            let form = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            commands.append(form)
            if mode == .lost { throw ReadFailure.connectionLost }
            let cmd = form.hasPrefix("cmd=reboot&") && mode != .wrongAnswer ? "reboot" : "shutdown"
            return .init(status: 200, cookie: nil, data: Data("<body onload=\"\(cmd)_now()\">".utf8))
        default: throw ReadFailure.invalid
        }
    }
}

extension ConnectedToolsTests {
    func testPowerGuardRejectsStaleUnknownAndConflictingReadings() async throws {
        let saved = try await environment(ChannelFixture([1])).target.server
        let text = """
        {"info":{"id":"info:local","os":{"hostname":"Test Lab"},"versions":{"core":{"unraid":"7.4.1"}}},
         "me":{"roles":["ADMIN"]},"array":{"state":"STOPPED","parityCheckStatus":{"status":"COMPLETED","progress":0,"running":false,"paused":false}}}
        """
        func check(_ input: String, _ age: Int = 0) throws {
            let item = try JSONDecoder().decode(PowerSnapshot.self, from: Data(input.utf8))
            _ = try item.validate(saved, started: .now - .seconds(age))
        }
        try check(text)
        XCTAssertThrowsError(try check(text, 6))
        for (old, new) in [("7.4.1","7.4.2"),("STOPPED","STARTING"),("COMPLETED","NEVER_RUN"),
                           ("COMPLETED","UNKNOWN"),("COMPLETED","PAUSED"),("false","true"),("progress\":0","progress\":20")] {
            XCTAssertThrowsError(try check(text.replacingOccurrences(of: old, with: new)))
        }
    }

    func testPowerChecksAgainAfterLoginAndNeverRepeatsOnLostReply() async throws {
        let prior = UserDefaults.standard.object(forKey: "server.viewOnly")
        defer { UserDefaults.standard.set(prior, forKey: "server.viewOnly") }
        let env = try await environment(ChannelFixture([1]))
        for mode in [PowerLab.Mode.ok, .lost, .wrongAnswer, .active, .paused, .missing, .foreign, .denied,
                     .changedIdentity, .rerouted, .viewOnly] {
            UserDefaults.standard.set(false, forKey: "server.viewOnly")
            let lab = PowerLab(mode, env.target.endpoint)
            let model = WebPower(.restart, source: lab.source(env), approve: { true }, transfer: lab.send)
            model.signIn(password: UUID().uuidString)
            model.connect()
            try await waitUntil { model.stage == .login(rejected: false) }
            model.signIn(password: UUID().uuidString)
            model.signIn(password: UUID().uuidString)
            try await waitUntil { model.stage != .connecting }
            if mode == .ok { XCTAssertEqual(model.stage, .open) }
            else if case .failed = model.stage {} else { XCTFail() }
            if mode == .lost || mode == .wrongAnswer {
                XCTAssertTrue(model.uncertain)
                model.connect()
                XCTAssertNotEqual(model.stage, .connecting)
            }
            let commands = await lab.commands
            XCTAssertEqual(commands, [.ok,.lost,.wrongAnswer].contains(mode) ? ["cmd=reboot&csrf_token=abc"] : [])
        }
    }

    func testPowerRequiresApprovalAndCancelsWhenClosed() async throws {
        let env = try await environment(ChannelFixture([1]))
        let lab = PowerLab(.ok, env.target.endpoint)
        for allowed in [false,true] {
            let model = WebPower(.shutDown, source: lab.source(env), approve: { allowed }, transfer: lab.send)
            model.connect()
            try await waitUntil { model.stage != .connecting }
            if allowed { XCTAssertEqual(model.stage, .login(rejected: false)) }
            else if case .failed = model.stage {} else { XCTFail() }
            model.close()
            model.signIn(password: UUID().uuidString)
            model.connect()
            XCTAssertEqual(model.stage, .ended(noShell: false))
        }
        let before = await lab.commands
        XCTAssertTrue(before.isEmpty)
        let model = WebPower(.shutDown, source: lab.source(env), approve: { true }, transfer: lab.send)
        model.connect()
        try await waitUntil { model.stage == .login(rejected: false) }
        model.signIn(password: UUID().uuidString)
        try await waitUntil { model.stage == .open }
        let after = await lab.commands
        XCTAssertEqual(after, ["cmd=shutdown&csrf_token=abc"])
    }
}
