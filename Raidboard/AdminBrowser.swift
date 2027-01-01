// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI
import WebKit

/// Bind all WebKit loads to the selected HTTPS authority. A navigation
/// delegate alone cannot cover images, scripts and other nested requests.
enum WebBoundary {
    static func rules(_ url: URL) -> String? {
        guard url.scheme == "https", let host = url.host, !host.isEmpty else { return nil }
        let port = url.port ?? 443
        let suffix = port == 443 ? "(:443)?" : ":\(port)"
        let escaped = host.reduce(into: "") { result, c in
            if ".[]".contains(c) { result.append("\\") }
            result.append(c)
        }
        let rules = [
            ["trigger": ["url-filter": ".*"], "action": ["type": "block"]],
            ["trigger": ["url-filter": "^https://" + escaped + suffix + "/"],
             "action": ["type": "ignore-previous-rules"]]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: rules) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func trust(_ challenge: URLAuthenticationChallenge, certificate: ServerCertificate) -> SecTrust? {
        let space = challenge.protectionSpace
        let brackets = CharacterSet(charactersIn: "[]")
        let url = certificate.endpoint.url
        guard certificate.expiry > Date(), space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host.lowercased().trimmingCharacters(in: brackets) == url.host?.trimmingCharacters(in: brackets),
              space.port == (url.port ?? 443), let trust = space.serverTrust else { return nil }
        if let target = certificate.endpoint.home, !certificate.system {
            guard (try? HomeTransport.inspect(trust, target: target, expected: certificate)) == certificate else { return nil }
        } else {
            guard (try? ServerTrust.evaluate(trust, endpoint: certificate.endpoint, expected: certificate))
                    == .verified(certificate) else { return nil }
        }
        return trust
    }
}

struct AdminBrowser: UIViewRepresentable {
    let request: AdminRequest

    func makeCoordinator() -> Coordinator { Coordinator(request) }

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

    static func dismantleUIView(_ browser: WKWebView, coordinator: Coordinator) {
        // SwiftUI can replace the temporary view used to size a sheet.
        // The enclosing page owns the approval, not this web view.
        browser.navigationDelegate = nil
        browser.stopLoading()
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        let request: AdminRequest
        private var authenticated = false

        init(_ request: AdminRequest) { self.request = request }

        func open(_ browser: WKWebView) {
            guard request.valid, let url = request.page.url(on: request.endpoint),
                  let store = WKContentRuleListStore.default(), let rules = WebBoundary.rules(url) else {
                request.close()
                return
            }
            let id = UUID().uuidString
            store.compileContentRuleList(forIdentifier: id, encodedContentRuleList: rules) { [weak self, weak browser] rule, _ in
                store.removeContentRuleList(forIdentifier: id) { _ in }
                guard let self, let browser, browser.navigationDelegate === self, request.valid else { return }
                guard let rule else { request.close(); return }
                browser.configuration.userContentController.add(rule)
                browser.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard request.valid, action.targetFrame != nil, !action.shouldPerformDownload,
                  let url = action.request.url, AdminPage.allows(url, on: request.endpoint) else {
                request.close()
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard request.valid, authenticated, response.canShowMIMEType,
                  let url = response.response.url, AdminPage.allows(url, on: request.endpoint),
                  let http = response.response as? HTTPURLResponse,
                  (200..<400).contains(http.statusCode) || (http.statusCode == 401 && LoginReturn.loginPage(url)) else {
                request.close()
                return .cancel
            }
            return .allow
        }

        func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge)
            async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard request.valid, let cert = request.certificate,
                  let trust = WebBoundary.trust(challenge, certificate: cert) else {
                request.close()
                return (.cancelAuthenticationChallenge, nil)
            }
            authenticated = true
            return (.useCredential, URLCredential(trust: trust))
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            request.close()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { request.close() }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { request.close() }
    }
}
