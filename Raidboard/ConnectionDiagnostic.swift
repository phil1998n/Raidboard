// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI
import Network

/// Device diagnostics have no free-form input. Do not retain URLs, hostnames,
/// certificate contents, error descriptions, server text or credentials.
struct ConnectionDiagnostic: Error, Equatable, Sendable {
    enum Stage: String {
        case pathLogin = "PATH-LOGIN", pathCheck = "PATH-CHECK", pathRead = "PATH-READ"
        case permission = "NW-LOCAL-DENIED", connect = "NW-CONNECT", dns = "NW-DNS", tls = "NW-TLS", trust = "TLS-CERT"
        case request = "NW-SEND", receive = "NW-RECEIVE", response = "HTTP-RESPONSE"
        case probe = "GRAPHQL-CHECK", read = "GRAPHQL-READ", url = "URLSESSION", urlATS = "URL-ATS"
        case web = "WEB-LOAD", ats = "WEB-ATS", webTLS = "WEB-TLS", webRedirect = "WEB-NAV"
        case webHTTP = "WEB-HTTP", webCallback = "WEB-CALLBACK", webTimeout = "WEB-TIMEOUT"
    }

    let stage: Stage
    let reason: ReadFailure
    let code: Int?
    let timeout: Bool
    let subsystem: Stage?
    let field: ReadingTrace.Field?

    init(_ stage: Stage, _ reason: ReadFailure = .connectionLost, code: Int? = nil,
         timeout: Bool = false, subsystem: Stage? = nil, field: ReadingTrace.Field? = nil) {
        self.stage = stage
        self.reason = reason
        self.code = code
        self.timeout = timeout
        self.subsystem = subsystem
        self.field = field
    }

    var label: String {
        var result = stage == .connect ? "NW-TCP/TLS" : stage.rawValue
        if let field { result += " " + field.rawValue }
        if timeout { result += "-TIMEOUT" }
        if let subsystem { result += " " + (subsystem == .connect ? "POSIX" : subsystem.rawValue) }
        return result + (code.map { " (\($0))" } ?? "")
    }

    static func network(_ error: NWError) -> Self {
        switch error {
        case .posix(let value): return Self(.connect, code: Int(value.rawValue))
        case .dns(let value): return Self(.dns, .resolution, code: Int(value))
        case .tls(let value): return Self(.tls, .tls, code: Int(value))
        default: return Self(.connect)
        }
    }

    static func web(_ error: Error) -> Self {
        let value = error as NSError
        guard value.domain == NSURLErrorDomain else { return Self(.web) }
        switch value.code {
        case NSURLErrorAppTransportSecurityRequiresSecureConnection: return Self(.ats, .tls, code: value.code)
        case -1206 ... -1200: return Self(.webTLS, .tls, code: value.code)
        default: return Self(.web, code: value.code)
        }
    }

    var explanation: LocalizedStringKey {
        switch stage {
        case .pathLogin: "The network changed during sign-in. Check the server again before signing in."
        case .pathCheck, .pathRead: "The network path changed. Check the address again."
        case .webTLS: "The sign-in page could not verify the selected certificate."
        case .ats: "iOS blocked the sign-in page. You can enter an API key instead."
        case .webRedirect, .webCallback: "Sign-in left the approved address or returned an invalid response."
        case .webHTTP, .webTimeout, .web: "The Unraid sign-in page could not finish loading. You can use an API key."
        case .permission: "Allow Local Network in Settings › Apps › Raidboard, then try again."
        case .connect: "The server did not accept the connection. Check the address and port."
        case .request, .receive: "The server connection closed during the request."
        case .response where reason == .identity: reason.serverMessage
        case .response: "The server did not return a usable HTTP response."
        case .probe: "No compatible GraphQL response was received. Check the Unraid API and port."
        case .read where reason == .connectionLost || reason == .unavailable: "The API connection was interrupted while reading server data."
        default: reason.serverMessage
        }
    }
}

struct ConnectionNotice: View {
    let issue: ConnectionDiagnostic

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(issue.explanation).foregroundStyle(.red)
                .accessibilityIdentifier(issue.reason == .certificateChanged ? "serverChanged" : "serverFailure")
            Text(verbatim: issue.label).font(.footnote.monospaced()).foregroundStyle(.secondary)
                .accessibilityIdentifier("connectionStage")
        }
    }
}
