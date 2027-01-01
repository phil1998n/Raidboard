// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import CryptoKit
import Foundation
import LocalAuthentication
import Security

/// What an SSH connection needs to sign in without a password.
struct SSHLogin: Sendable {
    let blob: Data
    /// Blocks while iOS asks for Face ID, Touch ID or the passcode.
    let sign: @Sendable (Data) throws -> Data
}

/// One key per server. The secret part is created in the Secure Enclave and
/// never leaves it. `key` is only a reference that is useless elsewhere.
struct SSHIdentity: Codable, Equatable, Sendable {
    static let method = "ecdsa-sha2-nistp256"
    private let key: Data
    private let point: Data
    let name: String

    static func create() throws -> SSHIdentity {
        let name = "raidboard-ios-" + UUID().uuidString.lowercased().prefix(8)
        #if targetEnvironment(simulator)
        let secret = P256.Signing.PrivateKey()
        return SSHIdentity(key: secret.rawRepresentation, point: secret.publicKey.x963Representation, name: name)
        #else
        guard SecureEnclave.isAvailable, let access = SecAccessControlCreateWithFlags(
            nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, [.privateKeyUsage, .userPresence], nil) else {
            throw SSHFailure.incompatible
        }
        let secret = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
        return SSHIdentity(key: secret.dataRepresentation, point: secret.publicKey.x963Representation, name: name)
        #endif
    }

    var blob: Data {
        Self.field(Data(Self.method.utf8)) + Self.field(Data("nistp256".utf8)) + Self.field(point)
    }
    /// The line for `authorized_keys`.
    var line: String { "\(Self.method) \(blob.base64EncodedString()) \(name)" }

    var login: SSHLogin {
        SSHLogin(blob: blob) { [key] data in
            #if targetEnvironment(simulator)
            let signature = try P256.Signing.PrivateKey(rawRepresentation: key).signature(for: data)
            #else
            let context = LAContext()
            defer { context.invalidate() }
            context.localizedReason = String(localized: "Authenticate to open Unraid administration.")
            let signature = try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: key, authenticationContext: context)
                .signature(for: data)
            #endif
            return Self.wire(signature.rawRepresentation)
        }
    }

    private static func field(_ data: Data) -> Data {
        withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data
    }

    /// Two positive integers of SSH in place of 64 fixed bytes.
    static func wire(_ raw: Data) -> Data {
        func number(_ bytes: Data) -> Data {
            let short = Data(bytes.drop { $0 == 0 })
            return field((short.first ?? 0) > 127 ? Data([0]) + short : short)
        }
        return number(raw.prefix(32)) + number(raw.suffix(32))
    }
}

/// Fixed commands for the one file in which Unraid keeps the SSH keys of root.
/// The page of the root user in Unraid shows the same file. Foreign lines stay
/// as they are, and a removal only replaces the file once the copy is complete.
enum SSHKeyOrder: Equatable, Sendable {
    case install(String), check, remove(String)
    static let done = "raidboard-ok"
    static let file = "/boot/config/ssh/root/authorized_keys"

    func command(file: String = Self.file) throws -> String {
        switch self {
        case .check: return "echo \(Self.done)"
        case .install(let line), .remove(let line):
            guard line.wholeMatch(of: /ecdsa-sha2-nistp256 [A-Za-z0-9+\/=]{100,200} raidboard-ios-[a-f0-9]{8}/) != nil else {
                throw SSHFailure.invalid
            }
            let start = "umask 077; f='\(file)'; l='\(line)'; "
            if case .install = self {
                return start + "mkdir -p \"${f%/*}\" && touch \"$f\" || exit 1; "
                    + "grep -qxF \"$l\" \"$f\" || { if [ -n \"$(tail -c 1 \"$f\")\" ]; then echo >> \"$f\" || exit 1; fi; "
                    + "printf '%s\\n' \"$l\" >> \"$f\" || exit 1; }; "
                    + "sync; grep -qxF \"$l\" \"$f\" && echo \(Self.done)"
            }
            return start + "[ -e \"$f\" ] || { echo \(Self.done); exit 0; }; t=\"$f.raidboard\"; "
                + "grep -vxF \"$l\" \"$f\" > \"$t\"; [ $? -le 1 ] || { rm -f \"$t\"; exit 1; }; "
                + "mv -f \"$t\" \"$f\" || exit 1; sync; grep -qxF \"$l\" \"$f\" || echo \(Self.done)"
        }
    }
}

extension DeviceKeychain {
    private func identityRecord(_ profile: UUID) -> SecretKey { SecretKey(profile: profile, kind: .identity) }

    func sshIdentity(_ profile: UUID) throws -> SSHIdentity? {
        try get(identityRecord(profile)).map { try JSONDecoder().decode(SSHIdentity.self, from: $0) }
    }
    func keepSSHIdentity(_ identity: SSHIdentity, for server: SavedServer) throws {
        guard try profiles().contains(server) else { throw SSHFailure.changed }
        try put(JSONEncoder().encode(identity), for: identityRecord(server.id))
    }
    func removeSSHIdentity(_ profile: UUID) throws { try remove(identityRecord(profile)) }
}
