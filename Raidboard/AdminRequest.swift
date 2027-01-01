// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import LocalAuthentication
import Observation

@MainActor @Observable
final class AdminRequest: Identifiable {
    let id = UUID()
    let page: AdminPage
    let profile: SavedServer
    let endpoint: ServerEndpoint
    private let path: UUID
    private let alternate: Bool
    private let watch: ServerPathWatch
    private weak var access: ServerAccess?
    private(set) var certificate: ServerCertificate?
    private(set) var approved = false
    private var answered = false
    private var started = false
    private(set) var closed = false
    @ObservationIgnored private var context: LAContext?

    init(access: ServerAccess, page: AdminPage, profile: SavedServer, endpoint: ServerEndpoint,
         path: UUID, watch: ServerPathWatch) {
        self.access = access
        self.page = page
        self.profile = profile
        self.endpoint = endpoint
        self.path = path
        self.watch = watch
        alternate = access.usingAlternate
    }

    private var current: Bool {
        guard !closed, watch.valid, let access, access.admin === self,
              access.path == path, access.selected == profile, access.endpoint == endpoint,
              access.usingAlternate == alternate, access.canUpdate, !access.stale,
              !UserDefaults.standard.bool(forKey: "server.viewOnly"),
              let value = access.value, page.matches(value) else { return false }
        return true
    }

    var valid: Bool {
        guard approved, current, let certificate else { return false }
        return certificate.expiry > Date() && profile.matches(certificate, alternate: alternate)
    }

    func close() {
        guard !closed else { return }
        closed = true
        certificate = nil
        approved = false
        context?.invalidate()
        context = nil
        access?.endAdmin(id)
    }

    private func resolve(_ success: Bool) {
        guard !answered, current else { return }
        answered = true
        approved = success
    }

    #if DEBUG && targetEnvironment(simulator)
    func finishAuthentication(_ success: Bool) { resolve(success) }
    #endif

    func authenticate() async {
        guard !answered, current, context == nil else { return }
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled { resolve(false); return }
        #if RAIDBOARD_LOOPBACK_LAB
        if endpoint.url.host == "127.0.0.1", let port = endpoint.url.port,
           ProcessInfo.processInfo.environment["RBLoopbackPort"] == String(port) {
            resolve(true)
            return
        }
        #endif
        #endif
        let auth = LAContext()
        context = auth
        defer { auth.invalidate(); context = nil }
        guard auth.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { resolve(false); return }
        let reason = String(localized: "Authenticate to open Unraid administration.")
        let allowed = try? await auth.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        resolve(allowed == true && !Task.isCancelled)
    }

    private func requireCurrent() throws {
        try Task.checkCancellation()
        guard approved, current else { throw ProfileIssue.changed }
    }

    func prepare(probe: @escaping ServerAccess.Probe) async {
        guard !started, approved, current, let access, let value = access.value else { return }
        started = true
        do {
            try requireCurrent()
            guard try await access.store.profiles().contains(profile) else { throw ProfileIssue.changed }
            try requireCurrent()
            let channel = try await profile.verifiedChannel(for: endpoint, alternate: alternate, watch: watch, probe: probe)
            try requireCurrent()
            let key = alternate ? try await access.store.alternateSecret(for: profile) : try await access.store.secret(for: profile)
            let reader = try ServerReader(endpoint: endpoint, key: key, expected: profile.identity) { [self] request in
                try await requireCurrent()
                guard channel.certificate.expiry > Date() else { throw ReadFailure.tls }
                return try await channel.transfer(request)
            }
            try await reader.verifyAdmin(page, previous: value)
            guard try await access.store.profiles().contains(profile) else { throw ProfileIssue.changed }
            try requireCurrent()
            certificate = channel.certificate
        } catch { close() }
    }
}
