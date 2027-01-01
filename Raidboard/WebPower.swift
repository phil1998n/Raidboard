// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import Observation

enum PowerFailure: Error { case blocked, uncertain }

/// Only live, authenticated GraphQL responses can create an authorization window.
/// Historical check dates are not freshness timestamps.
struct PowerSnapshot: Decodable, Sendable {
    static let query = """
    { info { id os { hostname } versions { core { unraid } } }
      me { roles } array { state parityCheckStatus { status running paused progress } } }
    """
    private let info: Identity.Info
    private let me: Account.User
    private let array: Storage
    private struct Storage: Decodable {
        let state: String
        let parityCheckStatus: Status
    }
    private struct Status: Decodable {
        let status: String
        let running, paused: Bool?
        let progress: Int
    }

    func validate(_ saved: SavedServer, started: ContinuousClock.Instant) throws -> ContinuousClock.Instant {
        guard info.id == saved.serverID, info.os.hostname == saved.hostname else { throw ReadFailure.identity }
        guard me.roles.contains("ADMIN") else { throw ReadFailure.denied }
        guard let (major, minor, patch) = ServerVersion.parse(info.versions.core.unraid), major == 7,
              (minor == 2 && [0,1,2,3,6,7,8,9].contains(patch)) ||
              (minor == 3 && (1...6).contains(patch)) || (minor == 4 && (0...1).contains(patch))
        else { throw ReadFailure.unsupported }
        let status = array.parityCheckStatus
        let deadline = started + .seconds(5)
        // The API can also return NEVER_RUN as its fallback for indeterminate state.
        guard ["STARTED", "STOPPED"].contains(array.state), status.status == "COMPLETED",
              status.running != true, status.paused != true, [0,100].contains(status.progress),
              started <= .now, ContinuousClock.now < deadline else { throw PowerFailure.blocked }
        return deadline
    }
}

/// One slide, one short-lived sign-in, one attempt. A lost reply is terminal.
@MainActor @Observable
final class WebPower: PowerModel {
    private let action: ServerPower
    private let source: ServerExtras?
    private let approve: @Sendable () async -> Bool
    private let transfer: PluginWeb.Transfer?
    private var closed = false
    private(set) var stage: SSHStage = .connecting
    @ObservationIgnored private var work: Task<Void, Never>?
    private var expires = ContinuousClock.now
    private(set) var uncertain = false
    var port: Int { source?.target.endpoint.url.port ?? 443 }

    init(_ action: ServerPower, source: ServerExtras?, approve: @escaping @Sendable () async -> Bool,
         transfer: PluginWeb.Transfer? = nil) {
        self.action = action
        self.source = source
        self.approve = approve
        self.transfer = transfer
    }

    func trustHost() {}
    func use(port: Int) {}

    func connect() {
        guard !closed, !uncertain, work == nil, stage != .open else { return }
        guard !ToolEnvironment.viewOnly else { stage = .failed(.viewOnly); return }
        guard let source, source.watch.valid else { fail(ReadFailure.connectionLost); return }
        stage = .connecting
        work = Task { [weak self, approve] in
            defer { self?.work = nil }
            do {
                try await source.checkPower()
                guard await approve() else { throw CancellationError() }
                try Task.checkCancellation()
                try source.watch.requireCurrent()
                guard !ToolEnvironment.viewOnly else { throw ReadFailure.denied }
                self?.expires = .now + .seconds(90)
                self?.stage = .login(rejected: false)
            } catch { self?.fail(error) }
        }
    }

    func signIn(password: String) {
        guard !closed, case .login = stage, work == nil, let source else { return }
        guard !ToolEnvironment.viewOnly, ContinuousClock.now < expires else { fail(ReadFailure.denied); return }
        stage = .connecting
        work = Task { [weak self, action, transfer] in
            defer { self?.work = nil }
            var bytes = Data(password.utf8)
            defer { bytes.resetBytes(in: bytes.startIndex..<bytes.endIndex) }
            do {
                try await source.power(action, password: bytes, transfer: transfer)
                try Task.checkCancellation()
                self?.stage = .open
            } catch SSHFailure.rejected {
                if !Task.isCancelled { self?.stage = .login(rejected: true) }
            } catch { self?.fail(error) }
        }
    }

    private func fail(_ error: Error) {
        guard !closed else { return }
        if case PowerFailure.uncertain = error {
            uncertain = true
            stage = .failed(.other(String(localized: "power.uncertain", table: "ReleaseTech", bundle: LanguageStore.shared.bundle)))
        } else if ToolEnvironment.viewOnly { stage = .failed(.viewOnly) }
        else { stage = .failed(.other(String(localized: "power.blocked", table: "ReleaseTech", bundle: LanguageStore.shared.bundle))) }
    }

    func close() {
        closed = true
        work?.cancel()
        stage = .ended(noShell: false)
    }
    deinit { work?.cancel() }
}
