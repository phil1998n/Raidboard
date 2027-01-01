// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

@MainActor
final class ServerAccessTests: XCTestCase {
    private func ready(_ target: ServerEndpoint, system: Bool = true) -> VerifiedServer {
        let cert = ServerCertificate(endpoint: target, fingerprint: "lab", expiry: .distantFuture, system: system)
        return VerifiedServer(certificate: cert, transfer: { _ in throw ReadFailure.denied })
    }

    func testInterruptedProbeCannotCompleteAfterSameAddressIsReopened() async throws {
        let endpoint = try ServerEndpoint("https://lab.invalid")
        let gate = ServerAccess()
        let blocked = DelayedProbe()
        let initial = ready(endpoint)
        gate.select(endpoint)
        let old = try XCTUnwrap(gate.check { _, _ in await blocked.wait(); return .ready(initial) })
        let oldPath = try XCTUnwrap(gate.path)
        gate.reset()
        gate.select(endpoint)
        let new = try XCTUnwrap(gate.check { _, _ in .review(.init(endpoint: endpoint, fingerprint: "new",
                                                                    expiry: .distantFuture, system: false)) })
        await new.value
        await blocked.release()
        await old.value
        gate.networkChanged(oldPath)
        XCTAssertEqual(gate.review?.certificate.fingerprint, "new")
        XCTAssertNil(gate.verified)
        XCTAssertNil(gate.failure)
    }

    func testOldApprovalCannotAuthorizeReplacementOrNetworkChange() async throws {
        let endpoint = try ServerEndpoint("https://lab.invalid")
        let gate = ServerAccess()
        let leaf = ready(endpoint, system: false)
        gate.select(endpoint)
        let probe = try XCTUnwrap(gate.check { _, _ in .review(leaf.certificate) })
        await probe.value
        let first = try XCTUnwrap(gate.review)
        XCTAssertNil(gate.approve(first) { _, _ in .ready(leaf) })
        gate.compared = true
        gate.networkChanged(try XCTUnwrap(gate.path))
        XCTAssertNil(gate.review)
        XCTAssertFalse(gate.compared)
        let second = try XCTUnwrap(gate.check { _, _ in .review(leaf.certificate) })
        await second.value
        gate.compared = true
        XCTAssertNil(gate.approve(first) { _, _ in .ready(leaf) })
        let current = try XCTUnwrap(gate.review)
        let replacement = ready(endpoint)
        let read = try XCTUnwrap(gate.approve(current) { _, _ in .ready(replacement) })
        await read.value
        XCTAssertEqual(gate.failure, .certificateChanged)
        XCTAssertNil(gate.verified)
        XCTAssertNil(gate.review)
    }

    func testNoPrivateTrustWithoutReviewAndNoForeignReceipt() async throws {
        let endpoint = try ServerEndpoint("https://lab.invalid")
        let other = try ServerEndpoint("https://other.invalid")
        for bad in [ready(endpoint, system: false), ready(other)] {
            let gate = ServerAccess()
            gate.select(endpoint)
            let token = try XCTUnwrap(gate.check { _, _ in .ready(bad) })
            await token.value
            XCTAssertNil(gate.verified)
            XCTAssertNotNil(gate.failure)
        }
    }

    func testPathChangeDropsSecretAndLateReplyAndExpiredTrust() async throws {
        let target = try ServerEndpoint("https://lab.invalid")
        let gate = ServerAccess()
        gate.select(target)
        let trusted = ready(target)
        let read = try XCTUnwrap(gate.check { _, _ in .ready(trusted) })
        await read.value
        gate.key = "fiction"
        gate.networkChanged(try XCTUnwrap(gate.path))
        XCTAssertTrue(gate.key.isEmpty)
        XCTAssertNil(gate.verified)
        XCTAssertNil(gate.read())
        let delayed = DelayedProbe()
        let slow = VerifiedServer(certificate: trusted.certificate, transfer: { _ in
            await delayed.wait()
            throw ReadFailure.denied
        })
        let again = try XCTUnwrap(gate.check { _, _ in .ready(slow) })
        await again.value
        gate.key = "fiction"
        let task = try XCTUnwrap(gate.read())
        gate.networkChanged(try XCTUnwrap(gate.path))
        await delayed.release()
        await task.value
        XCTAssertNil(gate.value)
        XCTAssertNil(gate.verified)
        XCTAssertEqual(gate.failure, .connectionLost)
        let expired = ServerCertificate(endpoint: target, fingerprint: "expired", expiry: .distantPast, system: true)
        let last = try XCTUnwrap(gate.check { _, _ in .ready(VerifiedServer(certificate: expired, transfer: slow.transfer)) })
        await last.value
        XCTAssertNil(gate.verified)
        XCTAssertEqual(gate.failure, .tls)
    }
}

private actor DelayedProbe {
    private var gate: CheckedContinuation<Void, Never>?
    private var released = false
    func wait() async {
        if !released { await withCheckedContinuation { gate = $0 } }
    }
    func release() { released = true; gate?.resume(); gate = nil }
}
