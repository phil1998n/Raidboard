// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

import os

/// A certificate review cancels the handshake. A new, still anonymous request
/// must verify the exact reviewed leaf before any authenticated read.
final class ServerSessionPolicy: NSObject, URLSessionTaskDelegate {
    private let endpoint: ServerEndpoint
    private let expected: ServerCertificate?
    private let state = OSAllocatedUnfairLock(initialState: Result<ServerTrust.Decision, ReadFailure>?.none)
    var outcome: Result<ServerTrust.Decision, ReadFailure>? { state.withLock { $0 } }

    init(endpoint: ServerEndpoint, expected: ServerCertificate?) {
        self.endpoint = endpoint
        self.expected = expected
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        respond(to: challenge)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        respond(to: challenge)
    }

    private func respond(to challenge: URLAuthenticationChallenge)
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        let brackets = CharacterSet(charactersIn: "[]")
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host.lowercased().trimmingCharacters(in: brackets) == endpoint.url.host?.trimmingCharacters(in: brackets),
              space.port == (endpoint.url.port ?? 443), let trust = space.serverTrust else {
            state.withLock { $0 = .failure(.tls) }
            return (.cancelAuthenticationChallenge, nil)
        }
        let pin: ServerCertificate?
        switch outcome {
        case .success(.verified(let certificate)): pin = certificate
        case nil: pin = expected
        default: return (.cancelAuthenticationChallenge, nil)
        }
        let decision: ServerTrust.Decision
        do {
            decision = try ServerTrust.evaluate(trust, endpoint: endpoint, expected: pin)
        } catch {
            let reason = error as? ReadFailure ?? .tls
            state.withLock { $0 = .failure(reason) }
            return (.cancelAuthenticationChallenge, nil)
        }
        let accepted = state.withLock { current in
            switch current {
            case nil: current = .success(decision)
            case .success(.verified(let prior)):
                guard decision == .verified(prior) else {
                    current = .failure(.certificateChanged)
                    return false
                }
            default: return false
            }
            if case .verified = decision { return true }
            return false
        }
        return accepted ? (.useCredential, URLCredential(trust: trust)) : (.cancelAuthenticationChallenge, nil)
    }
}

struct VerifiedServer: Sendable {
    let certificate: ServerCertificate
    let transfer: ServerReader.Transfer
}

enum ProbeResult: Sendable {
    case review(ServerCertificate)
    case ready(VerifiedServer)
}

/// One short-lived session per reader. No ambient credentials, shared cache or cookies.
final class HTTPSReadTransport: Sendable {
    private let endpoint: ServerEndpoint
    private let session: URLSession
    private let policy: ServerSessionPolicy
    private let status = OSAllocatedUnfairLock(initialState: Int?.none)
    private let verified = OSAllocatedUnfairLock(initialState: ServerCertificate?.none)

    static func configuration() -> URLSessionConfiguration {
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 15
        config.httpMaximumConnectionsPerHost = 1
        return config
    }

    private init(endpoint: ServerEndpoint, expected: ServerCertificate?, configuration: URLSessionConfiguration) {
        self.endpoint = endpoint
        policy = ServerSessionPolicy(endpoint: endpoint, expected: expected)
        session = URLSession(configuration: configuration, delegate: policy, delegateQueue: nil)
    }

    convenience init(endpoint: ServerEndpoint, expected: ServerCertificate? = nil) {
        self.init(endpoint: endpoint, expected: expected, configuration: Self.configuration())
    }

    #if DEBUG && targetEnvironment(simulator)
    convenience init(endpoint: ServerEndpoint, localProtocol: URLProtocol.Type, simulateVerified: Bool = false) {
        let config = Self.configuration()
        config.protocolClasses = [localProtocol]
        self.init(endpoint: endpoint, expected: nil, configuration: config)
        if simulateVerified && endpoint.url.host?.hasSuffix(".invalid") == true {
            verified.withLock { $0 = ServerCertificate(endpoint: endpoint, fingerprint: "URLProtocol",
                                                       expiry: .distantFuture, system: true) }
        }
    }
    #endif

    deinit { session.invalidateAndCancel() }

    func checkedForUI() async throws -> ProbeResult {
        do { return try await check() }
        catch let failure as ReadFailure {
            let code = status.withLock { $0 }
            throw ConnectionDiagnostic(code == NSURLErrorAppTransportSecurityRequiresSecureConnection ? .urlATS : .url,
                                       failure, code: code)
        }
    }

    func check() async throws -> ProbeResult {
        guard endpoint.url.scheme == "https" else { throw ReadFailure.invalid }
        let reply: ServerReply
        do {
            reply = try await withReadDeadline(.seconds(12)) { [self] in
                try await receive(ServerProbe.request(endpoint), probe: true)
            }
        } catch {
            try Task.checkCancellation()
            if case .success(.review(let leaf)) = policy.outcome { return .review(leaf) }
            throw error
        }
        try ServerProbe.validate(reply, for: endpoint)
        guard case .success(.verified(let certificate)) = policy.outcome else { throw ReadFailure.tls }
        try Task.checkCancellation()
        verified.withLock { $0 = certificate }
        return .ready(VerifiedServer(certificate: certificate, transfer: send))
    }

    func send(_ request: URLRequest) async throws -> ServerReply {
        try checkRequest(request)
        guard let certificate = verified.withLock({ $0 }), certificate.endpoint == endpoint,
              certificate.expiry > Date() else { throw ReadFailure.tls }
        if case .failure(let reason) = policy.outcome { throw reason }
        return try await receive(request, probe: false)
    }

    private func checkRequest(_ request: URLRequest) throws {
        try Task.checkCancellation()
        guard endpoint.url.scheme == "https", request.url?.absoluteString == endpoint.url.absoluteString,
              request.httpMethod == "POST", !request.httpShouldHandleCookies else { throw ReadFailure.identity }
    }

    private func receive(_ request: URLRequest, probe: Bool) async throws -> ServerReply {
        try checkRequest(request)
        do {
            let (stream, response) = try await session.bytes(for: request)
            defer { stream.task.cancel() }
            guard let http = response as? HTTPURLResponse, http.url?.absoluteString == endpoint.url.absoluteString,
                  !(300..<400).contains(http.statusCode) else { throw ReadFailure.identity }
            guard probe || ![401, 403].contains(http.statusCode) else { throw ReadFailure.denied }
            let limit = probe ? ServerProbe.limit : 1_048_576
            guard http.expectedContentLength <= limit else { throw ReadFailure.invalid }
            var body = Data()
            for try await byte in stream {
                if body.count.isMultiple(of: 4096) { try Task.checkCancellation() }
                guard body.count < limit else { throw ReadFailure.invalid }
                body.append(byte)
            }
            try Task.checkCancellation()
            return ServerReply(url: endpoint.url, status: http.statusCode, mime: http.mimeType, data: body)
        } catch let reason as ReadFailure { throw reason }
        catch {
            try Task.checkCancellation()
            if case .failure(let reason) = policy.outcome { throw reason }
            guard let failure = error as? URLError else { throw ReadFailure.unavailable }
            status.withLock { $0 = failure.code.rawValue }
            switch failure.code {
            case .cannotFindHost, .dnsLookupFailed: throw ReadFailure.resolution
            case .serverCertificateHasBadDate, .serverCertificateNotYetValid: throw ReadFailure.tlsDate
            case .secureConnectionFailed, .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot, .clientCertificateRejected,
                 .clientCertificateRequired, .appTransportSecurityRequiresSecureConnection:
                throw ReadFailure.tls
            case .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost:
                throw ReadFailure.connectionLost
            default:
                throw ReadFailure.unavailable
            }
        }
    }
}
