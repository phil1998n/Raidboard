// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import XCTest
@testable import Raidboard

#if DEBUG && targetEnvironment(simulator)
final class HTTPSReadTests: XCTestCase {
    private func channel(_ mode: String) throws -> (HTTPSReadTransport, URLRequest) {
        let endpoint = try ServerEndpoint("https://\(mode).invalid")
        let transport = HTTPSReadTransport(endpoint: endpoint, localProtocol: OfflineProtocol.self, simulateVerified: true)
        let request = try ServerQuery.identity.request(for: endpoint, key: "synthetic-only")
        return (transport, request)
    }

    func testCredentialRequestCannotStartBeforeAnonymousCheck() async throws {
        let endpoint = try ServerEndpoint("https://exact.invalid")
        let transport = HTTPSReadTransport(endpoint: endpoint, localProtocol: OfflineProtocol.self)
        let request = try ServerQuery.identity.request(for: endpoint, key: "synthetic-only")
        do { _ = try await transport.send(request); XCTFail("Key sent before preflight") }
        catch { XCTAssertEqual(error as? ReadFailure, .tls) }
    }

    func testAnonymousResponseWithoutTLSReceiptCannotUnlockKey() async throws {
        for mode in ["no-receipt", "oversize-probe"] {
            let endpoint = try ServerEndpoint("https://" + mode + ".invalid")
            let transport = HTTPSReadTransport(endpoint: endpoint, localProtocol: OfflineProtocol.self)
            do { _ = try await transport.check(); XCTFail("Unverified reply accepted") }
            catch { XCTAssertEqual(error as? ReadFailure, mode == "no-receipt" ? .tls : .invalid) }
            let request = try ServerQuery.identity.request(for: endpoint, key: "synthetic-only")
            do { _ = try await transport.send(request); XCTFail("Credential request after failed check") }
            catch { XCTAssertEqual(error as? ReadFailure, .tls) }
        }
    }

    func testNameResolutionIsDistinctFromConnectionAndTrustFailures() async throws {
        for (host, expected) in [("dns", ReadFailure.resolution), ("network", .connectionLost),
                                 ("refused", .connectionLost), ("date", .tlsDate), ("timeout", .unavailable)] {
            let (transport, request) = try channel(host)
            do { _ = try await transport.send(request); XCTFail() }
            catch { XCTAssertEqual(error as? ReadFailure, expected) }
        }
    }

    func testFreshSessionHasNoSharedCredentialCookieOrCacheState() {
        let config = HTTPSReadTransport.configuration()
        XCTAssertNil(config.urlCredentialStorage)
        XCTAssertNil(config.httpCookieStorage)
        XCTAssertNil(config.urlCache)
        XCTAssertFalse(config.httpShouldSetCookies)
        XCTAssertFalse(config.waitsForConnectivity)
        XCTAssertEqual(config.requestCachePolicy, .reloadIgnoringLocalCacheData)
    }

    func testBoundedSessionAcceptsExactLimitAndRejectsOversizeEvenWithoutLength() async throws {
        let (transport, request) = try channel("exact")
        let accepted = try await transport.send(request)
        XCTAssertEqual(accepted.data.count, 1_048_576)
        XCTAssertEqual(accepted.status, 200)
        for mode in ["advertised", "streamed"] {
            let (transport, request) = try channel(mode)
            do { _ = try await transport.send(request); XCTFail(mode) }
            catch { XCTAssertEqual(error as? ReadFailure, .invalid) }
        }
    }

    func testRedirectPolicyRefusesSameAndDifferentHost() async throws {
        let (transport, request) = try channel("redirect")
        let policy = ServerSessionPolicy(endpoint: try ServerEndpoint("https://redirect.invalid"), expected: nil)
        let session = URLSession(configuration: HTTPSReadTransport.configuration())
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: request)
        let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 307,
                                                     httpVersion: nil, headerFields: nil))
        for url in ["https://redirect.invalid/new", "https://other.invalid/graphql", "http://redirect.invalid/"] {
            var next = request
            next.url = URL(string: url)
            let forwarded = await policy.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                    newRequest: next)
            XCTAssertNil(forwarded)
            do { _ = try await transport.send(next); XCTFail() }
            catch { XCTAssertEqual(error as? ReadFailure, .identity) }
        }
    }

    func testURLSessionRunsTheWholeReaderAgainstProcessLocalReplies() async throws {
        let endpoint = try ServerEndpoint("https://overview.invalid")
        let channel = HTTPSReadTransport(endpoint: endpoint, localProtocol: OfflineProtocol.self, simulateVerified: true)
        let reader = try ServerReader(endpoint: endpoint, key: Data("synthetic-only".utf8), send: channel.send)
        let snapshot = try await reader.snapshot()
        XCTAssertEqual(snapshot.identity, .init(id: "info:demo", hostname: "Test Lab"))
        XCTAssertEqual(snapshot.value.capacity, 2048)
        XCTAssertEqual(snapshot.value.machines.count, 0)
        XCTAssertEqual(snapshot.value.canReadVMs, false)
    }

    func testTLSAndConnectionLossDuringOptionalReadDiscardTheSnapshot() async throws {
        for mode in ["certificate", "lost"] {
            let endpoint = try ServerEndpoint("https://\(mode).invalid")
            let channel = HTTPSReadTransport(endpoint: endpoint, localProtocol: OfflineProtocol.self, simulateVerified: true)
            let reader = try ServerReader(endpoint: endpoint, key: Data("synthetic-only".utf8), send: channel.send)
            do { _ = try await reader.read(); XCTFail("Published after failure: " + mode) }
            catch { XCTAssertEqual(error as? ReadFailure, mode == "certificate" ? .tls : .connectionLost) }
        }
    }

    func testCancellationAbortsTheInProcessLoad() async throws {
        let (transport, request) = try channel("stalled")
        let pending = Task { try await transport.send(request) }
        try await Task.sleep(for: .milliseconds(50))
        pending.cancel()
        do { _ = try await pending.value; XCTFail() }
        catch is CancellationError {}
        catch { XCTFail("Expected cancellation") }
    }
}

/// Installed on a single ephemeral session. No socket, DNS or system-wide registration.
private final class OfflineProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url, let host = url.host, host.hasSuffix(".invalid") else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let anonymous = ["no-receipt.invalid", "oversize-probe.invalid"].contains(host)
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), anonymous ? nil : "synthetic-only")
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        let body = request.httpBody ?? request.httpBodyStream.map { stream -> Data in
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = stream.read(&buffer, maxLength: 4096)
            return Data(buffer.prefix(max(0, count)))
        }
        if anonymous { XCTAssertEqual(body, Data(#"{"query":"{__typename}"}"#.utf8)) }
        let limit = 1_048_576
        var headers = ["Content-Type": "application/json; charset=utf-8"]
        let data: Data
        switch host {
        case "no-receipt.invalid": data = Data(#"{"data":{"__typename":"Query"}}"#.utf8)
        case "oversize-probe.invalid": data = Data(repeating: 32, count: ServerProbe.limit + 1)
        case "dns.invalid", "network.invalid", "date.invalid":
            let code: URLError.Code = host == "dns.invalid" ? .cannotFindHost :
                (host == "network.invalid" ? .networkConnectionLost : .serverCertificateHasBadDate)
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        case "refused.invalid", "timeout.invalid":
            let code: URLError.Code = host == "refused.invalid" ? .cannotConnectToHost : .timedOut
            client?.urlProtocol(self, didFailWithError: URLError(code))
            return
        case "stalled.invalid": return
        case "exact.invalid": data = Data(repeating: 32, count: limit)
        case "advertised.invalid": headers["Content-Length"] = String(limit + 1); data = Data()
        case "streamed.invalid": data = Data(repeating: 32, count: limit + 1)
        case "overview.invalid", "certificate.invalid", "lost.invalid":
            guard let body, let payload = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                  let name = payload["operationName"] as? String else {
                client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                return
            }
            let info = #""info":{"id":"info:demo","os":{"hostname":"Test Lab"},"versions":{"core":{"unraid":"7.2.0","api":"4.37.5"}}}"#
            let row: String
            switch name {
            case "Identity": row = info
            case "Me" where host != "overview.invalid":
                row = #""me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]},{"resource":"VMS","actions":["READ_ANY"]}]}"#
            case "VirtualMachines":
                let code: URLError.Code = host == "certificate.invalid" ? .serverCertificateUntrusted : .networkConnectionLost
                client?.urlProtocol(self, didFailWithError: URLError(code))
                return
            case "Me":
                row = #""me":{"roles":["VIEWER"],"permissions":[{"resource":"INFO","actions":["READ_ANY"]},{"resource":"ARRAY","actions":["READ_ANY"]}]}"#
            case "System": row = info + #","metrics":{}"#
            case "Array":
                row = #""array":{"state":"STARTED","capacity":{"kilobytes":{"total":"2","free":"1","used":"1"}},"disks":[],"parities":[],"caches":[],"parityCheckStatus":{"status":"NEVER_RUN"}}"#
            default: XCTFail("Unexpected request"); row = ""
            }
            data = Data(#"{"data":{\#(row)}}"#.utf8)
        default:
            XCTFail("Unexpected target")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }
}
#endif
