// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import CryptoKit
import Foundation
import Security

/// Direct authentication of one self-signed TLS leaf. The expected digest
/// comes from outside this connection, never from an error or discovery.
struct LocalPin: Sendable, Equatable {
    let target: LANAddress
    private let digest: String

    init(_ target: LANAddress, _ input: String) throws {
        guard target.pinned, [64, 95].contains(input.utf8.count),
              input.utf8.enumerated().allSatisfy({ index, byte in
                  if input.utf8.count == 95 && index % 3 == 2 { return byte == 58 }
                  return (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
              }) else { throw ReadFailure.invalid }
        self.target = target
        digest = input.replacingOccurrences(of: ":", with: "").uppercased()
    }

    /// The pin authenticates the literal endpoint in place of a DNS name or
    /// CA chain. Keep the system's basic certificate validation independent
    /// from this app's normal SSL policy. No trusted settings are changed.
    func verify(_ leaf: SecCertificate, for address: LANAddress, at now: Date = Date()) throws -> Date {
        guard address == target else { throw ReadFailure.identity }
        let bytes = SecCertificateCopyData(leaf) as Data
        let actual = SHA256.hash(data: bytes).map { String(format: "%02X", $0) }.joined()
        guard actual == digest else { throw ReadFailure.certificateChanged }
        guard let start = SecCertificateCopyNotValidBeforeDate(leaf) as Date?,
              let expiry = SecCertificateCopyNotValidAfterDate(leaf) as Date?,
              start <= now, now < expiry else { throw ReadFailure.tlsDate }
        guard let subject = SecCertificateCopyNormalizedSubjectSequence(leaf),
              let issuer = SecCertificateCopyNormalizedIssuerSequence(leaf), CFEqual(subject, issuer),
              LeafSignature.verifies(leaf) else { throw ReadFailure.tlsIssuer }
        guard let key = SecCertificateCopyKey(leaf),
              let attributes = SecKeyCopyAttributes(key) as? [String: Any],
              let bits = attributes[kSecAttrKeySizeInBits as String] as? Int,
              let type = attributes[kSecAttrKeyType as String] as? String,
              (type == kSecAttrKeyTypeRSA as String && bits >= 2048) ||
              (type == kSecAttrKeyTypeECSECPrimeRandom as String && bits >= 256) else { throw ReadFailure.tls }
        guard LeafSignature.permitsServer(bytes) else { throw ReadFailure.tlsUsage }
        var result: SecTrust?
        guard SecTrustCreateWithCertificates(leaf, SecPolicyCreateBasicX509(), &result) == errSecSuccess,
              let trust = result, SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess,
              SecTrustSetVerifyDate(trust, now as CFDate) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, [leaf] as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustEvaluateWithError(trust, nil) else { throw ReadFailure.tls }
        return expiry
    }
}
