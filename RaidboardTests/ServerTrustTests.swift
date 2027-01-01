// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
import Security
import CryptoKit
@testable import Raidboard

final class ServerTrustTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_798_761_600) // 2027-01-01 UTC
    let fingerprint = "D4:38:77:EC:B4:FB:7D:ED:31:8E:60:2B:45:5E:46:DD:5B:FF:55:31:98:D7:7E:41:01:9A:2A:0E:BB:10:32:6B"

    private func chain(_ host: String = "lab.invalid", anchored: Bool = false) throws -> SecTrust {
        // Synthetic self-signed leaf with DNS SAN lab.invalid. No private key is retained.
        let data = try XCTUnwrap(Data(base64Encoded: """
        MIIC/DCCAeSgAwIBAgIJAPPhVz1DFI5nMA0GCSqGSIb3DQEBCwUAMBYxFDASBgNVBAMMC2xhYi5pbnZhbGlkMB4XDT
        I2MTIzMDIzNDMxNloXDTI3MDYyODIzNDMxNlowFjEUMBIGA1UEAwwLbGFiLmludmFsaWQwggEiMA0GCSqGSIb3DQEB
        AQUAA4IBDwAwggEKAoIBAQCXXTOaJS8n1AjBxjrSNvJV7GfV4FewzIIEj4SZYXIWKKLWBuOjpd0gOzne54E9ZZ6BRu
        H7lHP/3yrqa37C5fmYUemVCtEoIyx+BpvW6XIqzdOfivGgSDdwdC/Y3Bz7vmbW8VgSzmbWATYtPG3M5U8YuCGjOrlZ
        qOB/Q2vtGt005qaAaHYRHGDMG2fuaLEG6zEy++q1fqXU/npkwI0rtmvwa6tus2BmBkw5g41Ua1Ayzo//LRJvOm7vKu
        YaZ8PJ7KyPIRREkI3x/862jV3IZ8Ypsm1NfQBw56JO1wTc58CJ7yCMDlU2a/P4jJ8horZoxXaWOdPvAlC1K67391Cd
        oG/pAgMBAAGjTTBLMBYGA1UdEQQPMA2CC2xhYi5pbnZhbGlkMAwGA1UdEwEB/wQCMAAwDgYDVR0PAQH/BAQDAgWgMB
        MGA1UdJQQMMAoGCCsGAQUFBwMBMA0GCSqGSIb3DQEBCwUAA4IBAQAZ+vq2Y5q/t/Lxm5I3ZxOsU9AqhLsNEKaOBB+B
        zMY67tY78GwbnWg42CVHi7mkX7jlYyY//EFkq9ZkcJpfU00owF3KWQvwZiqj/Xo3EokKhF95Oaj4wc/AGCg/D9GGPj
        B3kl9BjeZb+oBzZx4km7l3aOOyzjoMplkEvo0UG0Wg2wWm++ZR+iC3Vx8QNYWc+81XpxIRKB6s2gVkS3sPh0XgpQPR
        bdkI4+GEUxVzfYwyXXV2OVi6dypPhZaaxhghM5BUWi9vnlQRHx0xNEDqJn9BhYt60YHxUVuxYd3P5puaceTT2wZHtn
        xVdetsPNmcIH2i0fxIEW8PW277ZJXPT1il
        """, options: .ignoreUnknownCharacters))
        let cert = try XCTUnwrap(SecCertificateCreateWithData(nil, data as CFData))
        let policy = SecPolicyCreateSSL(true, host as CFString)
        var optional: SecTrust?
        XCTAssertEqual(SecTrustCreateWithCertificates(cert, policy, &optional), errSecSuccess)
        let trust = try XCTUnwrap(optional)
        XCTAssertEqual(SecTrustSetNetworkFetchAllowed(trust, false), errSecSuccess)
        if anchored {
            XCTAssertEqual(SecTrustSetAnchorCertificates(trust, [cert] as CFArray), errSecSuccess)
            XCTAssertEqual(SecTrustSetAnchorCertificatesOnly(trust, true), errSecSuccess)
        }
        return trust
    }

    func testUntrustedLeafRequiresConfirmationAndMatchingRecheck() async throws {
        let endpoint = try ServerEndpoint("https://lab.invalid")
        let first = try ServerTrust.evaluate(chain(), endpoint: endpoint, at: now)
        guard case .review(let certificate) = first else { return XCTFail("No review") }
        XCTAssertEqual(certificate.fingerprint, fingerprint)
        XCTAssertEqual(certificate.endpoint, endpoint)
        XCTAssertFalse(certificate.system)
        XCTAssertEqual(try ServerTrust.evaluate(chain(), endpoint: endpoint, expected: certificate, at: now),
                       .verified(certificate))
        let otherPort = try ServerEndpoint("https://lab.invalid:8443")
        XCTAssertThrowsError(try ServerTrust.evaluate(chain(), endpoint: otherPort, expected: certificate, at: now))
    }

    func testTrustedChainsCannotReplacePinnedLeafOrDowngradeToPrivateTrust() async throws {
        let endpoint = try ServerEndpoint("https://lab.invalid")
        let first = try ServerTrust.evaluate(chain(anchored: true), endpoint: endpoint, at: now)
        guard case .verified(let trusted) = first else { return XCTFail() }
        XCTAssertTrue(trusted.system)
        let different = ServerCertificate(endpoint: endpoint, fingerprint: String(repeating: "E9:", count: 31) + "AB",
                                          expiry: trusted.expiry, system: false)
        XCTAssertThrowsError(try ServerTrust.evaluate(chain(anchored: true), endpoint: endpoint, expected: different, at: now)) {
            XCTAssertEqual($0 as? ReadFailure, .certificateChanged)
        }
        XCTAssertThrowsError(try ServerTrust.evaluate(chain(), endpoint: endpoint, expected: trusted, at: now))
    }

    func testWrongHostAndInvalidDatesNeverAllowReview() async throws {
        let expected = try ServerEndpoint("https://different.invalid")
        let original = try ServerEndpoint("https://lab.invalid")
        for anchored in [false, true] {
            XCTAssertThrowsError(try ServerTrust.evaluate(chain(anchored: anchored), endpoint: expected, at: now))
            XCTAssertThrowsError(try ServerTrust.evaluate(chain("different.invalid", anchored: anchored),
                                                          endpoint: expected, at: now))
            for offset in [-864000.0, 20000000.0] {
                XCTAssertThrowsError(try ServerTrust.evaluate(chain(anchored: anchored), endpoint: original,
                                                              at: now.addingTimeInterval(offset)))
            }
        }
    }

    // Generated entirely offline. RSA-2048, SHA-512, DNS SAN and SKI only,
    // 3650 or 180 days. extended and eku add serverAuth. None has KU or CA extensions. Private key discarded.
    private enum Fixture: CaseIterable { case long, short, extended, eku }

    private func localLeaf(_ fixture: Fixture, for name: String) throws -> (SecTrust, SecCertificate) {
        let der = switch fixture {
        case .long:
            """
            MIIC8TCCAdmgAwIBAgIJAOEF6kcwgiPsMA0GCSqGSIb3DQEBDQUAMBkxFzAVBgNVBAMMDkxhYi1Ob2RlLmxvY2FsMB4XDTI2
            MTIzMTAxMjE1M1oXDTM2MTIyODAxMjE1M1owGTEXMBUGA1UEAwwOTGFiLU5vZGUubG9jYWwwggEiMA0GCSqGSIb3DQEBAQUA
            A4IBDwAwggEKAoIBAQCZNR5PW3MXOfCCz6lr9jBIc8qzCyPcAayzM0UzF0l7X5gh4uijvAWB+YwLLZ9dpKl4uENRGPY2XVuU
            bgUwK9DgmRN6rxpxq58oWPWQlBEtnSpztoWeO9a+di6i2OBGMrG1bNY1HCMbQYK5UjH0hbVRijpvZ9Y0em3y/Sf5rkHiuAAh
            kaJkdzHVdVYVExl7kw7/udKsXcbMWYk0Tofz2KCBpme9Ugq8GZ1VF3h7RtgVQzASaLW69XF1g3hk5EptE31yZvGkwTXz+ILP
            3QI/x6Pw11f10cLC9ezpZ880jv/2uBXzRJ6HN4SXDvOQ1o1rcVqKdVitk07JfhVe+sjGswZxAgMBAAGjPDA6MBkGA1UdEQQS
            MBCCDkxhYi1Ob2RlLmxvY2FsMB0GA1UdDgQWBBSP1Enchr7UXdVqhrw11foeOAAfFTANBgkqhkiG9w0BAQ0FAAOCAQEAe8DX
            FzsCxKP+kmGkfNzzlvGNzM6MZIdV21G18skoyolo0trlkERQtqeRHszHtaTl4kdsuFLqdqpbkPdAH6Utwm0lnoTkRwEHYLx2
            9dH+tlqTAGOVlGuV10UfTa8TrlB24ha6UFJLYNX0afY3lvA5Vpjol8HckY1AEeOvy71kyO3h2uYgxhkCUZvXdH8AA3Z97Ap/
            I4qBBIWdbQ3INTwgGX3bO5575ARJqXASSW3vlF8wGcrK3qskpHuw44HN6Cf+i3aAIwG8Bc5AK+mwQbxqYXnF5xcOW6mTyKdM
            N2vdTgMiz2pHSGVBdDUcphmDI+CG3usl1Do0eEeXzXUCcLoxMA==
            """
        case .short:
            """
            MIIC8TCCAdmgAwIBAgIJAKyzOI0HSlRfMA0GCSqGSIb3DQEBDQUAMBkxFzAVBgNVBAMMDkxhYi1Ob2RlLmxvY2FsMB4XDTI2
            MTIzMTAxMjM0N1oXDTI3MDYyOTAxMjM0N1owGTEXMBUGA1UEAwwOTGFiLU5vZGUubG9jYWwwggEiMA0GCSqGSIb3DQEBAQUA
            A4IBDwAwggEKAoIBAQC3QJ4a+7c7fJ07O+mRzf6PXIh4V1xxKPcnpXW6iHHctzwek5jT+nq4aqIu7+yKlYgHvdvFVYOPfAaF
            sKAk67Da/rELhD6KEEE01HJZtuJ3kxymq+ytR+cDtES+Q2wiIscG/9gLBD//XgKp3Jpvnf5TWmVnEhzY0uD5vgPWrqM5uDHk
            28Y4R9dqyiw22HwhZRRsgskgGJBrvVtV4bn78Xo0/LVnaGGnERHYkHw2nRIWySuCkfq/Iei6+HraQyeCV3UnqbxL9lG1MzOv
            cNapBgq7N2HjDhXI9un5rLRmtYmyITdcMFia3Pza1Avm6jODmU7+E3+6kcLJ9JBoVQsYfwu/AgMBAAGjPDA6MBkGA1UdEQQS
            MBCCDkxhYi1Ob2RlLmxvY2FsMB0GA1UdDgQWBBQiEMLY41IEzAduMrTU1DlAmsoQ/zANBgkqhkiG9w0BAQ0FAAOCAQEAJvOB
            AznsBOYfS2zTY4MGjFxUiZCvTQlZ+WT9KxYcW8T8jSKXKV01VgwBF1veNBzHiIPQjEWFcBJ9a4Ylmrzx+wAr4BfFaUNk9oIf
            tZmgFwKuPo2IO65h7HRSNNV5vAjrXgON8jDW0KeXyG4JW4zsEqiQTQqWPTXwfPro6VcoO4a8cDhEuP9yT4zRcAfzrWlcP++P
            2HIBK1qwi1IQbhyQfpujEqXl1vB32f3FPLiZJF1t+T5pBCHyf6ksDK7BY+i8NYWHhe2Kcv1F7/Uo2i+6Yd3EfzlanWvxy31P
            CI/4wOaHV3zUOzInoqGpBwFoGmsydfLD32eDEfi1QVHZthF8mg==
            """
        case .extended:
            """
            MIIDBjCCAe6gAwIBAgIJALMU2x0i5rsHMA0GCSqGSIb3DQEBDQUAMBkxFzAVBgNVBAMMDkxhYi1Ob2RlLmxvY2FsMB4XDTI2
            MTIzMTAxMjM0N1oXDTM2MTIyODAxMjM0N1owGTEXMBUGA1UEAwwOTGFiLU5vZGUubG9jYWwwggEiMA0GCSqGSIb3DQEBAQUA
            A4IBDwAwggEKAoIBAQDQEIcRJCyg/WBH8aZSu670DI1fpOTGQzPfKXBOIO8EZibXaxmtrW7DDkwcsU8iYNLlzug4YgONqYJI
            qEEIgp7Z1xCITrAmQEADmfVC4qHjWv+b2GCZoCZvc2TBeGvTDYbewkcoV9PI5UyvDWcd1HNUu3OV3YohFQWZ/uBUIsIVOeHP
            QgE5mCZ7To5WJyDlfFKnSfNNZQhVRiIi5Tdedhy/poBXPUG+MFYecJ2ArIammAAL337O/emGfcahjHUzvgvvTezKucFqPsU7
            v7gt6YpCbd+yhKdLLyclKzK0JLdciMifIXCOcSC3sm09gdrFHCemtKZCMf4DcdgGIMmpR9NlAgMBAAGjUTBPMBkGA1UdEQQS
            MBCCDkxhYi1Ob2RlLmxvY2FsMB0GA1UdDgQWBBRewlN3T61xNQADHo7pnf+qa37+PzATBgNVHSUEDDAKBggrBgEFBQcDATAN
            BgkqhkiG9w0BAQ0FAAOCAQEAUsgnsffYDM4o7QF5PkK920fTE0Qzmo7k8w/bVEFfXNo7iYK6jJ2ec+lL2dkJtZrBov6vR5Bt
            +k069abAbqDKeiSElrCO54ld9aUgGy7+DW5bn2OOhhP7rk8GxH4Dx7179EeIZLkKbDsIHuWd6jdekhh27dVUuzb4Yq34Gwt4
            qKwZc6d1z42eruFJwirRCtXhJZt73IWKG/Tv4nikUNc8l1FcJabGYcyZv1ANLP3dtOCrvhqsKAjp7B3bJV10d3jiA5JpvBrC
            BggMgUw3Pq5Gq/4+hphTBof2pUR4Y6++nYrpSIKj/Ux2Ted59mMJYBakIoOReU/Ws3zNCOoWxBDl9w==
            """
        case .eku:
            """
            MIIDBjCCAe6gAwIBAgIJAPc1VWnr+zahMA0GCSqGSIb3DQEBDQUAMBkxFzAVBgNVBAMMDkxhYi1Ob2RlLmxvY2FsMB4XDTI2
            MTIzMTAxMjM0N1oXDTI3MDYyOTAxMjM0N1owGTEXMBUGA1UEAwwOTGFiLU5vZGUubG9jYWwwggEiMA0GCSqGSIb3DQEBAQUA
            A4IBDwAwggEKAoIBAQDUDETUaHf/QOtZJyJV56TDI+FWeB+hyoKWYqgurYZeV43LXNjGLUKF1z3ZDqwK5dVCLNIT7zacu43B
            hjyfIZCbtewWBLAthK7asYzczKdan2kFi4kLrdz+MbKBVL8UE5JAw1XB/wQ9APY++w/EDQt58Lp3mhxJLf2x60uWAez+N3C4
            QWchqw0WKaGsgi0IOUVtwaWaI6f9RzG53dCI8jkGwa7cqotx4FBioLpRQZkHIZ8iHHxFTR2wd01MiudX80TdwkHYHmybZln3
            TsTcEjKRkUbvCmcA2j2itC4qUNKv+1WUdjEkqUcGEpb7OFqT6+gRRZcvUHOLi09K3d4/XxatAgMBAAGjUTBPMBkGA1UdEQQS
            MBCCDkxhYi1Ob2RlLmxvY2FsMB0GA1UdDgQWBBQhrh8ueOsZttnKYsOURonOJFXTFTATBgNVHSUEDDAKBggrBgEFBQcDATAN
            BgkqhkiG9w0BAQ0FAAOCAQEAT0A+lCzI2BGQpHXNKmwM9gl6vC1O+9tVcde4SYMJ5fuaQePx+HxFw5sKeIzE07lPQ4hY7utW
            0WULLMsHsdU12+r2O5nBg82s9LwDTztDCAFQzj2DckLqByNL7+e76xs2GriDSDuqTpZyHl+0QH34ulohhLGiOXwWnGNVohuu
            KcZjZL9nyvFSRVQpE/6MrcUpZ1cMjKFJbqw5bg1uDLHOY8VtWhyutvfpLVW9zhYvQowwCQaeTpDrL3kRduVy3GsON8DVRU9d
            djmH4wuLlPzkPwvyqFdI7DIenDMmG+nGj9K4ZlnDzVZVs2mBc/g7j5cZo/J1/GpdTN/3Mpx9V7l+VA==
            """
        }
        let data = try XCTUnwrap(Data(base64Encoded: der, options: .ignoreUnknownCharacters))
        let leaf = try XCTUnwrap(SecCertificateCreateWithData(nil, data as CFData))
        var result: SecTrust?
        XCTAssertEqual(SecTrustCreateWithCertificates(leaf, SecPolicyCreateSSL(true, name as CFString), &result), errSecSuccess)
        let trust = try XCTUnwrap(result)
        XCTAssertEqual(SecTrustSetNetworkFetchAllowed(trust, false), errSecSuccess)
        XCTAssertEqual(SecTrustSetVerifyDate(trust, now as CFDate), errSecSuccess)
        return (trust, leaf)
    }

    func testLongLivedLocalLeafPolicyBeforeAndAfterExplicitAnchor() async throws {
        for fixture in Fixture.allCases {
            for name in ["lab-node.local", "10.0.0.3"] {
                let (trust, leaf) = try localLeaf(fixture, for: name)
                var error: CFError?
                XCTAssertFalse(SecTrustEvaluateWithError(trust, &error))
                let initial = CFErrorGetCode(try XCTUnwrap(error))
                XCTAssertEqual(SecTrustSetAnchorCertificates(trust, [leaf] as CFArray), errSecSuccess)
                XCTAssertEqual(SecTrustSetAnchorCertificatesOnly(trust, true), errSecSuccess)
                error = nil
                let accepted = SecTrustEvaluateWithError(trust, &error)
                print("Synthetic profile", fixture, "DNS match", name == "lab-node.local", "initial", initial,
                      "explicit anchor", error.map { CFErrorGetCode($0) } ?? 0)
                let endpoint = try ServerEndpoint("https://" + name + ":5443")
                func decision(_ expected: ServerCertificate? = nil) throws -> ServerTrust.Decision {
                    try ServerTrust.evaluate(localLeaf(fixture, for: name).0, endpoint: endpoint, expected: expected, at: now)
                }
                if fixture == .eku && name == "lab-node.local" {
                    XCTAssertTrue(accepted)
                    guard case .review(let certificate) = try decision() else { return XCTFail("No review") }
                    XCTAssertFalse(certificate.system)
                    XCTAssertEqual(try decision(certificate), .verified(certificate))
                } else {
                    XCTAssertFalse(accepted)
                    let reason: ReadFailure = switch fixture {
                    case .long, .extended: .tlsPeriod
                    case .short: .tlsUsage
                    case .eku: .tlsName
                    }
                    XCTAssertThrowsError(try decision()) { XCTAssertEqual($0 as? ReadFailure, reason) }
                }
            }
        }
    }

    func testOnlyFullOutOfBandDigestForExactPrivateTLSOrigin() throws {
        let target = try LANAddress(pinned: "https://192.168.10.17")
        XCTAssertEqual(target.port, 443)
        XCTAssertEqual(target.endpoint.url.absoluteString, "https://192.168.10.17/graphql")
        let hex = String(repeating: "a1", count: 32)
        let colon = String(repeating: "A1:", count: 31) + "A1"
        XCTAssertEqual(try LocalPin(target, hex), try LocalPin(target, colon))
        for value in ["", "AA", String(hex.dropLast()), hex + "\n", hex + "01", hex + ":",
                      ":" + hex, " " + hex, String(repeating: "gg", count: 32)] {
            XCTAssertThrowsError(try LocalPin(target, value))
        }
        XCTAssertThrowsError(try LocalPin(LANAddress("http://10.0.0.3"), hex))
        for bad in ["http://10.0.0.3", "https://nas.local", "https://user@10.0.0.3", "https://10.0.0.3:0",
                    "https://10.0.0.3?token=x", "https://10.0.0.3/#ip", "https://10.0.0.3:0443",
                    "https://10.0.0.3/graphql", "https://8.8.8.8", "https://127.0.0.1", "https://[::1]",
                    "https://10.0.0.3%2f", "https://10.0.0.3.invalid", "https://100.128.1.1"] {
            XCTAssertThrowsError(try LANAddress(pinned: bad), bad)
        }
        let tunnel = try LANAddress(pinned: "https://100.64.10.5:8443")
        XCTAssertTrue(tunnel.permits(peer: tunnel.ip, port: 8443, interface: "utun3"))
        XCTAssertFalse(tunnel.permits(peer: tunnel.ip, port: 8443, interface: "en0"))
        XCTAssertFalse(tunnel.permits(peer: tunnel.ip, port: 443, interface: "utun3"))
    }

    func testLongSelfSignedLeafNeedsIndependentExactPinAndCurrentDates() async throws {
        let address = try LANAddress(pinned: "https://10.0.0.3:5443")
        for sample in [Fixture.long, .extended, .eku] {
            let leaf = try localLeaf(sample, for: address.ip).1
            let hash = SHA256.hash(data: SecCertificateCopyData(leaf) as Data)
                .map { String(format: "%02X", $0) }.joined(separator: ":")
            let pin = try LocalPin(address, hash)
            XCTAssertGreaterThan(try pin.verify(leaf, for: address, at: now), now)
            for other in ["https://10.0.0.4:5443", "https://10.0.0.3:443"] {
                XCTAssertThrowsError(try pin.verify(leaf, for: LANAddress(pinned: other), at: now))
            }
            for time in [Date.distantPast, Date.distantFuture] {
                XCTAssertThrowsError(try pin.verify(leaf, for: address, at: time)) {
                    XCTAssertEqual($0 as? ReadFailure, .tlsDate)
                }
            }
            let replaced = try localLeaf(.short, for: address.ip).1
            XCTAssertThrowsError(try pin.verify(replaced, for: address, at: now)) {
                XCTAssertEqual($0 as? ReadFailure, .certificateChanged)
            }
        }
    }

    func testDirectTrustRejectsMatchingIssuerWithDifferentKeyAndPrivateCALeaves() throws {
        let address = try LANAddress(pinned: "https://10.0.0.3")
        for sample in [AuthoritySamples.twin, AuthoritySamples.long, AuthoritySamples.client] {
            let der = try XCTUnwrap(Data(base64Encoded: sample, options: .ignoreUnknownCharacters))
            let leaf = try XCTUnwrap(SecCertificateCreateWithData(nil, der as CFData))
            let hash = SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
            let pin = try LocalPin(address, hash)
            let start = try XCTUnwrap(SecCertificateCopyNotValidBeforeDate(leaf) as Date?)
            XCTAssertThrowsError(try pin.verify(leaf, for: address, at: start.addingTimeInterval(300)))
        }
    }

    func testAnonymousProbeNeverCarriesSecretsOrCookies() throws {
        let target = try ServerEndpoint("https://lab.invalid:8443")
        let request = ServerProbe.request(target)
        XCTAssertNil(request.value(forHTTPHeaderField: "x-api-key"))
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        XCTAssertFalse(request.httpShouldHandleCookies)
        XCTAssertEqual(request.url, target.url)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self), #"{"query":"{__typename}"}"#)
    }

    func testProbeAcceptsGraphQLOrAuthenticationOnlyAndLimitsResponse() throws {
        let target = try ServerEndpoint("https://lab.invalid")
        func check(_ text: String, status: Int = 200, mime: String = "application/json", url: URL? = nil) throws {
            try ServerProbe.validate(.init(url: url ?? target.url, status: status, mime: mime,
                                           data: Data(text.utf8)), for: target)
        }
        let query = #"{"data":{"__typename":"Query"}}"#
        try check(query, mime: "application/graphql-response+json")
        try check(#"{"errors":[{"extensions":{"code":"UNAUTHENTICATED"}}]}"#, status: 401)
        try check(#"{"error":"Unauthorized"}"#, status: 401)
        try check(query + String(repeating: " ", count: 65_536 - query.utf8.count))
        XCTAssertThrowsError(try check(query + String(repeating: " ", count: 65_537 - query.utf8.count)))
        for bad in ["{}", "[]", "not-json", #"{"errors":[]}"#, #"{"error":"PRIVATE"}"#,
                    #"{"data":{"__typename":"Mutation"}}"#, #"{"data":{},"errors":[{}]}"#] {
            XCTAssertThrowsError(try check(bad))
        }
        for code in [301, 307, 401, 403, 429, 500] { XCTAssertThrowsError(try check(query, status: code)) }
        XCTAssertThrowsError(try check(query, mime: "text/html"))
        XCTAssertThrowsError(try check(query, url: URL(string: "https://other.invalid/graphql")))
    }
}
