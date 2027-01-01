// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

@MainActor
final class ServerLoginTests: XCTestCase {
    private func login() throws -> ServerLogin {
        try ServerLogin(certificate: ServerCertificate(endpoint: ServerEndpoint("https://lab.invalid:8443"),
                        fingerprint: "lab", expiry: .distantFuture, system: true))
    }

    func testReturnFromLoginIsExactBoundAndSingleUse() throws {
        let session = try login()
        XCTAssertEqual(session.origin, "https://lab.invalid:8443")
        var flow = LoginReturn()
        func response(_ path: String, trusted: Bool = true, main: Bool = true) -> URL? {
            flow.resume(session, at: URL(string: path)!, response: true, authenticated: trusted, mainFrame: main)
        }
        let base = session.origin
        XCTAssertNil(response(base + "/Dashboard"))
        XCTAssertNil(response(base + "/login?retry=1"))
        XCTAssertNil(response(base + "/login/"))
        XCTAssertNil(response("https://other.invalid:8443/Dashboard"))
        XCTAssertNil(response("https://lab.invalid/Dashboard"))
        XCTAssertNil(response("http://lab.invalid:8443/Dashboard"))
        XCTAssertNil(response(base + "/Dashboard", trusted: false))
        XCTAssertNil(response(base + "/Dashboard", main: false))
        XCTAssertEqual(response(base + "/Dashboard"), session.url)
        XCTAssertNil(response(base + "/login"))
        XCTAssertNil(response(base + "/Dashboard"))
        var recovered = LoginReturn()
        for url in [URL(string: base + "/login")!, session.url, URL(string: base + "/Dashboard")!] {
            XCTAssertNil(recovered.resume(session, at: url, response: true, authenticated: true, mainFrame: true))
        }
    }

    func testHTTPSRequestsAndroidControlScopesOnceAndKeepsStrictOrigin() throws {
        let session = try login()
        let url = try XCTUnwrap(URLComponents(url: session.url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(url.path, "/ApiKeyAuthorize")
        XCTAssertEqual(url.queryItems?.filter { $0.name == "scopes" }.map(\.value), ["role:viewer,array:update,docker:update,vms:update,notifications:update"])
        XCTAssertTrue(session.allows(session.url))
        XCTAssertNotEqual(session.state, try login().state)
        XCTAssertEqual(session.state.count, 32)
        for link in ["https://lab.invalid", "http://lab.invalid:8443", "https://lab.invalid.evil:8443",
                     "https://name@lab.invalid:8443", "file:///test", "https://lab.invalid:8444"] {
            XCTAssertFalse(session.allows(try XCTUnwrap(URL(string: link))))
        }
    }

    func testDecliningControlLimitsOnlyThisLoginAndNeverChangesAnOpenRequest() async throws {
        let cert = try login().certificate
        let access = ServerAccess()
        access.select(cert.endpoint)
        await access.check { _, _ in
            .ready(VerifiedServer(certificate: cert, transfer: { _ in throw ReadFailure.denied }))
        }?.value
        XCTAssertTrue(access.allowControl)
        access.allowControl = false
        let viewer = try XCTUnwrap(access.beginLogin())
        access.allowControl = true
        let items = try XCTUnwrap(URLComponents(url: viewer.url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.filter { $0.name == "scopes" }.map(\.value), ["role:viewer"])
        XCTAssertFalse(viewer.allowControl)
        access.endLogin(viewer, callback: nil)
        access.allowControl = false
        access.select(try ServerEndpoint("https://elsewhere.invalid"))
        XCTAssertTrue(access.allowControl)
    }

    func testCallbackCannotSubstituteTargetStateOrKey() throws {
        let session = try login()
        let query = "?state=\(session.state)&api_key=synthetic"
        let base = session.redirect
        XCTAssertEqual(session.key(from: try XCTUnwrap(URL(string: base + query))), "synthetic")
        for raw in [base + query + "&state=extra", base + query + "&api_key=extra", base + query + "#fragment",
                    base + query + "%0a", base + query + String(repeating: "A", count: 513),
                    base + "/suffix" + query, base + "?state=stale&api_key=synthetic",
                    base + "?state=\(session.state)&api_key=", "http://localhost:80/callback" + query,
                    "https://lab.invalid:8443/callback" + query,
                    base.replacingOccurrences(of: "localhost", with: "x@localhost") + query] {
            XCTAssertNil(session.key(from: try XCTUnwrap(URL(string: raw))))
        }
    }

    func testCallbackAfterCancellationOrNetworkChangeCannotRestoreKey() async throws {
        let access = ServerAccess()
        XCTAssertNil(access.beginLogin())
        let cert = try login().certificate
        access.select(cert.endpoint)
        await access.check { _, _ in
            .ready(VerifiedServer(certificate: cert, transfer: { _ in throw ReadFailure.denied }))
        }?.value
        access.key = "previous"
        let first = try XCTUnwrap(access.beginLogin())
        XCTAssertTrue(access.key.isEmpty)
        access.endLogin(first, callback: nil)
        let second = try XCTUnwrap(access.beginLogin())
        access.endLogin(first, callback: URL(string: first.redirect + "?state=\(first.state)&api_key=first"))
        XCTAssertTrue(access.key.isEmpty)
        XCTAssertEqual(access.login?.id, second.id)
        access.networkChanged(try XCTUnwrap(access.path))
        access.endLogin(second, callback: URL(string: second.redirect + "?state=\(second.state)&api_key=second"))
        XCTAssertTrue(access.key.isEmpty)
        XCTAssertNil(access.login)
    }
}
