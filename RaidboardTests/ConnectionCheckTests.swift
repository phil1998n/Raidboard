// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

final class ConnectionCheckTests: XCTestCase {
    typealias Check = SampleConnection

    func testLateCheckCannotSurviveNetworkRoundTrip() {
        var check = Check(profile: .tower)
        let request = check.begin()
        let observation = request.expected
        check.changeNetwork()
        check.changeNetwork()
        XCTAssertFalse(check.complete(request, with: observation))
        XCTAssertEqual(check.status, .unchecked)
        XCTAssertFalse(check.accepts(request))
    }

    func testSwitchBackAndOtherProfileCannotReusePriorConfirmation() {
        var check = Check(profile: .tower)
        let local = check.begin()
        XCTAssertTrue(check.complete(local, with: local.expected))
        check.select(.remote)
        XCTAssertFalse(check.accepts(local))
        let remote = check.begin()
        XCTAssertFalse(check.complete(remote, with: local.expected))
        XCTAssertEqual(check.status, .blocked(.target))
        check.select(.local)
        XCTAssertFalse(check.accepts(local))
        var studio = Check(profile: .studio)
        let other = studio.begin()
        XCTAssertFalse(studio.complete(other, with: local.expected))
        XCTAssertEqual(studio.status, .blocked(.identity))
    }

    func testSystemTrustCannotOverrideChangedCertificate() {
        var check = Check(profile: .tower)
        let request = check.begin()
        var mismatch = request.expected
        mismatch.certificate = .replacement
        mismatch.trusted = true
        XCTAssertFalse(check.complete(request, with: mismatch))
        XCTAssertEqual(check.status, .blocked(.certificateChanged))
        XCTAssertFalse(check.complete(request, with: request.expected))
        XCTAssertFalse(check.accepts(request))
    }

    func testUnknownCertificateRedirectAndMissingAccessStayDistinct() {
        var check = Check(profile: .tower)
        for failure in [Check.Failure.unknownCertificate, .redirect, .denied, .identity, .target] {
            let probe = check.begin()
            var evidence = probe.expected
            switch failure {
            case .unknownCertificate: evidence.trusted = false
            case .redirect: evidence.redirected = true
            case .denied: evidence.canRead = false
            case .identity: evidence.profile = .studio
            case .target: evidence.endpoint = .remote
            default: return XCTFail()
            }
            XCTAssertFalse(check.complete(probe, with: evidence))
            XCTAssertEqual(check.status, .blocked(failure))
            XCTAssertFalse(check.accepts(probe))
        }
    }

    func testSupersededResultCannotClearNewerReadingAndLogoutRevokesIt() {
        var check = Check(profile: .tower)
        let old = check.begin()
        let newest = check.begin()
        XCTAssertTrue(check.complete(newest, with: newest.expected))
        XCTAssertFalse(check.complete(old, with: old.expected))
        XCTAssertTrue(check.accepts(newest))
        check.invalidate()
        XCTAssertFalse(check.accepts(newest))
        XCTAssertFalse(check.complete(newest, with: newest.expected))
        XCTAssertEqual(check.status, .unchecked)
    }

    func testOldEvidenceCannotBeRelabeledAsNewAfterNetworkChange() {
        var check = Check(profile: .tower)
        let old = check.begin()
        check.changeNetwork()
        let current = check.begin()
        XCTAssertFalse(check.complete(current, with: old.expected))
        XCTAssertFalse(check.accepts(current))
    }

    func testBundledObservationsAreProfileBoundAndUnambiguous() throws {
        for profile in DemoProfile.allCases {
            var check = Check(profile: profile)
            for endpoint in [Check.Endpoint.local, .remote] {
                check.select(endpoint)
                let probe = check.begin()
                let reader = DemoReader(profile: profile)
                let evidence = try probe.observation(using: reader)
                XCTAssertEqual(evidence.address, probe.expected.address)
                XCTAssertTrue(check.complete(probe, with: evidence))
                let wrong = DemoReader(profile: profile == .tower ? .studio : .tower)
                XCTAssertThrowsError(try probe.observation(using: wrong))
                let mixed = DemoReader(profile: profile, overrides: [.routeSamples: try wrong.bytes(.routeSamples)])
                XCTAssertThrowsError(try probe.observation(using: mixed))
                let duplicate = String(decoding: try reader.bytes(.routeSamples), as: UTF8.self)
                    .replacingOccurrences(of: "remote", with: "local")
                let bad = DemoReader(profile: profile, overrides: [.routeSamples: Data(duplicate.utf8)])
                XCTAssertThrowsError(try probe.observation(using: bad))
            }
        }
    }

    func testAddressChangesNeverKeepPriorChecks() {
        var check = Check(profile: .tower)
        for text in ["http://tower-local.invalid", "https://tower-local.invalid:8443",
                     "https://tower-local.invalid/other", "https://another.invalid"] {
            let probe = check.begin()
            var evidence = probe.expected
            evidence.address = text
            XCTAssertFalse(check.complete(probe, with: evidence))
            XCTAssertEqual(check.status, .blocked(.target))
        }
    }

    func testChangingDisplayNameDoesNotMoveTheTrustBoundary() {
        var check = Check(profile: .tower)
        let probe = check.begin()
        XCTAssertTrue(check.complete(probe, with: probe.expected))
        check.displayName = "Tower upstairs"
        XCTAssertTrue(check.accepts(probe))
        check.changeNetwork()
        XCTAssertFalse(check.accepts(probe))
        XCTAssertEqual(check.status, .unchecked)
    }

    func testSwitchingEndpointsCannotUpgradeCertificateOrReplayStaleGrant() {
        var check = Check(profile: .tower)
        let first = check.begin()
        XCTAssertTrue(check.complete(first, with: first.expected))
        check.select(.remote)
        let next = check.begin()
        var mismatch = next.expected
        mismatch.certificate = first.expected.certificate
        XCTAssertFalse(check.complete(next, with: mismatch))
        XCTAssertEqual(check.status, .blocked(.certificateChanged))
        XCTAssertFalse(check.accepts(first))
        let valid = check.begin()
        XCTAssertTrue(check.complete(valid, with: valid.expected))
        check.select(.local)
        XCTAssertFalse(check.accepts(valid))
        XCTAssertFalse(check.accepts(first))
    }

    func testBrokenSiblingRouteDoesNotBlockValidEndpointOrBypassDuplicates() throws {
        for selected in [Check.Endpoint.local, .remote] {
            var check = Check(profile: .tower)
            check.select(selected)
            let probe = check.begin()
            let other: Check.Endpoint = selected == .local ? .remote : .local
            let raw = try DemoReader().bytes(.routeSamples)
            let json = String(decoding: raw, as: UTF8.self)
            let broken = json.replacingOccurrences(of: other.rawValue + "Example", with: "unknown")
            let reader = DemoReader(overrides: [.routeSamples: Data(broken.utf8)])
            let observation = try probe.observation(using: reader)
            XCTAssertTrue(check.complete(probe, with: observation))
            check.select(other)
            XCTAssertThrowsError(try check.begin().observation(using: reader))
            let duplicate = broken.replacingOccurrences(of: other.rawValue, with: selected.rawValue)
            check.select(selected)
            let ambiguous = DemoReader(overrides: [.routeSamples: Data(duplicate.utf8)])
            XCTAssertThrowsError(try check.begin().observation(using: ambiguous))
        }
    }
}
