// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

/// Runs one fixed key command and reports whether the server confirmed it.
@MainActor
final class KeyErrand: RootConnection {
    private let finish: @MainActor (Bool) -> Void

    init(_ environment: ToolEnvironment, _ order: SSHKeyOrder, only identity: SSHIdentity? = nil,
         finish: @escaping @MainActor (Bool) -> Void) {
        self.finish = finish
        super.init(environment, .key(order), only: identity)
    }

    override func opened(_ channel: any ToolChannel, lease: ToolLease) {
        Task { [weak self] in
            var reply = Data()
            let end = ContinuousClock.now + .seconds(20)
            while lease.valid, ContinuousClock.now < end, reply.count < 4096 {
                guard let part = try? await channel.read() else { break }
                reply += part
                if part.isEmpty { try? await Task.sleep(for: .milliseconds(50)) }
            }
            guard let self, lease.valid else { return }
            let lines = String(decoding: reply, as: UTF8.self).split(whereSeparator: \.isNewline)
            self.finish(lines.contains(Substring(SSHKeyOrder.done)))
        }
    }

    override func stopped() { finish(false) }
}

/// Sets up and removes the key. It only counts as set up after the server has
/// accepted a sign-in with it.
@MainActor @Observable
final class KeyLogin: KeyLoginModel {
    private(set) var active = false
    private(set) var step = KeyLoginStep.idle
    private(set) var connection: (any SSHModel)?
    @ObservationIgnored private let environment: @MainActor () -> ToolEnvironment
    @ObservationIgnored private let register: @MainActor (RootConnection) -> Void
    @ObservationIgnored private var token = UUID()
    /// Kept until it works, so that another try adds no second line on the server.
    @ObservationIgnored private var candidate: SSHIdentity?

    init(environment: @escaping @MainActor () -> ToolEnvironment, register: @escaping @MainActor (RootConnection) -> Void) {
        self.environment = environment
        self.register = register
    }

    func refresh() {
        let environment = environment()
        Task { active = (try? await environment.vault.sshIdentity(environment.target.server.id)) != nil }
    }

    private func run(_ order: SSHKeyOrder, only identity: SSHIdentity? = nil, then: @escaping @MainActor (Bool) async -> Void) {
        connection?.close()
        let ticket = UUID()
        token = ticket
        let errand = KeyErrand(environment(), order, only: identity) { [weak self] done in
            Task { if self?.token == ticket { await then(done) } }
        }
        register(errand)
        connection = errand
        step = .working
        errand.connect()
    }

    func turnOn() {
        guard !active, step != .working else { return }
        guard let identity = candidate ?? (try? SSHIdentity.create()) else { step = .failed(.unsupported); return }
        candidate = identity
        run(.install(identity.line)) { [weak self] done in
            guard let self else { return }
            guard done else { self.end(.failed(.notSaved)); return }
            self.run(.check, only: identity) { [weak self] accepted in
                guard let self else { return }
                let environment = self.environment()
                guard accepted, (try? await environment.vault.keepSSHIdentity(identity, for: environment.target.server)) != nil else {
                    self.end(.failed(.refused))
                    return
                }
                self.candidate = nil
                self.active = true
                self.end(.done)
            }
        }
    }

    func turnOff() {
        guard active, step != .working else { return }
        step = .working
        let environment = environment()
        Task { [weak self] in
            do {
                let saved = try await environment.vault.sshIdentity(environment.target.server.id)
                guard let self, self.step == .working else { return }
                guard let identity = saved else { self.forget(); return }
                self.remove(identity)
            } catch { self?.end(.failed(.notSaved)) }
        }
    }

    private func remove(_ identity: SSHIdentity) {
        run(.remove(identity.line)) { [weak self] done in
            if done { self?.forget() } else { self?.end(.failed(.notSaved)) }
        }
    }

    /// Only on this iPhone. Without the secret part the line on the server is worthless.
    func forget() {
        let environment = environment()
        Task {
            guard (try? await environment.vault.removeSSHIdentity(environment.target.server.id)) != nil else {
                end(.failed(.notSaved)); return
            }
            active = false
            end(.done)
        }
    }

    private func end(_ result: KeyLoginStep) {
        close()
        step = result
    }

    func close() {
        token = UUID()
        connection?.close()
        connection = nil
        step = .idle
    }
}
