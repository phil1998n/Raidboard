// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation

private final class PluginTLS: NSObject, URLSessionTaskDelegate {
    private let certificate: ServerCertificate
    init(_ certificate: ServerCertificate) { self.certificate = certificate }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard let trust = WebBoundary.trust(challenge, certificate: certificate) else {
            return (.cancelAuthenticationChallenge, nil)
        }
        return (.useCredential, URLCredential(trust: trust))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        await urlSession(session, didReceive: challenge)
    }
}

/// One login, one allowed change, no redirect, credential store or cookie jar.
struct PluginWeb: Sendable {
    struct Reply: Sendable {
        let status: Int
        let cookie: String?
        let data: Data
    }
    typealias Transfer = @Sendable (URLRequest) async throws -> Reply
    let certificate: ServerCertificate
    let check: @Sendable () async throws -> Void

    enum Command: Sendable {
        case plugin(PluginChange)
        case power(ServerPower, verify: @Sendable () async throws -> ContinuousClock.Instant)
    }

    func submit(_ change: PluginChange, password: Data) async throws {
        try await perform(.plugin(change), password: password)
    }

    func perform(_ command: Command, password: Data) async throws {
        let session = URLSession(configuration: HTTPSReadTransport.configuration(),
                                 delegate: PluginTLS(certificate), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        try await perform(command, password: password) { request in
            let (stream, response) = try await session.bytes(for: request)
            guard response.url == request.url, let http = response as? HTTPURLResponse else { throw ReadFailure.identity }
            let limit = 4 * 1024 * 1024
            guard response.expectedContentLength <= limit else { throw ReadFailure.invalid }
            var body = Data()
            for try await byte in stream {
                guard body.count < limit else { throw ReadFailure.invalid }
                body.append(byte)
            }
            return Reply(status: http.statusCode, cookie: http.value(forHTTPHeaderField: "Set-Cookie"), data: body)
        }
    }

    private func escape(_ bytes: Data) -> Data {
        let digits = Array("0123456789ABCDEF".utf8)
        var data = Data()
        for b in bytes {
            switch b {
            case 45, 46, 48...57, 65...90, 95, 97...122: data.append(b)
            default: data.append(contentsOf: [37, digits[Int(b >> 4)], digits[Int(b & 15)]])
            }
        }
        return data
    }

    func submit(_ change: PluginChange, password: Data, transfer: Transfer) async throws {
        try await perform(.plugin(change), password: password, transfer: transfer)
    }

    func perform(_ command: Command, password: Data, transfer: Transfer) async throws {
        func send(_ path: String, _ body: Data? = nil, cookie: String? = nil,
                  deadline: ContinuousClock.Instant? = nil) async throws -> Reply {
            try Task.checkCancellation()
            try await check()
            guard !ToolEnvironment.viewOnly, certificate.expiry > Date(),
                  var url = URLComponents(url: certificate.endpoint.url, resolvingAgainstBaseURL: false),
                  url.scheme == "https", url.user == nil, url.password == nil else { throw ReadFailure.denied }
            url.path = path
            url.query = nil
            url.fragment = nil
            guard let endpoint = url.url else { throw ReadFailure.invalid }
            var request = URLRequest(url: endpoint)
            request.httpShouldHandleCookies = false
            request.setValue(cookie, forHTTPHeaderField: "Cookie")
            if let body {
                request.httpMethod = "POST"
                request.httpBody = body
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            }
            try Task.checkCancellation()
            if let deadline {
                guard ContinuousClock.now < deadline, !ToolEnvironment.viewOnly else { throw ReadFailure.denied }
                do { return try await transfer(request) }
                catch { throw PowerFailure.uncertain }
            }
            return try await transfer(request)
        }

        guard (1...4096).contains(password.count), !password.contains(0) else { throw ReadFailure.invalid }
        var form = Data("username=root&password=".utf8)
        form.append(escape(password))
        defer { form.resetBytes(in: form.startIndex..<form.endIndex) }
        let login = try await send("/login", form)
        if login.status == 200, String(decoding: login.data, as: UTF8.self).contains("name=\"password\"") {
            throw SSHFailure.rejected
        }
        guard [301,302,303,307,308].contains(login.status), let cookies = login.cookie, cookies.utf8.count <= 16384,
              let match = cookies.matches(of: /(?:^|,\s*)(unraid_[a-zA-Z0-9_-]+=[a-zA-Z0-9._~%+-]+)(?:;|$)/).last
        else { throw ReadFailure.denied }
        let cookie = String(match.output.1)
        do {
            let tools = try await send("/Tools", cookie: cookie)
            guard tools.status == 200, let token = String(decoding: tools.data, as: UTF8.self)
                .firstMatch(of: /csrf_token\s*=\s*["']([0-9A-Za-z]{1,512})["']/)?.output.1 else {
                throw ReadFailure.denied
            }
            if case .power(let action, let verify) = command {
                let cmd = action == .restart ? "reboot" : "shutdown"
                let body = Data("cmd=\(cmd)&csrf_token=\(token)".utf8)
                let deadline = try await verify()
                let reply = try await send("/webGui/include/Boot.php", body, cookie: cookie, deadline: deadline)
                guard reply.status == 200,
                      String(decoding: reply.data, as: UTF8.self).contains("<body onload=\"\(cmd)_now()\">") else {
                    throw PowerFailure.uncertain
                }
                _ = try? await send("/logout", cookie: cookie)
                return
            }
            guard case .plugin(let change) = command else { throw ReadFailure.invalid }
            var fields = change.fields
            fields["csrf_token"] = String(token)
            fields["raidboard_token"] = String(token)
            var body = Data()
            for name in fields.keys.sorted() {
                if !body.isEmpty { body.append(38) }
                body.append(Data((name + "=").utf8))
                body.append(escape(Data((fields[name] ?? "").utf8)))
            }
            struct Result: Decodable { let ok: Bool }
            let response = try await send("/plugins/raidboard/include/action.php", body, cookie: cookie)
            guard response.status == 200, try JSONDecoder().decode(Result.self, from: response.data).ok else {
                throw ReadFailure.invalid
            }
        } catch {
            _ = try? await send("/logout", cookie: cookie)
            throw error
        }
        _ = try? await send("/logout", cookie: cookie)
    }
}
