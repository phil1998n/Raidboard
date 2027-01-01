// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import CryptoKit
import Foundation
import LocalAuthentication

enum SSHFailure: Error, Equatable {
    case refused, reconnect, blocked, invalid, disconnected, rejected, changed, incompatible, busy
    case untrusted(String), hostChanged(String)
}

struct SSHHost: Sendable, Equatable {
    let name: String
    let port: UInt16
    let profile: UUID
    init(_ target: ReadingTarget, port: Int = 22) throws {
        guard let port = UInt16(exactly: port), port > 0, target.endpoint.url.scheme == "https",
              let host = target.endpoint.url.host else { throw SSHFailure.invalid }
        name = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        self.port = port
        profile = target.server.id
    }
}

struct SSHKey: Sendable, Equatable {
    let bytes: Data
    let algorithm: String
    var fingerprint: String {
        "SHA256:" + Data(SHA256.hash(data: bytes)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    init(_ data: Data) throws {
        guard (12...8192).contains(data.count) else { throw SSHFailure.incompatible }
        let length = data.prefix(4).reduce(0) { $0 * 256 + Int($1) }
        guard (1...64).contains(length), length + 8 < data.count,
              let name = String(data: data.dropFirst(4).prefix(length), encoding: .ascii),
              ["ssh-ed25519","ecdsa-sha2-nistp256","ecdsa-sha2-nistp384","ecdsa-sha2-nistp521","ssh-rsa"].contains(name)
        else { throw SSHFailure.incompatible }
        bytes = data
        algorithm = name
    }
}

extension DeviceKeychain {
    // One pin per profile, shared by its two addresses like Android. It is
    // never replaced by a login. Retiring a pin is a separate user action.
    private func sshRecord(_ profile: UUID) -> SecretKey { SecretKey(profile: profile, kind: .ssh) }

    func sshPin(_ profile: UUID) throws -> SSHKey? {
        try get(sshRecord(profile)).map(SSHKey.init)
    }

    func confirmSSH(_ key: SSHKey, profile: UUID) throws {
        if let prior = try sshPin(profile) {
            guard prior == key else { throw SSHFailure.hostChanged(key.fingerprint) }
        } else {
            try put(key.bytes, for: sshRecord(profile))
        }
    }

    func replaceSSH(_ previous: SSHKey, with key: SSHKey, for server: SavedServer,
                    current: @Sendable () -> Bool) throws {
        guard try profiles().contains(server), try sshPin(server.id) == previous,
              current(), !Task.isCancelled, !UserDefaults.standard.bool(forKey: "server.viewOnly") else {
            throw SSHFailure.changed
        }
        // Keep the comparison and replacement in the same actor turn.
        try removeSSHPin(server.id)
        do { try confirmSSH(key, profile: server.id) }
        catch {
            try? confirmSSH(previous, profile: server.id)
            throw error
        }
    }

    func removeSSHPin(_ profile: UUID) throws { try remove(sshRecord(profile)) }
}

enum SSHDestination: Sendable, Equatable {
    case server, shell(id: String, name: String), logs(id: String, name: String), files
    case key(SSHKeyOrder)
    /// Everything Docker still has, for a file.
    case fullLog(id: String, name: String)
    /// CPU and RAM of all running containers, again and again.
    case usage

    /// The id of Docker without the prefix of the API.
    static func container(_ id: String) -> String? {
        guard id.utf8.count <= 256, id.wholeMatch(of: /(?:[a-zA-Z0-9._-]+:)*[A-Fa-f0-9]{64}/) != nil else { return nil }
        return id.suffix(64).lowercased()
    }

    func command() throws -> String? {
        switch self {
        case .server, .files: return nil
        case .key(let order): return try order.command()
        // Ends by itself once nobody reads its output any more.
        case .usage:
            return "while docker stats --no-stream --format '{{.ID}};{{.CPUPerc}};{{.MemUsage}};{{.MemPerc}}' 2>/dev/null; do echo || exit; sleep 3; done"
        case .shell(let id, let name), .logs(let id, let name), .fullLog(let id, let name):
            guard name.utf8.count <= 255, name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9_.-]*/) != nil,
                  id.wholeMatch(of: /[a-f0-9]{64}/) != nil else { throw SSHFailure.invalid }
            // Address the exact container, even if its old name is reassigned.
            if case .logs = self { return "docker logs --timestamps --tail 5000 --follow \(id)" }
            if case .fullLog = self { return "docker logs --timestamps \(id) 2>&1" }
            return "docker exec -it -e TERM=xterm-256color \(id) sh -c 'command -v bash >/dev/null 2>&1 && exec bash || exec sh'"
        }
    }
}

protocol SSHHandshake: Sendable {
    func negotiate(_ host: SSHHost, pinned: SSHKey?) async throws -> SSHKey
    func authenticate(_ password: Data) async throws
    func authenticate(_ login: SSHLogin) async throws
    func open(_ destination: SSHDestination) async throws
    func disconnect() async
}

struct SSHGate: Sendable {
    let keychain: DeviceKeychain
    let target: ReadingTarget
    let port: Int
    let destination: SSHDestination
    /// The caller revokes this lease on lock, background, path or target change.
    let current: @Sendable () -> Bool

    private func check() async throws {
        try Task.checkCancellation()
        guard current(), !UserDefaults.standard.bool(forKey: "server.viewOnly"),
              try await keychain.profiles().contains(target.server), current() else { throw SSHFailure.blocked }
        try Task.checkCancellation()
    }

    static func deviceApproval() async -> Bool {
        let context = LAContext()
        defer { context.invalidate() }
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return false }
        let reason = String(localized: "Authenticate to open Unraid administration.")
        return (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true
    }

    /// The only credential supplier is lazy. It is never invoked by a
    /// failed handshake, a changed host or an unconfirmed first contact.
    func start<Wire: SSHHandshake>(_ wire: Wire,
                                   approve: @Sendable () async -> Bool,
                                   review: @Sendable (SSHHost, SSHKey) async -> Bool,
                                   changed: (@Sendable (SSHKey) async -> Bool)? = nil,
                                   identity: SSHIdentity? = nil,
                                   password: @Sendable () async throws -> Data) async throws {
        do {
            try await check()
            _ = try destination.command()
            let host = try SSHHost(target, port: port)
            guard await approve() else { throw SSHFailure.blocked }
            try await check()
            let known = try await keychain.sshPin(host.profile)
            try await check()
            let offered = try await wire.negotiate(host, pinned: known)
            try await check()
            if let known {
                if offered != known {
                    guard let changed, await changed(offered) else { throw SSHFailure.hostChanged(offered.fingerprint) }
                    try await check()
                    try await keychain.replaceSSH(known, with: offered, for: target.server, current: current)
                    throw SSHFailure.reconnect
                }
            } else {
                guard await review(host, offered) else { throw SSHFailure.untrusted(offered.fingerprint) }
                try await check()
                try await keychain.confirmSSH(offered, profile: host.profile)
            }
            try await check()
            func verifyBinding() async throws {
                try await check()
                guard try await keychain.sshPin(host.profile) == offered else { throw SSHFailure.changed }
                try await check()
            }
            try await verifyBinding()
            var signedIn = false
            if let identity {
                // A server that no longer knows the key asks for the password.
                do { try await wire.authenticate(identity.login); signedIn = true }
                catch SSHFailure.rejected {}
                try await verifyBinding()
            }
            if !signedIn {
                var secret = try await password()
                defer { secret.resetBytes(in: 0..<secret.count) }
                guard (1...4096).contains(secret.count), !secret.contains(0) else { throw SSHFailure.invalid }
                try await verifyBinding()
                try await wire.authenticate(secret)
            }
            try await verifyBinding()
            try await wire.open(destination)
            try await verifyBinding()
        } catch {
            await wire.disconnect()
            throw error
        }
    }
}
