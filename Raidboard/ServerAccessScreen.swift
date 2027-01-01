// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct ServerAccessScreen: View {
    @Environment(\.scenePhase) private var lifecycle
    @Environment(\.dismiss) private var dismiss
    @State private var detailsFor: UUID?
    @State private var finding = false
    @State private var choosing = false
    @State private var preview: ReadingTarget?
    @State private var adding: SavedServer?
    @State private var duplicate = false
    @State private var naming = false
    @State private var updating = false
    @State private var profileName = ""
    @State private var invalidSelection = false
    @State private var lookup: Task<Void, Never>?
    @State private var resolving: UUID?
    @State private var lookupFailure: ReadFailure?
    @State private var local: LANAddress?
    @State private var address = ""
    @State private var invalidAddress = false
    let home: ServerHome?
    @State private var access: ServerAccess

    init(home: ServerHome? = nil) {
        self.home = home
        _access = State(initialValue: home?.access ?? ServerAccess(observe: nil))
    }

    private func leave() {
        reset()
        if let home { Task { await home.restore() } }
        else { dismiss() }
    }
    @FocusState private var focused: Bool

    var body: some View {
        Group {
            if let local {
                LANScreen(address: local, back: { reset() }, close: { leave() }).id(local.origin)
            } else if let home, let shown = home.shown {
                let session = access.path
                LiveDashboard(home: home, shown: shown,
                              openHistory: access.canReadHistory ? {
                                  guard lifecycle == .active, let session else { return }
                                  access.openHistory(session, probe: Self.probe)
                              } : nil,
                              openUsage: access.canMeasure ? { item in
                                  guard lifecycle == .active, let session else { return }
                                  access.openUsage(session, item: item, probe: Self.probe)
                              } : nil,
                              openLogs: access.canOpenLogs ? { item in
                                  guard lifecycle == .active, let session else { return }
                                  access.openLogs(session, item: item, probe: Self.probe)
                              } : nil,
                              simulateChange: { if let session { access.simulatePathChange(session) } })
                    .environment(home)
                    .id(home.dashboard)
                    .accessibilityHidden(access.detail != nil)
            } else if let value = access.value, let endpoint = access.endpoint, let session = access.path {
                ServerDashboard(value: value, endpoint: endpoint, label: access.selected?.name, stored: access.stored,
                                showAddress: access.selected?.alternate != nil,
                                openHistory: access.canReadHistory ? {
                                    guard lifecycle == .active else { return }
                                    access.openHistory(session, probe: Self.probe)
                                } : nil,
                                openUsage: access.canMeasure ? { item in
                                    guard lifecycle == .active else { return }
                                    access.openUsage(session, item: item, probe: Self.probe)
                                } : nil,
                                openLogs: access.canOpenLogs ? { item in
                                    guard lifecycle == .active else { return }
                                    access.openLogs(session, item: item, probe: Self.probe)
                                } : nil,
                                readAt: access.readAt, navigation: access.navigation, stale: access.stale,
                                updating: access.updating, updatesID: access.updatesID,
                                checkingArea: access.checkingArea,
                                showArea: { area, run in
                                    guard lifecycle == .active, access.path == session else { return }
                                    access.showArea(area, during: run)
                                },
                                beginUpdates: access.canUpdate ? { area in
                                    guard lifecycle == .active else { return }
                                    access.startUpdates(session, area: area, probe: Self.automaticProbe())
                                } : nil, stopUpdates: { access.stopUpdates($0) },
                                refresh: access.selected == nil ? nil : {
                                    guard lifecycle == .active else { return }
                                    access.refresh(session, probe: Self.refreshProbe)
                                }, change: {
                                    guard lifecycle == .active, session == access.path else { return }
                                    reset()
                                }, close: {
                                    guard lifecycle == .active, session == access.path else { return }
                                    reset()
                                    dismiss()
                                }, simulateChange: { access.simulatePathChange(session) })
                    .id(session)
                    .accessibilityHidden(access.detail != nil)
            } else if let home, let target = home.target, access.review == nil, access.renewal == nil {
                ServerReconnect(home: home, target: target)
            } else {
                setup
            }
        }
        .sheet(isPresented: Binding(get: { home?.menu == true }, set: { home?.menu = $0 })) {
            if let home { ServerMenu(home: home) }
        }
        .onChange(of: access.value != nil && access.attempt == nil) { _, accepted in
            if accepted && lifecycle == .active { home?.accepted() }
        }
        .onChange(of: access.failure) { _, failure in
            if let failure { home?.disconnected(failure) }
        }
        .sheet(item: Binding(get: { access.login }, set: { _ in })) { login in
            ServerLoginScreen(session: login, access: access)
        }
        .sheet(item: Binding(get: { access.detail }, set: { [id = access.detail?.id] next in
            if next == nil, let id { access.closeDetail(id) }
        })) { detail in
            Group {
                switch detail.request {
                case .history:
                    ServerHistoryScreen(history: detail) { access.closeDetail(detail.id) }
                case .logs(let item):
                    ServerLogScreen(detail: detail, item: item, refresh: {
                        guard lifecycle == .active else { return nil }
                        return access.refreshLogs(detail.id, probe: Self.repeatLogProbe)
                    }, close: { access.closeDetail(detail.id) })
                case .usage(let item):
                    ServerSizeScreen(detail: detail, item: item) { access.closeDetail(detail.id) }
                }
            }
            .onDisappear { access.closeDetail(detail.id) }
            .coveredWhenInactive()
        }
        .sheet(item: $preview) { target in
            if let archive = access.store as? any ReadingArchive {
                LastReadScreen(target: target, archive: archive)
            }
        }
        .sheet(isPresented: $choosing) {
            SavedServerScreen(store: access.store) { profile, choice in
                guard choosing, lifecycle == .active, access.endpoint == nil else { return }
                address = ""
                do {
                    switch choice {
                    case .primary, .alternate:
                        let second = choice == .alternate
                        if let home { home.choose(try ReadingTarget(profile, alternate: second)) }
                        else { try access.choose(profile, alternate: second) }
                    case .add: adding = profile
                    }
                } catch { invalidSelection = true }
            }
        }
        .alert("Save profile", isPresented: $naming) {
            TextField("Profile name", text: $profileName).autocorrectionDisabled()
            Button("Save") {
                guard lifecycle == .active else { return }
                access.read(.save(profileName))
                profileName = ""
            }.disabled(profileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) { profileName = "" }
        } message: {
            Text("After a successful read, save this server, the key and a numeric summary in Keychain on this device only.")
        }
        .alert("Replace saved key?", isPresented: $updating) {
            Button("Replace") {
                guard lifecycle == .active else { return }
                access.read(.replace)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The previous key stays in Keychain until the new key passes the identity and permission checks.")
        }
        .onChange(of: access.path) { _, _ in
            naming = false
            updating = false
            profileName = ""
        }
        .sheet(isPresented: $finding) {
            DiscoveryScreen { suggestion in
                guard finding, lifecycle == .active, access.endpoint == nil else { return }
                open(.local(suggestion))
            }
        }
        .coveredWhenInactive()
        .onChange(of: lifecycle) { _, state in
            if state != .active, let detail = access.detail { access.closeDetail(detail.id) }
            // The system authentication prompt can make the scene inactive.
            // Keep its presenter alive, but never retain a browser on interruption.
            if state == .background || (state == .inactive && access.admin?.certificate != nil) {
                access.admin?.close()
            }
            if state != .active, access.admin == nil, let run = access.updatesID { access.stopUpdates(run) }
            if state == .background {
                home?.pause()
                reset()
            } else if state == .active, let home {
                if access.value != nil { home.accepted() } else { home.start() }
            }
        }
        .onAppear { if lifecycle == .active { home?.start() } }
        .onChange(of: home?.extending, initial: true) { _, server in
            guard let server else { return }
            adding = server
            home?.extending = nil
        }
        .onDisappear {
            // Leaving already ended this session. Pausing now would stop the
            // next one, which may be on its way.
            if let home, home.page != .server { return }
            home?.pause()
            reset()
        }
    }

    private var setup: some View {
        NavigationStack {
            List {
                #if DEBUG && targetEnvironment(simulator)
                if SimulatorServer.enabled {
                    Text("Offline simulation").accessibilityIdentifier("localServerStub")
                    if let path = access.path, access.verified != nil {
                        Button("Change network") { access.simulatePathChange(path) }
                            .accessibilityIdentifier("simulatePathChange")
                    }
                }
                #endif
                if let endpoint = access.endpoint {
                    Section("Address") {
                        Text(verbatim: endpoint.home?.origin ?? endpoint.url.absoluteString)
                            .font(.callout.monospaced()).accessibilityIdentifier("serverTarget")
                        if let profile = access.selected ?? access.linking {
                            if access.linking != nil || access.usingAlternate { Text("Second address") }
                            else if profile.alternate != nil { Text("Primary address") }
                            Text(verbatim: profile.name).font(.headline).accessibilityIdentifier("activeProfile")
                        }
                    }
                    if let token = access.attempt {
                        ProgressView(access.verified == nil ? "Checking server…" : "Reading server…")
                        Button("Cancel") { access.cancel(token) }.accessibilityIdentifier("serverCancel")
                    } else {
                        if let issue = access.issue {
                            Text(issue.message).foregroundStyle(.red).accessibilityIdentifier("profileFailure")
                        }
                        if let detail = access.diagnosis, !access.loginFailed {
                            ConnectionNotice(issue: detail)
                        } else if let failure = access.failure {
                            Text(failure.serverMessage).foregroundStyle(.red)
                                .accessibilityIdentifier(failure == .certificateChanged ? "serverChanged" : "serverFailure")
                        }
                        if let prompt = access.review {
                            if prompt.certificate.endpoint.home != nil { localReview(prompt) }
                            else { review(prompt) }
                        } else if let verified = access.verified {
                            credentials(verified)
                        } else if access.failure != .certificateChanged && access.issue != .changed {
                            Section {
                                Button("Check server") {
                                    guard lifecycle == .active else { return }
                                    access.check(Self.probe)
                                }.mainStep().accessibilityIdentifier("serverProbe")
                            } footer: {
                                Text("Contact this address over HTTPS without an API key to check the certificate and GraphQL response.")
                            }
                        }
                        if let target = previewTarget {
                            Button {
                                guard lifecycle == .active, previewTarget == target else { return }
                                preview = target
                            } label: {
                                Label("Last saved overview", systemImage: "clock.arrow.circlepath")
                            }.accessibilityIdentifier("openLastRead")
                        }
                        if let other = access.otherAddress {
                            Button {
                                guard lifecycle == .active else { return }
                                access.chooseOther(other)
                            } label: {
                                VStack(alignment: .leading) {
                                    Text("Review other address")
                                    Text(verbatim: other.origin).font(.callout.monospaced())
                                }
                            }.accessibilityIdentifier("reviewOtherAddress")
                        }
                        if access.review?.previous != nil || access.renewal != nil {
                            Button("Cancel") { if let home, home.target != nil { home.menu = true } else { reset() } }.accessibilityIdentifier("cancelCertificate")
                        } else { changeAddress }
                    }
                } else {
                    destination
                }
            }
            .raidList()
            .navigationTitle("Connect to server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { leave() }.accessibilityIdentifier("serverClose")
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    nonisolated static func probe(_ target: ServerEndpoint, expected: ServerCertificate?) async throws -> ProbeResult {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled { return try await SimulatorServer.probe(target, expected: expected) }
        #endif
        if let home = target.home { return try await HomeTransport.check(home, expected: expected) }
        return try await HTTPSReadTransport(endpoint: target, expected: expected).checkedForUI()
    }

    nonisolated private static func repeatLogProbe(_ target: ServerEndpoint, expected: ServerCertificate?) async throws -> ProbeResult {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled { return try await SimulatorServer.logRefresh(target, expected: expected) }
        #endif
        return try await probe(target, expected: expected)
    }

    nonisolated private static func refreshProbe(_ target: ServerEndpoint, expected: ServerCertificate?) async throws -> ProbeResult {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled { return try await SimulatorServer.refreshProbe(target, expected: expected) }
        #endif
        return try await probe(target, expected: expected)
    }

    nonisolated static func automaticProbe() -> ServerAccess.Probe {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled { return SimulatorServer.UpdateFixture().probe }
        #endif
        return Self.probe
    }

    private var previewTarget: ReadingTarget? {
        guard let server = access.selected, access.store is any ReadingArchive, access.path == nil,
              access.attempt == nil, access.issue == nil else { return nil }
        switch access.failure {
        case nil, .connectionLost, .resolution, .unavailable:
            return try? ReadingTarget(server, alternate: access.usingAlternate)
        default:
            return nil
        }
    }

    private var changeAddress: some View {
        Button("Change address") { reset() }.accessibilityIdentifier("serverDifferent")
    }

    @ViewBuilder private var destination: some View {
        if let adding {
            Section("Add second address") {
                Text(verbatim: adding.name).font(.headline)
                Text(verbatim: adding.origin).font(.callout.monospaced())
                Text("Enter another HTTPS address for this server, for example on your VPN. The saved key will not be sent.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Cancel") { if home == nil { reset() } else { leave() } }.accessibilityIdentifier("cancelAlternate")
            }
        } else if resolving != nil {
            ProgressView("Checking server…")
            Button("Cancel") { reset() }.accessibilityIdentifier("cancelLookup")
        } else {
            Section {
                Button {
                    guard lifecycle == .active else { return }
                    focused = false
                    invalidSelection = false
                    choosing = true
                } label: {
                    Label("Saved servers", systemImage: "server.rack")
                }.accessibilityIdentifier("openProfiles")
                if invalidSelection { Text(ProfileIssue.changed.message).foregroundStyle(.red) }
            }
        }
        if resolving == nil {
            Section {
                if adding == nil {
                    Button {
                        guard lifecycle == .active else { return }
                        focused = false
                        finding = true
                    } label: {
                        Label("Find on local network", systemImage: "wifi")
                    }.accessibilityIdentifier("findServer")
                }
                TextField("tower.local", text: $address)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .focused($focused).submitLabel(.done).onSubmit { focused = false }
                    .accessibilityLabel("Address").accessibilityIdentifier("serverAddress")
                    .onChange(of: address) { _, _ in invalidAddress = false; duplicate = false; lookupFailure = nil }
                if duplicate {
                    Text("This is already the primary address.").foregroundStyle(.red)
                        .accessibilityIdentifier("duplicateAddress")
                }
                if invalidAddress {
                    Text(addressError)
                        .foregroundStyle(.red).accessibilityIdentifier("serverAddressError")
                }
                if let lookupFailure {
                    Text(lookupFailure.serverMessage).foregroundStyle(.red).accessibilityIdentifier("serverFailure")
                }
                Button(adding == nil ? "Continue" : "Review address") {
                    guard lifecycle == .active else { return }
                    focused = false
                    if let profile = adding {
                        guard let target = try? ServerEndpoint(address) else { invalidAddress = true; return }
                        do { try access.prepareAlternate(profile, target: target) }
                        catch { duplicate = true; return }
                        adding = nil
                        address = ""
                        return
                    }
                    guard let input = try? HomeInput(address) else { invalidAddress = true; return }
                    if let direct = input.direct { open(direct); return }
                    lookupFailure = nil
                    let token = UUID()
                    resolving = token
                    lookup = Task {
                        defer { if resolving == token { resolving = nil; lookup = nil } }
                        do {
                            let choice = try await input.resolve()
                            guard !Task.isCancelled, resolving == token, lifecycle == .active else { return }
                            open(choice)
                        } catch {
                            guard !Task.isCancelled, resolving == token else { return }
                            lookupFailure = error as? ReadFailure ?? .connectionLost
                        }
                    }
                }.mainStep().disabled(address.isEmpty).accessibilityIdentifier("serverNext")
            } header: {
                Text("Address")
            } footer: {
                if adding == nil {
                    Text("Enter a server name or IP, including the port if needed. Local addresses are checked without a key.")
                } else {
                    Text("Enter your Unraid HTTPS address on the LAN or VPN. This step does not contact the server.")
                }
            }
        }
    }

    private func open(_ choice: HomeInput.Choice) {
        address = ""
        lookupFailure = nil
        switch choice {
        case .standard(let endpoint): access.select(endpoint)
        case .local(let target):
            if target.pinned {
                access.select(target.endpoint)
                access.check(Self.probe)
            } else {
                local = target
            }
        }
    }

    private var addressError: LocalizedStringKey {
        if adding != nil { return "Use an HTTPS address without a path, username or query." }
        return "Check the name, IP and port. Use HTTP only for a local address. Omit paths and usernames."
    }

    @ViewBuilder private func localReview(_ prompt: ServerAccess.Review) -> some View {
        Section {
            Text("iOS could not verify this server. Even at home, someone else could impersonate it. Only continue if you recognize this address and trust the network.")
                .font(.subheadline)
            if prompt.previous != nil {
                Text("This certificate changed. If you did not expect this, cancel and check your server.")
                    .foregroundStyle(.red)
            }
            Button {
                detailsFor = detailsFor == prompt.id ? nil : prompt.id
            } label: {
                Label("Certificate details", systemImage: detailsFor == prompt.id ? "chevron.down" : "chevron.right")
            }.accessibilityIdentifier("certificateDetails")
            if detailsFor == prompt.id {
                if let previous = prompt.previous {
                    fingerprint(previous, title: "Saved fingerprint", identifier: "previousFingerprint")
                }
                fingerprint(prompt.certificate.fingerprint, title: "SHA-256", identifier: "serverFingerprint")
                LabeledContent("Valid until", value: prompt.certificate.expiry.formatted(date: .abbreviated, time: .shortened))
            }
            Button(prompt.previous == nil ? "Trust this server" : "Trust the new certificate") {
                guard lifecycle == .active, access.review == prompt else { return }
                access.compared = true
                access.approve(prompt, probe: Self.probe)
            }.mainStep().accessibilityIdentifier("serverTrust")
        } header: { Text("Local HTTPS") }
        footer: { Text("Saving a profile remembers this certificate for this address only.") }
    }

    private func review(_ prompt: ServerAccess.Review) -> some View {
        let changed = prompt.previous != nil
        let title: LocalizedStringKey = changed ? "Verify the new certificate" : "Certificate not trusted by iOS"
        let check: LocalizedStringKey = changed ? "I verified the new fingerprint" : "The fingerprints match"
        let action: LocalizedStringKey = changed ? "Recheck this certificate" : "Trust this server"
        return Section {
            if let previous = prompt.previous {
                Text("Check the new SHA-256 fingerprint on the server using a separate trusted device. If the change is unexpected, cancel.")
                    .font(.subheadline)
                fingerprint(previous, title: "Saved fingerprint", identifier: "previousFingerprint")
                fingerprint(prompt.certificate.fingerprint, title: "New fingerprint", identifier: "serverFingerprint")
            } else {
                Text("Compare the entire SHA-256 fingerprint with the certificate on your server using a separate trusted device. If unsure, cancel.")
                    .font(.subheadline)
                Text(verbatim: prompt.certificate.fingerprint).font(.footnote.monospaced())
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("serverFingerprint")
            }
            LabeledContent("Valid until", value: prompt.certificate.expiry.formatted(date: .abbreviated, time: .shortened))
            Button {
                guard lifecycle == .active, access.review == prompt else { return }
                access.compared.toggle()
            } label: {
                Label(check, systemImage: access.compared ? "checkmark.square.fill" : "square")
            }
            .accessibilityAddTraits(access.compared ? .isSelected : [])
            .accessibilityIdentifier("serverCompared")
            Button(action) {
                guard lifecycle == .active else { return }
                access.approve(prompt, probe: Self.probe)
            }.disabled(!access.compared).accessibilityIdentifier("serverTrust")
        } header: { Text(title) }
        footer: { Text("Saving a profile remembers this certificate for this address only.") }
    }

    private func fingerprint(_ value: String, title: LocalizedStringKey, identifier: String) -> some View {
        let octets = value.split(separator: ":")
        let lines = stride(from: 0, to: octets.count, by: 8).map {
            octets[$0..<min($0 + 8, octets.count)].joined(separator: ":")
        }
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(verbatim: lines.joined(separator: "\n")).font(.footnote.monospaced())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(Text(verbatim: value))
                .accessibilityIdentifier(identifier)
        }
    }

    private func credentials(_ verified: VerifiedServer) -> some View {
        Section {
            if verified.certificate.system {
                Text("HTTPS verified by iOS").accessibilityIdentifier("serverTrusted")
            } else {
                Text("Certificate confirmed").accessibilityIdentifier("serverTrusted")
            }
            if access.selected != nil && !access.replacing && access.renewal == nil {
                Button("Read with saved key") {
                    guard lifecycle == .active, access.verified?.certificate == verified.certificate else { return }
                    access.read(.saved)
                }.accessibilityIdentifier("readSaved")
                Button("Change API key") {
                    guard lifecycle == .active else { return }
                    access.startReplacement()
                }.accessibilityIdentifier("replaceKey")
            } else {
                Toggle("Also allow control", isOn: $access.allowControl)
                    .accessibilityIdentifier("allowControl")
                Button("Sign in to Unraid") {
                    guard lifecycle == .active, access.verified?.certificate == verified.certificate else { return }
                    focused = false
                    access.beginLogin()
                }.mainStep().accessibilityIdentifier("serverLogin")
                if access.loginFailed, let detail = access.diagnosis {
                    ConnectionNotice(issue: detail)
                } else if access.loginFailed {
                    Text("Sign-in failed. Check the address and certificate or use an API key.")
                        .foregroundStyle(.red)
                }
                SecureField("Or enter an API key", text: $access.key)
                    .privacySensitive()
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.asciiCapable)
                    .focused($focused).submitLabel(.done).onSubmit { focused = false }
                    .accessibilityIdentifier("serverKey")
                if home != nil {
                    Button("Connect") {
                        guard lifecycle == .active, access.verified?.certificate == verified.certificate else { return }
                        focused = false
                        access.submit()
                    }.disabled(access.key.isEmpty).accessibilityIdentifier("connectServer")
                } else if let renewal = access.renewal {
                    Button("Read and save new certificate") {
                        guard lifecycle == .active, access.renewal == renewal else { return }
                        focused = false
                        access.read(.renew(renewal))
                    }.disabled(access.key.isEmpty).accessibilityIdentifier("saveCertificate")
                } else if access.linking != nil {
                    Button("Read and add address") {
                        guard lifecycle == .active, access.verified?.certificate == verified.certificate else { return }
                        focused = false
                        access.read(.attach)
                    }.disabled(access.key.isEmpty).accessibilityIdentifier("attachAlternate")
                } else if access.replacing {
                    Button("Read and replace key…") {
                        guard lifecycle == .active else { return }
                        focused = false
                        updating = true
                    }.disabled(access.key.isEmpty).accessibilityIdentifier("confirmReplacement")
                } else {
                    Button("Read once") {
                        guard lifecycle == .active, access.verified?.certificate == verified.certificate else { return }
                        focused = false
                        access.read()
                    }.disabled(access.key.isEmpty).accessibilityIdentifier("serverRead")
                    Button("Read and save profile…") {
                        guard lifecycle == .active else { return }
                        focused = false
                        profileName = ""
                        naming = true
                    }.disabled(access.key.isEmpty).accessibilityIdentifier("saveServer")
                }
            }
        } header: {
            Text("Server access")
        } footer: {
            if home != nil {
                Text("After verification, Raidboard saves this server and API key in Keychain on this device and reconnects automatically.")
            } else if access.renewal != nil {
                Text("Sign in again or enter an API key. A successful read replaces the certificate and key for this address only.")
            } else if access.linking != nil {
                Text("Sign in or enter an API key for this address. It will be saved separately only if the server identity matches and the read succeeds.")
            } else if access.selected == nil {
                Text("Check the address before signing in. The server determines the permissions of an existing API key.")
            } else {
                Text("Only the selected server receives the key. Check its address before reading.")
                Text("A successful read with this profile saves a summary for this address.")
            }
        }
    }

    private func reset() {
        local = nil
        resolving = nil
        lookup?.cancel()
        lookup = nil
        lookupFailure = nil
        finding = false
        choosing = false
        preview = nil
        adding = nil
        duplicate = false
        naming = false
        updating = false
        invalidSelection = false
        profileName = ""
        access.reset()
        focused = false
        address = ""
        invalidAddress = false
    }
}

extension ReadFailure {
    var serverMessage: LocalizedStringKey {
        switch self {
        case .certificateChanged: "The server certificate changed. No key was sent on the new connection."
        case .resolution: "Could not resolve the server name. Check the address, DNS and local network access."
        case .tlsName: "The certificate does not match the address. Use the exact HTTPS hostname listed on the server certificate."
        case .tlsDate: "The certificate is expired or not yet valid. Check the device clock and renew the certificate if needed."
        case .tlsPeriod: "iOS rejected this certificate’s long validity period (−67901). For a home server, use local discovery or enter its local IP and port. Otherwise, renew the certificate."
        case .tlsIssuer: "iOS could not verify the certificate chain. Check whether the issuer is trusted on this device and whether the server sends all intermediate certificates."
        case .tlsUsage: "iOS requires a certificate valid for TLS server authentication. Check the serverAuth extension."
        case .tls: "HTTPS verification failed. Check the hostname and certificate."
        case .unavailable, .connectionLost: "Connection failed. Check HTTPS, your LAN or VPN and Local Network access in Settings."
        case .identity: "The address or server identity changed. The read was stopped."
        case .denied: "Check the API key and read permissions for Info and Array."
        case .invalid: "The server returned invalid data."
        case .partial: "Incomplete response. No data was applied."
        case .unsupported: "This version requires Unraid 7.2 or later."
        }
    }
}
