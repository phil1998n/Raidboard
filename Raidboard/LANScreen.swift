// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import SwiftUI

struct LANScreen: View {
    @Environment(\.scenePhase) private var lifecycle
    @State private var flow: LANFlow
    @State private var showingConsent = false
    @FocusState private var focused: Bool
    let back: () -> Void
    let close: () -> Void

    init(address: LANAddress, back: @escaping () -> Void, close: @escaping () -> Void) {
        self.back = back
        self.close = close
        if address.pinned {
            _flow = State(initialValue: LANFlow(address, observe: ServerPathWatch.device(for: address.endpoint), openPinned: { pin in
                #if DEBUG && targetEnvironment(simulator)
                if SimulatorServer.enabled { return LANFixture(target: pin.target) }
                #endif
                return PinnedLANSocket(pin)
            }))
        } else {
            _flow = State(initialValue: LANFlow(address, observe: ServerPathWatch.device(for: address.endpoint), open: { target in
                #if DEBUG && targetEnvironment(simulator)
                if SimulatorServer.enabled { return LANFixture(target: target) }
                #endif
                return HomeTransport.open(target)
            }))
        }
    }

    private var simulate: (() -> Void)? {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled { return { flow.simulateLoss() } }
        #endif
        return nil
    }

    var body: some View {
        Group {
            if let value = flow.value, !flow.busy {
                let refreshID = flow.refreshID
                ServerDashboard(value: value, endpoint: flow.address.endpoint, label: nil, stored: false,
                                showAddress: true, openHistory: nil, openUsage: nil, openLogs: nil,
                                readAt: flow.readAt, navigation: flow.navigation, stale: false,
                                updating: false, updatesID: nil, checkingArea: false,
                                showArea: { _, _ in }, beginUpdates: nil, stopUpdates: { _ in },
                                refresh: refreshID == nil ? nil : {
                                    guard lifecycle == .active, flow.refreshID == refreshID,
                                          flow.requestRefresh() != nil else { return }
                                    showingConsent = true
                                },
                                change: { flow.reset(); back() }, close: { flow.reset(); close() },
                                simulateChange: simulate)
            } else {
                review
            }
        }
        .alert(alertTitle, isPresented: $showingConsent, presenting: flow.consent) { consent in
            Button(actionTitle, role: flow.address.pinned ? nil : .destructive) {
                guard lifecycle == .active else { flow.reset(); return }
                flow.read(consent)
            }
            Button("Cancel", role: .cancel) { flow.decline(consent) }
        } message: { consent in
            if consent.mode == .once {
                Text("Each request for this one overview sends your key in clear text to \(flow.address.origin). Anyone who captures it can reuse it.")
            } else if flow.address.pinned {
                Text("Check the fingerprint again and send the key to \(flow.address.origin). The key stays in memory until the session ends.")
            } else {
                Text("Each request sends your key in clear text to \(flow.address.origin). Others can steal it. The key stays in memory for manual reads until the session ends.")
            }
        }
        .onChange(of: flow.consent) { _, value in if value == nil { showingConsent = false } }
        .onChange(of: lifecycle) { _, phase in if phase == .background { flow.reset() } }
        .onDisappear { flow.reset() }
        .privacySensitive()
    }

    private var review: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { flow.reset(); close() } label: {
                    Label("Close", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .background(.background, in: Circle())
                }.accessibilityIdentifier("serverClose")
                Spacer(minLength: 0)
                Text("Local network").font(.headline).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 44)
            }.padding(.horizontal, 16).padding(.top, 12)
            List {
                Section {
                    if flow.address.pinned {
                        Label("Local HTTPS with SHA-256", systemImage: "lock.fill")
                            .font(.headline).foregroundStyle(.tint)
                    } else {
                        Label("Unencrypted HTTP", systemImage: "lock.open.fill")
                            .font(.headline).foregroundStyle(.tint)
                    }
                    Text(verbatim: flow.address.origin)
                        .font(.callout.monospaced()).accessibilityIdentifier("lanOrigin")
                    if flow.address.pinned {
                        Text(flow.ready ? "The certificate matches the fingerprint for this address." : "For a self-signed certificate, get the full SHA-256 fingerprint from a trusted device. It replaces the name and lifetime limit checks for this address. Never use a value from an unverified connection.")
                            .font(.subheadline).accessibilityIdentifier("lanWarning")
                    } else {
                        Text("HTTP is unencrypted. Others on the network can steal your key and change responses. The server’s identity cannot be verified. Prefer HTTPS.")
                            .font(.subheadline).accessibilityIdentifier("lanWarning")
                    }
                }
                if flow.busy {
                    ProgressView(flow.reading ? "Reading server…" : "Checking server…")
                    Button("Cancel") { flow.reset() }.accessibilityIdentifier("lanCancel")
                } else if flow.ready {
                    Section {
                        SecureField("API key", text: $flow.key)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focused).submitLabel(.done).onSubmit { focused = false }
                            .accessibilityIdentifier("lanKey")
                        if !flow.address.pinned {
                            Button("Read once") {
                                guard lifecycle == .active, flow.requestConsent() != nil else { return }
                                focused = false
                                showingConsent = true
                            }.disabled(!flow.canRead).accessibilityIdentifier("lanRead")
                        }
                        Button("Start session") {
                            guard lifecycle == .active, flow.requestConsent(keep: true) != nil else { return }
                            focused = false
                            showingConsent = true
                        }.disabled(!flow.canRead).accessibilityIdentifier("lanSession")
                    } footer: {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("Use a trusted network. No key or profile will be saved.")
                            Text("A session lets you refresh manually. Closing, switching networks or leaving the app ends it.")
                        }
                    }
                } else {
                    if let failure = flow.failure {
                        Text(message(failure)).foregroundStyle(.red).accessibilityIdentifier("lanFailure")
                    }
                    Section {
                        if flow.address.pinned {
                            TextField("SHA-256", text: $flow.fingerprint)
                                .font(.callout.monospaced())
                                .textInputAutocapitalization(.never).autocorrectionDisabled()
                                .keyboardType(.asciiCapable).submitLabel(.done)
                                .focused($focused).onSubmit { focused = false }
                                .accessibilityIdentifier("lanDigest")
                        }
                        Button(flow.address.pinned ? "Trust this fingerprint for this session" : "Check without a key") {
                            guard lifecycle == .active else { return }
                            flow.check()
                        }.disabled(!flow.canCheck).accessibilityIdentifier("lanProbe")
                    } footer: {
                        Text("Checks GraphQL at this address without sending a key. Redirects are blocked.")
                    }
                }
                Button("Change address") { flow.reset(); back() }.accessibilityIdentifier("lanBack")
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(Color(uiColor: .systemGroupedBackground))
    }

    private var alertTitle: LocalizedStringKey {
        flow.address.pinned ? "Read over pinned HTTPS?" : "Send key over HTTP?"
    }

    private var actionTitle: LocalizedStringKey {
        switch flow.consent?.mode {
        case .start: "Start session"
        case .refresh: "Read again"
        default: "Send once"
        }
    }

    private func message(_ reason: ReadFailure) -> LocalizedStringKey {
        if flow.address.pinned {
            if reason == .certificateChanged {
                return "The certificate does not match the fingerprint. No key was sent on this connection. Verify any change independently."
            }
            return reason.serverMessage
        }
        return switch reason {
        case .identity: "Unexpected server or redirect. Verify the address before continuing."
        case .denied: "Read access denied. Check the key and its permissions."
        default: "HTTP session ended. Check the address, Local Network access and Wi-Fi or VPN, then check the server again."
        }
    }
}

#if DEBUG && targetEnvironment(simulator)
private struct LANFixture: LANExchange {
    let target: LANAddress
    func close() {}
    func post(_ request: URLRequest, watch: ServerPathWatch) async throws -> ServerReply {
        try watch.requireCurrent()
        guard request.url == target.endpoint.url, target.port == 8080,
              ["192.168.10.17", "192.168.10.18"].contains(target.ip) else { throw ReadFailure.invalid }
        if request.value(forHTTPHeaderField: "x-api-key") == nil {
            return ServerReply(url: target.endpoint.url, status: target.ip == "192.168.10.18" ? 307 : 200,
                               mime: "application/json", data: Data(#"{"data":{"__typename":"Query"}}"#.utf8))
        }
        var copy = request
        copy.url = URL(string: "https://lab.invalid/graphql")
        let reply = try await SimulatorServer.reply(copy)
        return ServerReply(url: target.endpoint.url, status: reply.status, mime: reply.mime, data: reply.data)
    }
}
#endif
