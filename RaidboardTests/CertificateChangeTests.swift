// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class CertificateChangeTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())

    private func profile() async throws -> SavedServer {
        let session = ServerAccess(store: store)
        session.select(try ServerEndpoint("https://lab.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "synthetic"
        await session.read(.save("Office"))?.value
        let first = try XCTUnwrap(session.selected)
        try session.prepareAlternate(first, target: ServerEndpoint("https://vpn.invalid"))
        await session.check(SimulatorServer.probe)?.value
        session.key = "remote-test"
        await session.read(.attach)?.value
        return try XCTUnwrap(session.selected)
    }

    private func leaf(_ profile: SavedServer, second: Bool = false, system: Bool = true,
                      code: String = "CD", expiry: Date = .distantFuture) throws -> ServerCertificate {
        ServerCertificate(endpoint: try profile.target(alternate: second),
            fingerprint: Array(repeating: code, count: 32).joined(separator: ":"), expiry: expiry, system: system)
    }

    private func changed(_ leaf: ServerCertificate, failure: ReadFailure? = nil) -> ServerAccess.Probe {
        { endpoint, expected in
            XCTAssertEqual(endpoint, leaf.endpoint)
            if let expected { XCTAssertEqual(expected, leaf) }
            else if !leaf.system { return .review(leaf) }
            return .ready(VerifiedServer(certificate: leaf, transfer: { request in
                XCTAssertNotNil(expected, "First probe cannot be reused for a credentialed request")
                XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "renewed-test")
                if failure == .denied { throw ReadFailure.denied }
                var fixture = request
                fixture.setValue(endpoint.url.host == "lab.invalid" ? "synthetic" : "remote-test", forHTTPHeaderField: "x-api-key")
                let response = try await SimulatorServer.reply(fixture)
                guard failure == .identity else { return response }
                let body = String(decoding: response.data, as: UTF8.self)
                XCTAssertTrue(body.contains("info:local"))
                return ServerReply(url: response.url, status: 200, mime: response.mime,
                                   data: Data(body.replacingOccurrences(of: "info:local", with: "info:wrong").utf8))
            }))
        }
    }

    func testNewSystemLeafStillBlocksSavedReadUntilComparedAndRechecked() async throws {
        let original = try await profile()
        let access = ServerAccess(store: store)
        try access.choose(original)
        await access.check(SimulatorServer.probe)?.value
        await access.read(.saved)?.value
        let before = try XCTUnwrap(access.path)
        let probe = changed(try leaf(original))
        await access.refresh(before, probe: probe)?.value
        XCTAssertNil(access.value)
        XCTAssertNil(access.verified)
        XCTAssertEqual(access.failure, .certificateChanged)
        XCTAssertNil(access.read(.saved))
        let prompt = try XCTUnwrap(access.review)
        XCTAssertNil(access.approve(prompt, probe: probe))
        access.compared = true
        await access.approve(prompt, probe: probe)?.value
        XCTAssertNotNil(access.verified)
        XCTAssertNil(access.read(.saved))
        access.startReplacement()
        XCTAssertFalse(access.replacing)
        let saved = try await store.profiles()
        XCTAssertEqual(saved, [original])
        try await store.removeProfile(original)
    }

    func testExpiredWrongTargetInvalidPolicyAndMalformedDigestHaveNoRecoveryPrompt() async throws {
        let original = try await profile()
        let access = ServerAccess(store: store)
        for candidate in [try leaf(original, second: true), try leaf(original, expiry: .distantPast),
                          try leaf(original, code: "GG"), try leaf(original, system: false)] {
            try access.choose(original)
            await access.check { _, _ in
                .ready(VerifiedServer(certificate: candidate, transfer: { _ in XCTFail(); throw ReadFailure.denied }))
            }?.value
            XCTAssertNil(access.review)
            XCTAssertNil(access.path)
            XCTAssertNil(access.verified)
            XCTAssertNil(access.read(.saved))
        }
        for reason in [ReadFailure.tlsName, .tlsPeriod, .tlsUsage, .tlsDate, .tlsIssuer] {
            try access.choose(original)
            await access.check { _, _ in throw reason }?.value
            XCTAssertEqual(access.failure, reason)
            XCTAssertNil(access.review)
        }
        try await store.removeProfile(original)
    }

    func testInterruptedCertificateRecheckCannotSuggestAnotherRoute() async throws {
        let saved = try await profile()
        let access = ServerAccess(store: store)
        try access.choose(saved)
        let probe = changed(try leaf(saved))
        await access.check(probe)?.value
        let prompt = try XCTUnwrap(access.review)
        access.compared = true
        let recheck = try XCTUnwrap(access.approve(prompt, probe: probe))
        access.networkChanged(try XCTUnwrap(access.path))
        await recheck.value
        XCTAssertEqual(access.failure, .connectionLost)
        XCTAssertNil(access.otherAddress)
        XCTAssertNil(access.review)
        XCTAssertNil(access.verified)
        XCTAssertNil(access.renewal)
        let profiles = try await store.profiles()
        XCTAssertEqual(profiles, [saved])
        try await store.removeProfile(saved)
    }

    func testStaleApprovalAndFurtherChangeCannotEnableANewKey() async throws {
        let original = try await profile()
        let access = ServerAccess(store: store)
        let probe = changed(try leaf(original, system: false))
        try access.choose(original)
        await access.check(probe)?.value
        let old = try XCTUnwrap(access.review)
        access.compared = true
        access.networkChanged(try XCTUnwrap(access.path))
        XCTAssertNil(access.approve(old, probe: probe))
        try access.choose(original)
        await access.check(probe)?.value
        let prompt = try XCTUnwrap(access.review)
        access.compared = true
        XCTAssertNil(access.approve(old, probe: probe))
        let third = try leaf(original, code: "EE")
        await access.approve(prompt) { _, _ in
            .ready(VerifiedServer(certificate: third, transfer: { _ in XCTFail(); throw ReadFailure.denied }))
        }?.value
        XCTAssertEqual(access.failure, .certificateChanged)
        XCTAssertNil(access.verified)
        XCTAssertNil(access.review)
        XCTAssertNil(access.path)
        let saved = try await store.profiles()
        XCTAssertEqual(saved, [original])
        try await store.removeProfile(original)
    }
    func testRenewalOnlyChangesReviewedRouteAndRequiresFreshManualAuthorization() async throws {
        for second in [false, true] {
            let original = try await profile()
            let access = ServerAccess(store: store)
            try access.choose(original, alternate: second)
            let candidate = try leaf(original, second: second, system: !second)
            let probe = changed(candidate)
            await access.check(probe)?.value
            let prompt = try XCTUnwrap(access.review)
            XCTAssertEqual(prompt.previous, second ? original.alternate?.fingerprint : original.fingerprint)
            access.compared = true
            await access.approve(prompt, probe: probe)?.value
            XCTAssertEqual(access.renewal, prompt)
            XCTAssertNil(access.read(.renew(prompt)))
            access.key = "renewed-test"
            XCTAssertNil(access.read(.saved))
            XCTAssertNil(access.read(.replace))
            XCTAssertNil(access.read(.attach))
            XCTAssertNil(access.read())
            await access.read(.renew(prompt))?.value
            XCTAssertNil(access.renewal)
            XCTAssertNil(access.verified)
            XCTAssertTrue(access.key.isEmpty)
            XCTAssertTrue(access.stored)
            XCTAssertNotNil(access.value)
            let saved = try XCTUnwrap(access.selected)
            XCTAssertEqual(original.id, saved.id)
            XCTAssertNotEqual(original.revision, saved.revision)
            XCTAssertEqual(original.identity, saved.identity)
            XCTAssertTrue(saved.matches(candidate, alternate: second))
            let primary = try await store.secret(for: saved)
            let other = try await store.alternateSecret(for: saved)
            XCTAssertEqual(primary, Data((second ? "synthetic" : "renewed-test").utf8))
            XCTAssertEqual(other, Data((second ? "renewed-test" : "remote-test").utf8))
            if second { XCTAssertEqual(saved.fingerprint, original.fingerprint) }
            else { XCTAssertEqual(saved.alternate, original.alternate) }
            do { _ = try await store.secret(for: original); XCTFail() }
            catch { XCTAssertEqual(error as? ProfileIssue, .changed) }
            try await store.removeProfile(saved)
        }
    }

    func testFailedRenewalOrObsoleteProfileCannotPublishOrCommit() async throws {
        for failure in [ReadFailure.identity, .denied, .invalid] {
            let original = try await profile()
            let access = ServerAccess(store: store)
            try access.choose(original)
            let probe = changed(try leaf(original), failure: failure)
            await access.check(probe)?.value
            let prompt = try XCTUnwrap(access.review)
            access.compared = true
            await access.approve(prompt, probe: probe)?.value
            var latest = original
            if failure == .invalid {
                latest = original.renewed()
                try await store.write(latest, key: Data("other-key".utf8), replacing: original)
            }
            access.key = "renewed-test"
            await access.read(.renew(prompt))?.value
            if failure == .invalid { XCTAssertEqual(access.issue, .changed) }
            else { XCTAssertEqual(access.failure, failure) }
            XCTAssertNil(access.value)
            XCTAssertNil(access.verified)
            XCTAssertNil(access.path)
            XCTAssertNil(access.renewal)
            let saved = try await store.profiles()
            XCTAssertEqual(saved, [latest])
            try await store.removeProfile(latest)
        }
    }

    func testCancelledRenewalAndSameHostReopenRejectOldSaveAction() async throws {
        let original = try await profile()
        let access = ServerAccess(store: store)
        let candidate = try leaf(original)
        let probe = changed(candidate)
        try access.choose(original)
        await access.check(probe)?.value
        let first = try XCTUnwrap(access.review)
        access.compared = true
        await access.approve(first, probe: probe)?.value
        access.key = "renewed-test"
        let task = try XCTUnwrap(access.read(.renew(first)))
        access.cancel(try XCTUnwrap(access.attempt))
        await task.value
        XCTAssertNil(access.value)
        XCTAssertNil(access.renewal)
        XCTAssertTrue(access.key.isEmpty)
        try access.choose(original)
        await access.check(probe)?.value
        let next = try XCTUnwrap(access.review)
        access.compared = true
        await access.approve(next, probe: probe)?.value
        access.key = "renewed-test"
        XCTAssertNil(access.read(.renew(first)))
        access.reset()
        XCTAssertNil(access.read(.renew(next)))
        let rows = try await store.profiles()
        XCTAssertEqual(rows, [original])
        try await store.removeProfile(original)
    }

}
#endif
