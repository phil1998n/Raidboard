// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
@MainActor
final class AdminAccessTests: XCTestCase {
    private let store = DeviceKeychain(profileNamespace: UUID())

    private func ready() async throws -> ServerAccess {
        let access = ServerAccess(store: store)
        access.select(try ServerEndpoint("https://dashboard.invalid"))
        await access.check(SimulatorServer.probe)?.value
        access.key = "synthetic"
        await access.read(.save("North"))?.value
        await access.startUpdates(try XCTUnwrap(access.path), area: .manage, probe: SimulatorServer.probe)?.value
        return access
    }

    private func clean(_ access: ServerAccess) async throws {
        access.reset()
        for row in try await store.profiles() { try await store.removeProfile(row) }
    }

    func testOnlyReviewedHTTPSOriginAndConstrainedEntryNames() throws {
        let endpoint = try ServerEndpoint("https://dashboard.invalid:8453")
        XCTAssertEqual(AdminPage.all.count, 40)
        XCTAssertEqual(Set(AdminPage.all.map(\.path)).count, 40)
        for page in AdminPage.all {
            let url = try XCTUnwrap(page.url(on: endpoint))
            XCTAssertTrue(AdminPage.allows(url, on: endpoint))
            XCTAssertEqual(url.path, page.path)
        }
        for other in ["http://dashboard.invalid:8453", "https://dashboard.invalid", "https://dashboard.invalid:8454",
                      "https://dashboard.invalid.other:8453", "https://foo@dashboard.invalid:8453",
                      "https://foo:abc@dashboard.invalid:8453", "file:///tmp/file", "about:blank"] {
            XCTAssertFalse(AdminPage.allows(try XCTUnwrap(URL(string: other)), on: endpoint))
        }
        for name in ["", " ", "..", ".", "../foo", "a%20b", "x\r\n", "a&b", "a#b", "naïve", "a:b", "a=b", "a?b"] {
            XCTAssertNil(AdminPage.sharePath(name))
            XCTAssertNil(AdminPage.templatePath(name))
        }
        XCTAssertEqual(AdminPage.sharePath("My media"), "/Shares/Share?name=My%20media")
        XCTAssertEqual(AdminPage.templatePath("plex_1.2-a"), "/Docker/UpdateContainer?xmlTemplate=edit:/boot/config/plugins/dockerMan/templates-user/my-plex_1.2-a.xml")
        XCTAssertNil(AdminPage.templatePath("-bad"))
    }

    func testDeniedOrReplayedDeviceApprovalCannotOpenAWebSession() async throws {
        let access = try await ready()
        let request = try XCTUnwrap(access.beginAdmin(.dashboard))
        XCTAssertNil(access.beginAdmin(.dashboard))
        request.finishAuthentication(false)
        request.finishAuthentication(true)
        XCTAssertFalse(request.approved)
        XCTAssertNil(request.certificate)
        request.close()
        let next = try XCTUnwrap(access.beginAdmin(.dashboard))
        request.finishAuthentication(true)
        XCTAssertFalse(next.approved)
        XCTAssertFalse(request.approved)
        next.close()
        try await clean(access)
    }

    func testLateDeviceApprovalCannotOutliveProfilePathOrFreshness() async throws {
        for reason in 0...4 {
            let access = try await ready()
            let request = try XCTUnwrap(access.beginAdmin(.dashboard))
            let run = try XCTUnwrap(access.updatesID)
            let path = try XCTUnwrap(access.path)
            switch reason {
            case 0: request.close()
            case 1: access.reset()
            case 2:
                access.acceptUpdate(run, value: nil, stale: true)
                access.acceptUpdate(run, value: access.value, stale: false)
            case 3: access.simulatePathChange(path)
            default: try await store.removeProfile(XCTUnwrap(access.selected))
            }
            request.finishAuthentication(true)
            await request.prepare(probe: SimulatorServer.probe)
            XCTAssertFalse(request.valid, "reason \(reason)")
            XCTAssertNil(request.certificate)
            try await clean(access)
        }
    }

    func testTemplatePreflightRejectsNamesThatOnlyMatchAfterTrimming() async throws {
        for replacement in [#""names":["//notes"]"#, #""names":["/notes "]"#] {
            let access = try await ready()
            let run = try XCTUnwrap(access.updatesID)
            await access.showArea(.containers, during: run)?.value
            let item = try XCTUnwrap(access.value?.containers.first)
            let request = try XCTUnwrap(access.beginAdmin(try XCTUnwrap(AdminPage.template(item))))
            request.finishAuthentication(true)
            await request.prepare { endpoint, certificate in
                guard case .ready(let channel) = try await SimulatorServer.probe(endpoint, expected: certificate)
                    else { throw ReadFailure.invalid }
                return .ready(VerifiedServer(certificate: channel.certificate) { query in
                    let reply = try await channel.transfer(query)
                    let text = String(decoding: reply.data, as: UTF8.self)
                        .replacingOccurrences(of: #""names":["/notes"]"#, with: replacement)
                    return ServerReply(url: reply.url, status: 200, mime: reply.mime, data: Data(text.utf8))
                })
            }
            XCTAssertFalse(request.valid)
            XCTAssertNil(request.certificate)
            try await clean(access)
        }
    }

    func testExactEditorTargetsAreUsableWithAConfirmedProfile() async throws {
        let access = try await ready()
        let run = try XCTUnwrap(access.updatesID)
        let share = try XCTUnwrap(access.value?.shares.items?.first)
        let settings = try XCTUnwrap(access.beginAdmin(try XCTUnwrap(AdminPage.share(share))))
        settings.finishAuthentication(true)
        await settings.prepare(probe: SimulatorServer.probe)
        XCTAssertTrue(settings.valid)
        await access.showArea(.containers, during: run)?.value
        XCTAssertFalse(settings.valid)
        let item = try XCTUnwrap(access.value?.containers.first)
        let template = try XCTUnwrap(access.beginAdmin(try XCTUnwrap(AdminPage.template(item))))
        template.finishAuthentication(true)
        await template.prepare(probe: SimulatorServer.probe)
        XCTAssertTrue(template.valid)
        try await clean(access)
    }

    func testPreparedPageIsRevokedAndCannotReopenAfterReset() async throws {
        let access = try await ready()
        let request = try XCTUnwrap(access.beginAdmin(.dashboard))
        request.finishAuthentication(true)
        await request.prepare(probe: SimulatorServer.probe)
        XCTAssertTrue(request.valid)
        XCTAssertEqual(request.certificate?.endpoint, access.endpoint)
        access.reset()
        XCTAssertFalse(request.valid)
        XCTAssertNil(request.certificate)
        try await clean(access)
    }
}
#endif
