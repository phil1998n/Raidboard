// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Security

/// Unraid's web GUI authenticates the user. The request is fixed before WebKit opens.
struct ServerLogin: Identifiable {
    let id = UUID()
    let certificate: ServerCertificate
    let allowControl: Bool
    let url: URL
    let state: String
    let redirect: String
    let deadline = ContinuousClock.now.advanced(by: .seconds(600))

    init(certificate: ServerCertificate, allowControl: Bool = true) throws {
        guard certificate.endpoint.url.scheme == "https" else { throw ReadFailure.invalid }
        self.certificate = certificate
        self.allowControl = allowControl
        let scopes = ["role:viewer"] + (allowControl ? ServerArea.allCases.map { $0.rawValue.lowercased() + ":update" } : [])
        var random = [UInt8](repeating: 0, count: 24)
        guard SecRandomCopyBytes(kSecRandomDefault, random.count, &random) == errSecSuccess,
              var target = URLComponents(url: certificate.endpoint.url, resolvingAgainstBaseURL: false) else {
            throw ReadFailure.invalid
        }
        state = Data(random).base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
        // The navigation delegate consumes this URL. No loopback listener or custom scheme.
        redirect = "http://localhost:\(Int.random(in: 49152...65535))/callback"
        target.path = "/ApiKeyAuthorize"
        target.queryItems = [URLQueryItem(name: "name", value: "Raidboard"),
                             URLQueryItem(name: "description", value: "Raidboard for iOS"),
                             URLQueryItem(name: "scopes", value: scopes.joined(separator: ",")),
                             URLQueryItem(name: "redirect_uri", value: redirect),
                             URLQueryItem(name: "state", value: state)]
        guard let page = target.url else { throw ReadFailure.invalid }
        url = page
    }

    var origin: String { String(certificate.endpoint.url.absoluteString.dropLast("/graphql".count)) }

    var valid: Bool { certificate.expiry > Date() && ContinuousClock.now < deadline }

    func allows(_ target: URL) -> Bool {
        valid && target.scheme == "https" && target.host == url.host &&
        (target.port ?? 443) == (url.port ?? 443) && target.user == nil && target.password == nil
    }

    func key(from callback: URL) -> String? {
        guard valid, callback.absoluteString.utf8.count <= 2048,
              callback.absoluteString.hasPrefix(redirect + "?"), callback.fragment == nil,
              let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems,
              items.count == 2, items.first(where: { $0.name == "state" })?.value == state,
              let key = items.first(where: { $0.name == "api_key" })?.value,
              (1...512).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return key
    }
}

/// A fresh Unraid session may redirect authorization to /login and then
/// forget the return target. Allow exactly one return to our original URL.
struct LoginReturn {
    private var sawLogin = false
    private var resumed = false

    static func loginPage(_ url: URL) -> Bool { url.path == "/login" || url.path == "/login/" }

    mutating func resume(_ session: ServerLogin, at url: URL, response: Bool,
                         authenticated: Bool, mainFrame: Bool) -> URL? {
        guard authenticated, mainFrame, !resumed, session.allows(url) else { return nil }
        if Self.loginPage(url) {
            if response { sawLogin = true }
            return nil
        }
        guard sawLogin else { return nil }
        if url.path == "/ApiKeyAuthorize" || url.path == "/ApiKeyAuthorize/" {
            // The server already returned to authorization on its own.
            resumed = true
            return nil
        }
        resumed = true
        return session.url
    }
}
