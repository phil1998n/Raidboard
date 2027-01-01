// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Security
import XCTest
@testable import Raidboard

final class PrivateAuthorityTests: XCTestCase {
    private let host = "storage.invalid"

    private func certificate(_ sample: String) throws -> SecCertificate {
        let der = try XCTUnwrap(Data(base64Encoded: sample, options: .ignoreUnknownCharacters))
        return try XCTUnwrap(SecCertificateCreateWithData(nil, der as CFData))
    }

    private func date(_ sample: String) throws -> Date {
        let start = try XCTUnwrap(SecCertificateCopyNotValidBeforeDate(try certificate(sample)) as Date?)
        return start.addingTimeInterval(86_400)
    }

    // Always use a new trust object. No keychain import, no network retrieval.
    private func trust(_ sample: String, _ name: String, anchored: Bool, includeRoot: Bool = true) throws -> SecTrust {
        let leaf = try certificate(sample)
        let root = try certificate(AuthoritySamples.root)
        let chain = includeRoot ? [leaf, root] : [leaf]
        var candidate: SecTrust?
        let policy = SecPolicyCreateSSL(true, name as CFString)
        XCTAssertEqual(SecTrustCreateWithCertificates(chain as CFArray, policy, &candidate), errSecSuccess)
        let result = try XCTUnwrap(candidate)
        XCTAssertEqual(SecTrustSetNetworkFetchAllowed(result, false), errSecSuccess)
        XCTAssertEqual(SecTrustSetVerifyDate(result, try date(sample) as CFDate), errSecSuccess)
        if anchored {
            XCTAssertEqual(SecTrustSetAnchorCertificates(result, [root] as CFArray), errSecSuccess)
            XCTAssertEqual(SecTrustSetAnchorCertificatesOnly(result, true), errSecSuccess)
        }
        return result
    }

    func testPolicyMatrixMatchesFreshSecTrustWithoutAssumingAPublicLifetimeLimit() async throws {
        for (sample, days) in [(AuthoritySamples.short, 180), (AuthoritySamples.medium, 730), (AuthoritySamples.long, 3650)] {
            let time = try date(sample)
            let expiry = try XCTUnwrap(SecCertificateCopyNotValidAfterDate(try certificate(sample)) as Date?)
            XCTAssertEqual(expiry.timeIntervalSince(time), Double(days - 1) * 86_400)
            for name in [host, "other.invalid", "192.0.2.27"] {
                for anchored in [false, true] {
                    var error: CFError?
                    let raw = try trust(sample, name, anchored: anchored)
                    let accepted = SecTrustEvaluateWithError(raw, &error)
                    let code = error.map { CFErrorGetCode($0) } ?? 0
                    print("Private CA", days, "days", name, "anchored", anchored, "SecTrust", code)
                    if !anchored || name != host { XCTAssertFalse(accepted) }
                    if anchored && name == host && days == 180 { XCTAssertTrue(accepted) }
                    let target = try ServerEndpoint("https://" + name)
                    let candidate = try trust(sample, name, anchored: anchored)
                    if accepted {
                        guard case .verified(let cert) = try ServerTrust.evaluate(candidate, endpoint: target, at: time)
                        else { return XCTFail("No confirmation for an already trusted chain") }
                        XCTAssertTrue(cert.system)
                        XCTAssertEqual(cert.endpoint, target)
                        XCTAssertEqual(cert.expiry, expiry)
                    } else {
                        XCTAssertThrowsError(try ServerTrust.evaluate(candidate, endpoint: target, at: time)) {
                            let reason = $0 as? ReadFailure
                            if code == errSecCertificateValidityPeriodTooLong { XCTAssertEqual(reason, .tlsPeriod) }
                            if code == errSecHostNameMismatch { XCTAssertEqual(reason, .tlsName) }
                            if anchored && days == 180 { XCTAssertEqual(reason, .tlsName) }
                        }
                    }
                }
            }
        }
    }

    func testSignatureEnvelopeRejectsTruncationUnrecognizedAlgorithmsAndExtraData() async throws {
        for sample in [AuthoritySamples.short, AuthoritySamples.ec, AuthoritySamples.twin] {
            let leaf = try certificate(sample)
            let der = SecCertificateCopyData(leaf) as Data
            let parts = try XCTUnwrap(LeafSignature.components(der))
            XCTAssertEqual(LeafSignature.verifies(leaf), sample == AuthoritySamples.ec)
            XCTAssertFalse(parts.message.isEmpty)
            XCTAssertFalse(parts.signature.isEmpty)
            for length in 0..<der.count {
                XCTAssertNil(LeafSignature.components(der.prefix(length)))
            }
            XCTAssertNil(LeafSignature.components(der + Data([0])))
            let shifted = (Data([0]) + der).dropFirst()
            XCTAssertEqual(LeafSignature.components(shifted)?.message, parts.message)
        }
        let algorithm = [UInt8]([6, 8, 0x2a, 0x86, 0x48, 0xce, 0x3d, 4, 3, 2])
        let basic = Data([48, 19, 48, 1, 0, 48, 10] + algorithm + [3, 2, 0, 1])
        XCTAssertNotNil(LeafSignature.components(basic))
        for (index, replacement) in [(0, 1), (1, 128), (1, 129), (1, 255), (3, 25), (5, 1),
                                     (6, 0), (16, 8), (17, 4), (18, 1), (19, 1)] {
            var broken = basic
            broken[index] = UInt8(replacement)
            XCTAssertNil(LeafSignature.components(broken))
        }
    }

    func testMatchingIssuerNameIsNotProofOfSelfSignature() async throws {
        let endpoint = try ServerEndpoint("https://" + host)
        let sample = AuthoritySamples.twin
        let now = try date(sample)
        let leaf = try certificate(sample)
        let subject = try XCTUnwrap(SecCertificateCopyNormalizedSubjectSequence(leaf) as Data?)
        XCTAssertEqual(subject, SecCertificateCopyNormalizedIssuerSequence(leaf) as Data?)
        let root = try certificate(AuthoritySamples.root)
        XCTAssertEqual(subject, SecCertificateCopyNormalizedSubjectSequence(root) as Data?)
        XCTAssertNotEqual(SecCertificateCopyData(leaf) as Data, SecCertificateCopyData(root) as Data)
        let trusted = try trust(sample, host, anchored: true)
        guard case .verified(let pin) = try ServerTrust.evaluate(trusted, endpoint: endpoint, at: now)
        else { return XCTFail("The issuing root must validate the test chain") }
        let privatePin = ServerCertificate(endpoint: endpoint, fingerprint: pin.fingerprint, expiry: pin.expiry, system: false)
        for includeRoot in [true, false] {
            for expected in [nil, pin, privatePin] {
                let fresh = try trust(sample, host, anchored: false, includeRoot: includeRoot)
                XCTAssertThrowsError(try ServerTrust.evaluate(fresh, endpoint: endpoint, expected: expected, at: now)) {
                    XCTAssertEqual($0 as? ReadFailure, .tlsIssuer)
                }
            }
        }
    }

    func testSelfSignedECLeafStillRequiresReviewThenASeparateMatchingCheck() async throws {
        let sample = AuthoritySamples.ec
        let endpoint = try ServerEndpoint("https://" + host)
        let now = try date(sample)
        let initial = try trust(sample, host, anchored: false, includeRoot: false)
        guard case .review(let pin) = try ServerTrust.evaluate(initial, endpoint: endpoint, at: now)
        else { return XCTFail("No review") }
        XCTAssertFalse(pin.system)
        let next = try trust(sample, host, anchored: false, includeRoot: false)
        XCTAssertEqual(try ServerTrust.evaluate(next, endpoint: endpoint, expected: pin, at: now), .verified(pin))
    }

    func testNoIssuerTrustMeansNoLeafExceptionEvenWithAMatchingSavedFingerprint() async throws {
        let sample = AuthoritySamples.short
        let now = try date(sample)
        let endpoint = try ServerEndpoint("https://" + host + ":8443")
        let trusted = try trust(sample, host, anchored: true)
        guard case .verified(let pin) = try ServerTrust.evaluate(trusted, endpoint: endpoint, at: now)
        else { return XCTFail("Expected valid test chain") }
        let privatePin = ServerCertificate(endpoint: endpoint, fingerprint: pin.fingerprint, expiry: pin.expiry, system: false)
        for includeRoot in [true, false] {
            for expected in [nil, pin, privatePin] {
                let fresh = try trust(sample, host, anchored: false, includeRoot: includeRoot)
                XCTAssertThrowsError(try ServerTrust.evaluate(fresh, endpoint: endpoint, expected: expected, at: now)) {
                    XCTAssertEqual($0 as? ReadFailure, .tlsIssuer)
                }
            }
        }
        let changed = try trust(AuthoritySamples.medium, host, anchored: true)
        XCTAssertThrowsError(try ServerTrust.evaluate(changed, endpoint: endpoint, expected: pin, at: now)) {
            XCTAssertEqual($0 as? ReadFailure, .certificateChanged)
        }
        let otherPort = try ServerEndpoint("https://" + host)
        XCTAssertThrowsError(try ServerTrust.evaluate(trusted, endpoint: otherPort, expected: pin, at: now)) {
            XCTAssertEqual($0 as? ReadFailure, .identity)
        }
    }

    func testExplicitRootCannotOverrideOriginalHostPolicyTimeOrServerPurpose() async throws {
        let target = try ServerEndpoint("https://" + host)
        let sample = AuthoritySamples.short
        let now = try date(sample)
        let wrong = try trust(sample, "other.invalid", anchored: true)
        XCTAssertThrowsError(try ServerTrust.evaluate(wrong, endpoint: target, at: now)) {
            XCTAssertEqual($0 as? ReadFailure, .tlsName)
        }
        let client = try trust(AuthoritySamples.client, host, anchored: true)
        XCTAssertThrowsError(try ServerTrust.evaluate(client, endpoint: target, at: now)) {
            XCTAssertEqual($0 as? ReadFailure, .tlsUsage)
        }
        let expiry = try XCTUnwrap(SecCertificateCopyNotValidAfterDate(try certificate(sample)) as Date?)
        for instant in [now.addingTimeInterval(-86_401), expiry, expiry.addingTimeInterval(1)] {
            let candidate = try trust(sample, host, anchored: true)
            XCTAssertThrowsError(try ServerTrust.evaluate(candidate, endpoint: target, at: instant)) {
                XCTAssertEqual($0 as? ReadFailure, .tlsDate)
            }
        }
    }
}
