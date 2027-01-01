// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI
import WebKit

struct ServerLoginScreen: View {
    let session: ServerLogin
    let access: ServerAccess
    @Environment(\.scenePhase) private var lifecycle
    @State private var opened = false

    var body: some View {
        NavigationStack {
            VStack {
                Text(verbatim: session.origin)
                    .font(.footnote.monospaced()).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal).accessibilityIdentifier("loginOrigin")
                if access.login?.id == session.id {
                    #if DEBUG && targetEnvironment(simulator)
                    if SimulatorServer.enabled {
                        Text("Offline simulation")
                        Button("Approve test access") {
                            guard lifecycle == .active else { return }
                            let response = session.redirect + "?state=\(session.state)&api_key=synthetic"
                            access.endLogin(session, callback: URL(string: response))
                        }.accessibilityIdentifier("offlineGrant")
                    } else { page }
                    #else
                    page
                    #endif
                }
            }
            .navigationTitle("Sign in to Unraid")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { access.endLogin(session, callback: nil) }
                        .accessibilityIdentifier("cancelLogin")
                }
            }
        }
        .coveredWhenInactive()
        .interactiveDismissDisabled()
        .task {
            #if DEBUG && targetEnvironment(simulator)
            if SimulatorServer.enabled {
                if ProcessInfo.processInfo.arguments.contains("-RBHomePathLoss"), let id = access.path {
                    access.simulatePathChange(id)
                    return
                }
                if ProcessInfo.processInfo.arguments.contains("-RBHomeWebLoss") {
                    let error = URLError(.appTransportSecurityRequiresSecureConnection,
                                         userInfo: [NSLocalizedDescriptionKey: "synthetic"])
                    access.endLogin(session, callback: nil, failed: true, diagnosis: .web(error))
                    return
                }
            }
            #endif
            do { try await Task.sleep(until: session.deadline, clock: .continuous) } catch { return }
            access.endLogin(session, callback: nil, failed: true)
        }
    }

    @ViewBuilder private var page: some View {
        if opened {
            UnraidPage(session: session, access: access)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .privacySensitive()
        } else {
            List {
                Text("Enter your credentials only on your Unraid page. Approving access creates an API key on the server.")
                if session.allowControl {
                    Text("Request access to view the server and control the array, containers, VMs and notifications.")
                } else {
                    Text("Request access to view the server.")
                }
                Button("Open Unraid sign-in") {
                    guard lifecycle == .active else { return }
                    opened = true
                }
            }
        }
    }
}

private struct UnraidPage: UIViewRepresentable {
    let session: ServerLogin
    let access: ServerAccess

    func makeCoordinator() -> Coordinator { Coordinator(session: session, access: access) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let browser = WKWebView(frame: .zero, configuration: config)
        browser.allowsLinkPreview = false
        browser.navigationDelegate = context.coordinator
        context.coordinator.open(browser)
        return browser
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        uiView.navigationDelegate = nil
        uiView.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let session: ServerLogin
        weak var access: ServerAccess?
        private var authenticated = false
        private var redirect = LoginReturn()
        private var resuming = false
        private weak var retryNavigation: WKNavigation?

        private func resumeIfNeeded(_ webView: WKWebView, at url: URL, response: Bool) -> Bool {
            guard let original = redirect.resume(session, at: url, response: response,
                                                 authenticated: authenticated, mainFrame: true) else { return false }
            resuming = true
            Task { @MainActor [weak self, weak webView] in
                await Task.yield()
                guard let self, let webView, current, authenticated, webView.navigationDelegate === self else { return }
                retryNavigation = webView.load(URLRequest(url: original, cachePolicy: .reloadIgnoringLocalCacheData))
                if retryNavigation == nil { reject() }
            }
            return true
        }
        private var current: Bool { access?.login?.id == session.id && session.valid }

        init(session: ServerLogin, access: ServerAccess) {
            self.session = session
            self.access = access
        }

        private func reject(_ reason: ConnectionDiagnostic = ConnectionDiagnostic(.webRedirect)) {
            access?.endLogin(session, callback: nil, failed: true, diagnosis: reason)
        }

        func open(_ browser: WKWebView) {
            // Block all other origins, including network loads of the callback.
            // No script injection, form inspection, shared cookies or credential storage.
            guard let store = WKContentRuleListStore.default(),
                  let json = WebBoundary.rules(session.url) else { reject(); return }
            let id = session.id.uuidString
            store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: json) { [weak self, weak browser] rule, _ in
                store.removeContentRuleList(forIdentifier: id) { _ in }
                guard let self, self.current, let browser else { return }
                guard let rule else { self.reject(); return }
                browser.configuration.userContentController.add(rule)
                browser.load(URLRequest(url: self.session.url, cachePolicy: .reloadIgnoringLocalCacheData))
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard current, action.targetFrame?.isMainFrame == true, !action.shouldPerformDownload,
                  let url = action.request.url else { return .cancel }
            if session.allows(url) {
                if action.request.httpMethod == "GET", resumeIfNeeded(webView, at: url, response: false) {
                    return .cancel
                }
                return .allow
            }
            if authenticated, action.sourceFrame.isMainFrame, action.request.httpMethod == "GET",
               session.key(from: url) != nil {
                access?.endLogin(session, callback: url)
            } else { reject() }
            return .cancel
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            if let http = response.response as? HTTPURLResponse, http.statusCode >= 400,
               !(http.statusCode == 401 && http.url.map(LoginReturn.loginPage) == true) {
                reject(ConnectionDiagnostic(.webHTTP, code: http.statusCode))
                return .cancel
            }
            guard current, authenticated, response.isForMainFrame, response.canShowMIMEType,
                  let url = response.response.url, session.allows(url) else {
                reject()
                return .cancel
            }
            // A 302/303 may deliver only the final response to the delegate.
            if resumeIfNeeded(webView, at: url, response: true) { return .cancel }
            resuming = false
            return .allow
        }

        // A web login can use only the already approved leaf. Never
        // present or approve a new certificate inside the web view.
        func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge)
            async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard current, let trust = WebBoundary.trust(challenge, certificate: session.certificate) else {
                reject(ConnectionDiagnostic(.webTLS, .tls))
                return (.cancelAuthenticationChallenge, nil)
            }
            authenticated = true
            return (.useCredential, URLCredential(trust: trust))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            failed(navigation, error)
        }

        private func failed(_ navigation: WKNavigation?, _ error: Error) {
            let code = error as NSError
            if resuming, navigation !== retryNavigation || retryNavigation == nil,
               (code.domain == NSURLErrorDomain && code.code == NSURLErrorCancelled ||
                (code.domain == "WebKitErrorDomain" || code.domain == WKError.errorDomain) && code.code == 102) { return }
            reject(.web(error))
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            failed(navigation, error)
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { reject(ConnectionDiagnostic(.web)) }
    }
}
