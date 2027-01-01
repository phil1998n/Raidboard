// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import CryptoKit
import Foundation
import Security

extension ServerEndpoint {
    var home: LANAddress? { try? LANAddress(pinned: String(url.absoluteString.dropLast("/graphql".count))) }
}

/// Only a literal private endpoint can use the local certificate policy.
/// A preview can send the anonymous probe, never credentials. A fresh TLS
/// handshake binds the approved certificate before any authenticated read.
enum HomeTransport {
    static func inspect(_ trust: SecTrust, target: LANAddress, expected: ServerCertificate?,
                        originalPin: LocalPin? = nil) throws -> ServerCertificate {
        guard target.pinned, expected == nil || expected?.endpoint == target.endpoint,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetPolicies(trust, SecPolicyCreateSSL(true, target.ip as CFString)) == errSecSuccess
        else { throw ReadFailure.identity }
        let system = SecTrustEvaluateWithError(trust, nil)
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first, let expiry = SecCertificateCopyNotValidAfterDate(leaf) as Date? else {
            throw ReadFailure.tls
        }
        let hash = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02X", $0) }.joined(separator: ":")
        let current = ServerCertificate(endpoint: target.endpoint, fingerprint: hash, expiry: expiry, system: system)
        guard expected == nil || expected == current else { throw ReadFailure.certificateChanged }
        if !system || originalPin != nil {
            let pin = try originalPin ?? LocalPin(target, hash)
            _ = try pin.verify(leaf, for: target)
        }
        return current
    }

    static func open(_ target: LANAddress) -> any LANExchange {
        if target.ip.contains(":") || target.pinned { return PinnedLANSocket(target: target) }
        return LANSocket(target)
    }

    static func anonymous(_ target: LANAddress, expected: ServerCertificate? = nil, discovery: Bool = false) async throws -> ServerCertificate? {
        let link = PinnedLANSocket(target: target, expected: expected)
        defer { link.close() }
        let watch = ServerPathWatch(source: ServerPathWatch.device(for: target.endpoint), onLoss: { link.close() })
        defer { watch.stop() }
        try await watch.wait(for: .seconds(3))
        let request = discovery ? ServerProbe.discovery(target.endpoint) : ServerProbe.request(target.endpoint)
        let reply = try await link.post(request, watch: watch)
        try watch.requireCurrent()
        do { try ServerProbe.validate(reply, for: target.endpoint) }
        catch let failure as ReadFailure {
            throw ConnectionDiagnostic(.probe, failure, code: reply.status)
        }
        return link.certificate
    }

    static func check(_ target: LANAddress, expected: ServerCertificate?) async throws -> ProbeResult {
        guard target.pinned, let cert = try await anonymous(target, expected: expected) else { throw ReadFailure.tls }
        if !cert.system && expected == nil { return .review(cert) }
        guard expected == nil || cert == expected else { throw ReadFailure.certificateChanged }
        let session = HomeRead(target, cert)
        return .ready(VerifiedServer(certificate: cert, transfer: { try await session.send($0) }))
    }
}

private actor HomeRead {
    private let target: LANAddress
    private let link: PinnedLANSocket
    private let watch: ServerPathWatch
    private var started = false
    private var busy = false

    init(_ target: LANAddress, _ certificate: ServerCertificate) {
        self.target = target
        let stream = PinnedLANSocket(target: target, expected: certificate)
        link = stream
        watch = ServerPathWatch(source: ServerPathWatch.device(for: target.endpoint), onLoss: { stream.close() })
    }

    deinit { link.close(); watch.stop() }

    func send(_ request: URLRequest) async throws -> ServerReply {
        guard !busy else { throw ReadFailure.connectionLost }
        busy = true
        defer { busy = false }
        do {
            try Task.checkCancellation()
            if !started {
                try await watch.wait(for: .seconds(3))
                try ServerProbe.validate(try await link.post(ServerProbe.request(target.endpoint), watch: watch),
                                         for: target.endpoint)
                started = true
            }
            try Task.checkCancellation()
            let reply = try await link.post(request, watch: watch)
            try watch.requireCurrent()
            return reply
        } catch {
            link.close()
            watch.stop()
            throw error
        }
    }
}
