// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import Observation
import os

struct ToolEnvironment: Sendable {
    let target: ReadingTarget
    let vault: DeviceKeychain
    var currentPath: (@MainActor @Sendable () -> ServerPathWatch?)?
    var approve: @Sendable () async -> Bool = SSHGate.deviceApproval
    var channel: @Sendable (@escaping @Sendable () -> Bool) -> any ToolChannel = { SSHSession(current: $0) }
    var portKey: String { Self.portKey(target.server.id) }
    static func portKey(_ id: UUID) -> String { "server.ssh.port." + id.uuidString }
    static var viewOnly: Bool { UserDefaults.standard.bool(forKey: "server.viewOnly") }
}

final class ToolLease: Sendable {
    private let flag = OSAllocatedUnfairLock(initialState: true)
    var valid: Bool { flag.withLock { $0 } }
    func end() { flag.withLock { $0 = false } }
}

@MainActor @Observable
class RootConnection: PowerModel {
    let environment: ToolEnvironment
    private let destination: SSHDestination?
    /// Signs in with this key or not at all.
    private let only: SSHIdentity?
    /// The server asked for the password although a key is set up.
    private(set) var keyRejected = false
    var stage: SSHStage = .connecting
    var port: Int {
        let saved = UserDefaults.standard.integer(forKey: environment.portKey)
        return (1...65535).contains(saved) ? saved : 22
    }
    @ObservationIgnored private var retired = false
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var review: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var login: CheckedContinuation<Data, Error>?
    @ObservationIgnored private(set) var lease = ToolLease()
    @ObservationIgnored private(set) var channel: (any ToolChannel)?

    init(_ environment: ToolEnvironment, _ destination: SSHDestination?, only: SSHIdentity? = nil) {
        self.environment = environment
        self.only = only
        self.destination = destination
    }

    func use(port: Int) {
        guard !retired, (1...65535).contains(port), (stage == .failed(.refused) || stage == .failed(.unreachable)) else { return }
        UserDefaults.standard.set(port, forKey: environment.portKey)
        connect()
    }

    func trustHost() {
        guard case .confirmHost = stage, let review else { return }
        self.review = nil
        stage = .connecting
        review.resume(returning: true)
    }

    func signIn(password: String) {
        guard case .login = stage, let login else { return }
        self.login = nil
        stage = .connecting
        login.resume(returning: Data(password.utf8))
    }

    private func confirm(_ key: SSHKey, changed: Bool, lease: ToolLease) async -> Bool {
        guard lease.valid, !Task.isCancelled else { return false }
        return await withCheckedContinuation {
            review = $0
            stage = .confirmHost(.init(text: key.fingerprint, algorithm: key.algorithm, changed: changed))
        }
    }

    private func ask(_ rejected: Bool, lease: ToolLease) async throws -> Data {
        guard lease.valid, !Task.isCancelled else { throw CancellationError() }
        return try await withCheckedThrowingContinuation {
            login = $0
            stage = .login(rejected: rejected)
        }
    }

    func connect() {
        guard !retired else { return }
        close()
        guard !ToolEnvironment.viewOnly else { stage = .failed(.viewOnly); return }
        guard let destination else { stage = .failed(.incompatible); return }
        let path = environment.currentPath?()
        if environment.currentPath != nil, path?.valid != true { return }
        stage = .connecting
        lease = ToolLease()
        let gate = SSHGate(keychain: environment.vault, target: environment.target, port: port,
                           destination: destination, current: { [lease] in
                               lease.valid && path?.valid != false
                           })
        keyRejected = false
        work = Task { [weak self, lease, environment, only] in
            let saved = try? await environment.vault.sshIdentity(environment.target.server.id)
            let identity = only ?? saved
            var rejected = false
            var first = true
            while lease.valid && !Task.isCancelled {
                let wire = environment.channel(gate.current)
                // The key itself asks for Face ID or the passcode.
                let needsApproval = first && identity == nil
                let retry = rejected
                first = false
                do {
                    try await gate.start(wire, approve: {
                        if needsApproval { return await environment.approve() }
                        return true
                    }, review: { [weak self] _, key in
                        await self?.confirm(key, changed: false, lease: lease) ?? false
                    }, changed: { [weak self] key in
                        await self?.confirm(key, changed: true, lease: lease) ?? false
                    }, identity: retry ? nil : identity, password: { [weak self] in
                        guard let self else { throw CancellationError() }
                        if identity != nil, !retry {
                            guard only == nil, await environment.approve() else { throw SSHFailure.blocked }
                            await self.rejectedKey(lease)
                        }
                        return try await self.ask(retry, lease: lease)
                    })
                    guard let self, lease.valid, !Task.isCancelled else { await wire.disconnect(); return }
                    guard gate.current() else { self.close(); await wire.disconnect(); return }
                    self.channel = wire
                    self.stage = .open
                    self.opened(wire, lease: lease)
                    return
                } catch SSHFailure.reconnect {
                    rejected = false
                } catch SSHFailure.rejected {
                    rejected = true
                } catch {
                    guard lease.valid else { return }
                    if ToolEnvironment.viewOnly { self?.stage = .failed(.viewOnly) }
                    else if let failure = error as? SSHFailure {
                        switch failure {
                        case .refused: self?.stage = .failed(.refused)
                        case .incompatible, .invalid: self?.stage = .failed(.incompatible)
                        case .blocked: self?.stage = .ended(noShell: false)
                        default: self?.stage = .failed(.unreachable)
                        }
                    } else { self?.stage = .failed(.unreachable) }
                    if only != nil { self?.stopped() }
                    return
                }
            }
        }
    }

    func opened(_ channel: any ToolChannel, lease: ToolLease) {}
    func cleanUp() {}
    /// A sign-in with one given key did not succeed.
    func stopped() {}

    private func rejectedKey(_ lease: ToolLease) { if lease.valid { keyRejected = true } }

    func close() {
        lease.end()
        work?.cancel()
        work = nil
        review?.resume(returning: false)
        review = nil
        login?.resume(throwing: CancellationError())
        login = nil
        cleanUp()
        if let channel { Task { await channel.disconnect() } }
        channel = nil
        stage = .ended(noShell: false)
    }

    func retire() {
        retired = true
        close()
    }
}
