// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import CryptoKit
import Foundation
import Security

struct ServerCertificate: Equatable, Sendable {
    let endpoint: ServerEndpoint
    let fingerprint: String
    let expiry: Date
    let system: Bool
}

extension SavedServer {
    /// Polling and details have no approval UI. Check the saved binding on
    /// the anonymous probe, then prove a private leaf on a fresh connection.
    /// No credential lookup occurs until both the path and pin are current.
    func verifiedChannel(for endpoint: ServerEndpoint, alternate: Bool,
                         watch: ServerPathWatch, probe: ServerAccess.Probe) async throws -> VerifiedServer {
        try Task.checkCancellation()
        try watch.requireCurrent()
        guard endpoint.url.scheme == "https", try target(alternate: alternate) == endpoint else {
            throw ReadFailure.certificateChanged
        }
        let channel: VerifiedServer
        switch try await probe(endpoint, nil) {
        case .ready(let verified):
            guard verified.certificate.system else { throw ReadFailure.certificateChanged }
            channel = verified
        case .review(let leaf):
            try Task.checkCancellation()
            try watch.requireCurrent()
            guard !leaf.system, matches(leaf, alternate: alternate) else { throw ReadFailure.certificateChanged }
            guard leaf.expiry > Date() else { throw ReadFailure.tls }
            guard case .ready(let verified) = try await probe(endpoint, leaf),
                  verified.certificate == leaf else { throw ReadFailure.certificateChanged }
            channel = verified
        }
        try Task.checkCancellation()
        try watch.requireCurrent()
        guard matches(channel.certificate, alternate: alternate) else { throw ReadFailure.certificateChanged }
        guard channel.certificate.expiry > Date() else { throw ReadFailure.tls }
        return channel
    }
}

enum ServerTrust {
    enum Decision: Equatable, Sendable {
        case review(ServerCertificate)
        case verified(ServerCertificate)
    }

    // Never surface SecTrust's localized text: it may include the peer address,
    // a certificate subject or other private information.
    private static func failure(_ error: CFError?) -> ReadFailure {
        guard let error else { return .tls }
        switch OSStatus(CFErrorGetCode(error)) {
        case errSecNotTrusted, errSecInvalidRoot, errSecCreateChainFailed: return .tlsIssuer
        case errSecHostNameMismatch: return .tlsName
        case errSecCertificateValidityPeriodTooLong: return .tlsPeriod
        case errSecCertificateExpired, errSecCertificateNotValidYet: return .tlsDate
        case errSecInvalidExtendedKeyUsage, errSecInvalidKeyUsageForPolicy: return .tlsUsage
        default: return .tls
        }
    }

    /// Keep the system's original SSL policies. For a self-signed server certificate
    /// the only alternative anchor is the exact reviewed leaf, scoped to this trust.
    static func evaluate(_ trust: SecTrust, endpoint: ServerEndpoint, expected: ServerCertificate? = nil,
                         at now: Date = Date()) throws -> Decision {
        guard endpoint.url.scheme == "https", expected == nil || expected?.endpoint == endpoint else { throw ReadFailure.identity }
        var original: CFArray?
        guard let host = endpoint.url.host?.trimmingCharacters(in: CharacterSet(charactersIn: "[]")),
              SecTrustCopyPolicies(trust, &original) == errSecSuccess, let rules = original as? [SecPolicy],
              SecTrustSetPolicies(trust, (rules + [SecPolicyCreateSSL(true, host as CFString)]) as CFArray) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetVerifyDate(trust, now as CFDate) == errSecSuccess else { throw ReadFailure.tls }
        var error: CFError?
        let system = SecTrustEvaluateWithError(trust, &error)
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first,
              let start = SecCertificateCopyNotValidBeforeDate(leaf) as Date?,
              let expiry = SecCertificateCopyNotValidAfterDate(leaf) as Date? else { throw ReadFailure.tls }
        guard start <= now, now < expiry else { throw ReadFailure.tlsDate }
        let fingerprint = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
            .map { String(format: "%02X", $0) }.joined(separator: ":")
        if let expected, fingerprint != expected.fingerprint { throw ReadFailure.certificateChanged }
        let certificate = ServerCertificate(endpoint: endpoint, fingerprint: fingerprint, expiry: expiry,
                                            system: expected?.system ?? system)
        if system { return .verified(certificate) }

        let reason = failure(error)
        guard reason == .tlsIssuer, expected?.system != true,
              let subject = SecCertificateCopyNormalizedSubjectSequence(leaf),
              let issuer = SecCertificateCopyNormalizedIssuerSequence(leaf), CFEqual(subject, issuer),
              LeafSignature.verifies(leaf) else { throw reason }
        guard SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess else { throw ReadFailure.tls }
        var anchorError: CFError?
        guard SecTrustEvaluateWithError(trust, &anchorError) else { throw failure(anchorError) }
        if expected == nil { return .review(certificate) }
        return .verified(certificate)
    }
}

enum ServerProbe {
    static let limit = 65_536

    static func request(_ target: ServerEndpoint) -> URLRequest {
        var request = URLRequest(url: target.url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.httpBody = Data(#"{"query":"{__typename}"}"#.utf8)
        return request
    }

    /// Ask GraphQL to validate a characteristic Unraid field without
    /// executing it. No identity data is requested from discovered peers.
    static func discovery(_ target: ServerEndpoint) -> URLRequest {
        var query = request(target)
        query.httpBody = Data(#"{"query":"{__typename info @skip(if:true){versions{core{unraid}}}}"}"#.utf8)
        return query
    }

    /// A valid answer only signals a GraphQL endpoint. ServerReader must still
    /// verify the authenticated identity, version and read grants before display.
    static func validate(_ reply: ServerReply, for target: ServerEndpoint) throws {
        guard reply.url.absoluteString == target.url.absoluteString, !(300..<400).contains(reply.status) else {
            throw ReadFailure.identity
        }
        guard reply.data.count <= limit, ["application/json", "application/graphql-response+json"].contains(reply.mime),
              let object = try? JSONSerialization.jsonObject(with: reply.data) as? [String: Any] else {
            throw ReadFailure.invalid
        }
        if let data = object["data"] as? [String: Any] {
            guard reply.status == 200, data["__typename"] as? String == "Query", object["errors"] == nil else {
                throw ReadFailure.invalid
            }
            return
        }
        guard [200, 400, 401, 403].contains(reply.status) else { throw ReadFailure.unavailable }
        if let errors = object["errors"] as? [[String: Any]], !errors.isEmpty,
           errors.allSatisfy({ item in
               guard let details = item["extensions"] as? [String: Any], let code = details["code"] as? String else {
                   return false
               }
               return ["UNAUTHENTICATED", "UNAUTHORIZED", "FORBIDDEN"].contains(code)
           }) { return }
        if [401, 403].contains(reply.status), let error = object["error"] as? String,
           ["unauthorized", "forbidden"].contains(error.lowercased()) { return }
        throw ReadFailure.invalid
    }
}
