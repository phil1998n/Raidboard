// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Security

enum ProfileIssue: Error, Equatable {
    case name, duplicate, locked, unavailable, changed

    static func from(_ error: Error) -> Self {
        if let issue = error as? Self { return issue }
        return error as? VaultError == .locked ? .locked : .unavailable
    }
}

struct SavedServer: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    private(set) var revision: UUID
    private(set) var name: String
    let origin: String
    private(set) var fingerprint: String
    private(set) var system: Bool
    struct Address: Codable, Equatable, Sendable {
        let origin, fingerprint: String
        let system: Bool

        func endpoint() throws -> ServerEndpoint {
            let bytes = fingerprint.split(separator: ":", omittingEmptySubsequences: false)
            guard let endpoint = try? ServerEndpoint(origin), endpoint.url.absoluteString == origin + "/graphql",
                  bytes.count == 32, fingerprint.utf8.count == 95,
                  bytes.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) }) else { throw ProfileIssue.changed }
            return endpoint
        }
    }

    private(set) var alternate: Address?
    private var primary: Address { Address(origin: origin, fingerprint: fingerprint, system: system) }
    let serverID: String
    let hostname: String
    var identity: ServerReader.ServerIdentity { .init(id: serverID, hostname: hostname) }

    init(name: String, certificate: ServerCertificate, identity: ServerReader.ServerIdentity) throws {
        self.id = UUID()
        revision = UUID()
        self.name = try Self.checkedName(name)
        origin = String(certificate.endpoint.url.absoluteString.dropLast("/graphql".count))
        fingerprint = certificate.fingerprint
        system = certificate.system
        serverID = identity.id
        hostname = identity.hostname
        _ = try target()
    }

    static func registration(at endpoint: ServerEndpoint, in profiles: [SavedServer]) throws -> ReadingTarget? {
        var result: ReadingTarget?
        for profile in profiles {
            for alternate in [false, true] where !alternate || profile.alternate != nil {
                let candidate = try ReadingTarget(profile, alternate: alternate)
                guard candidate.endpoint.sameAuthority(as: endpoint) else { continue }
                guard result == nil else { throw ProfileIssue.duplicate }
                result = candidate
            }
        }
        return result
    }

    static func suggestedName(_ hostname: String, among profiles: [SavedServer]) throws -> String {
        let base = try checkedName(String(hostname.prefix(50)))
        for index in 0...profiles.count {
            let suffix = index == 0 ? "" : " (\(index + 1))"
            let candidate = String(base.prefix(50 - suffix.count)) + suffix
            if !profiles.contains(where: { $0.name.caseInsensitiveCompare(candidate) == .orderedSame }) {
                return candidate
            }
        }
        throw ProfileIssue.duplicate
    }

    static func checkedName(_ input: String) throws -> String {
        let name = try storedName(input)
        guard name.unicodeScalars.contains(where: {
            !$0.properties.isDefaultIgnorableCodePoint && !$0.properties.isWhitespace
        }) else { throw ProfileIssue.name }
        return name
    }

    // Keep older records listable so a previously accepted name can be repaired.
    private static func storedName(_ input: String) throws -> String {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...50).contains(name.count), name.utf8.count <= 200,
              name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { throw ProfileIssue.name }
        return name
    }

    func target(alternate useAlternate: Bool = false) throws -> ServerEndpoint {
        guard (try? Self.storedName(name)) == name,
              !serverID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, serverID.utf8.count <= 512,
              serverID.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              !hostname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, hostname.utf8.count <= 255,
              hostname.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { throw ProfileIssue.changed }
        let endpoint = try primary.endpoint()
        if let alternate {
            let second = try alternate.endpoint()
            guard !endpoint.sameAuthority(as: second) else { throw ProfileIssue.changed }
            if useAlternate { return second }
        }
        guard !useAlternate else { throw ProfileIssue.changed }
        return endpoint
    }

    func matches(_ certificate: ServerCertificate, alternate useAlternate: Bool = false) -> Bool {
        guard let bound = useAlternate ? alternate : primary else { return false }
        return (try? target(alternate: useAlternate)) == certificate.endpoint &&
            certificate.fingerprint == bound.fingerprint && certificate.system == bound.system
    }

    func binding(_ certificate: ServerCertificate, alternate useAlternate: Bool) throws -> Self {
        guard certificate.expiry > Date(), try target(alternate: useAlternate) == certificate.endpoint,
              certificate.fingerprint != (useAlternate ? alternate?.fingerprint : fingerprint) else {
            throw ProfileIssue.changed
        }
        var next = renewed()
        if useAlternate {
            guard let alternate else { throw ProfileIssue.changed }
            next.alternate = Address(origin: alternate.origin, fingerprint: certificate.fingerprint, system: certificate.system)
        } else {
            next.fingerprint = certificate.fingerprint
            next.system = certificate.system
        }
        _ = try next.target()
        return next
    }

    fileprivate func changingAddress(_ certificate: ServerCertificate?) throws -> Self {
        var next = renewed()
        if let certificate {
            guard alternate == nil, certificate.expiry > Date() else { throw ProfileIssue.changed }
            next.alternate = Address(origin: String(certificate.endpoint.url.absoluteString.dropLast("/graphql".count)),
                                     fingerprint: certificate.fingerprint, system: certificate.system)
        } else {
            guard alternate != nil else { throw ProfileIssue.changed }
            next.alternate = nil
        }
        _ = try next.target()
        return next
    }

    func renamed(_ input: String) throws -> Self {
        let adjusted = try Self.checkedName(input)
        guard adjusted != name else { return self }
        var copy = renewed()
        copy.name = adjusted
        return copy
    }

    func renewed() -> Self {
        var next = self
        next.revision = UUID()
        return next
    }

    func replaces(_ previous: Self) -> Bool {
        var copy = self
        copy.revision = previous.revision
        return copy == previous && revision != previous.revision
    }
}

enum AlternateChange: Sendable {
    case attach(ServerCertificate, Data)
    case replace(Data)
    case detach
}

protocol ProfileStorage: Sendable {
    func rename(_ server: SavedServer, to name: String) async throws -> SavedServer
    func changeCertificate(_ server: SavedServer, alternate: Bool, certificate: ServerCertificate,
                           key: Data) async throws -> SavedServer
    func alternateSecret(for server: SavedServer) async throws -> Data
    func changeAlternate(_ server: SavedServer, _ change: AlternateChange) async throws -> SavedServer
    func profiles() async throws -> [SavedServer]
    func secret(for server: SavedServer) async throws -> Data
    func write(_ server: SavedServer, key: Data, replacing: SavedServer?) async throws
    func removeProfile(_ server: SavedServer) async throws
    func enroll(_ server: SavedServer, key: Data) async throws
}

extension ProfileStorage {
    // Conformers must serialize the final authority check and insert.
    func enroll(_ server: SavedServer, key: Data) async throws { throw ProfileIssue.unavailable }
}

// One generic password per profile. Its public attributes support listing
// without asking Keychain for any password bytes. Data and attributes change
// in one SecItem operation, so a failed update cannot split the two.
extension DeviceKeychain: ProfileStorage {
    private struct BoundKey: Codable {
        let profile: SavedServer
        let key: Data
        var alternateKey: Data?
    }

    private func query(_ id: UUID? = nil) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: profileService,
                                    kSecAttrSynchronizable as String: false]
        if let id { query[kSecAttrAccount as String] = id.uuidString }
        return query
    }

    /// One atomic, device-only update. No delete/reinsert and no second API key.
    /// A failed verification restores the previous class on the same record.
    func setWarningAccess(_ enabled: Bool, for server: SavedServer) throws {
        let before = try boundKeys(for: server)
        let previous = try warningProfiles().contains(server)
        guard previous != enabled else { return }
        var request = query(server.id)
        request[kSecAttrAccessible as String] = Self.protection(previous)
        let update = [kSecAttrAccessible as String: Self.protection(enabled)]
        try Task.checkCancellation()
        try check(SecItemUpdate(request as CFDictionary, update as CFDictionary))
        do {
            let after = try boundKeys(for: server)
            guard try warningProfiles().contains(server) == enabled, before.key == after.key,
                  before.alternateKey == after.alternateKey else { throw ProfileIssue.changed }
        } catch {
            let restore = [kSecAttrAccessible as String: Self.protection(previous)]
            try check(SecItemUpdate(query(server.id) as CFDictionary, restore as CFDictionary))
            throw error
        }
    }

    private static func protection(_ watches: Bool) -> CFString {
        watches ? kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly : kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    }

    func warningProfiles() throws -> [SavedServer] { try profiles(onlyWatching: true) }

    func profiles() throws -> [SavedServer] { try profiles(onlyWatching: false) }

    private func profiles(onlyWatching: Bool) throws -> [SavedServer] {
        try Task.checkCancellation()
        var request = query()
        request[kSecMatchLimit as String] = kSecMatchLimitAll
        request[kSecReturnAttributes as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return [] }
        try check(status)
        guard let rows = item as? [[String: Any]] else { throw ProfileIssue.unavailable }
        return try rows.compactMap { row -> SavedServer? in
            guard let data = row[kSecAttrGeneric as String] as? Data, data.count <= 4096,
                  let record = try? JSONDecoder().decode(SavedServer.self, from: data),
                  row[kSecAttrAccount as String] as? String == record.id.uuidString,
                  let access = row[kSecAttrAccessible as String] as? String,
                  access == Self.protection(false) as String || access == Self.protection(true) as String
            else { throw ProfileIssue.changed }
            if onlyWatching && access != Self.protection(true) as String { return nil }
            _ = try record.target()
            return record
        }.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func boundKeys(for server: SavedServer) throws -> BoundKey {
        guard try profiles().contains(server) else { throw ProfileIssue.changed }
        try Task.checkCancellation()
        var request = query(server.id)
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let result = SecItemCopyMatching(request as CFDictionary, &item)
        if result == errSecItemNotFound { throw ProfileIssue.changed }
        try check(result)
        guard let data = item as? Data, data.count <= 32768,
              let value = try? JSONDecoder().decode(BoundKey.self, from: data),
              value.profile == server else { throw ProfileIssue.changed }
        try Task.checkCancellation()
        guard (server.alternate == nil) == (value.alternateKey == nil) else { throw ProfileIssue.changed }
        return value
    }

    func secret(for server: SavedServer) throws -> Data { try boundKeys(for: server).key }

    func alternateSecret(for server: SavedServer) throws -> Data {
        guard let key = try boundKeys(for: server).alternateKey else { throw ProfileIssue.changed }
        return key
    }

    func changeCertificate(_ server: SavedServer, alternate: Bool, certificate: ServerCertificate,
                           key: Data) throws -> SavedServer {
        let keys = try boundKeys(for: server)
        let updated = try server.binding(certificate, alternate: alternate)
        try persist(updated, primary: alternate ? keys.key : key,
                    alternate: alternate ? key : keys.alternateKey, replacing: server)
        return updated
    }

    func changeAlternate(_ server: SavedServer, _ change: AlternateChange) throws -> SavedServer {
        let keys = try boundKeys(for: server)
        let updated: SavedServer
        let other: Data?
        switch change {
        case .attach(let certificate, let key):
            updated = try server.changingAddress(certificate)
            other = key
        case .replace(let key):
            guard server.alternate != nil else { throw ProfileIssue.changed }
            updated = server.renewed()
            other = key
        case .detach:
            updated = try server.changingAddress(nil)
            other = nil
        }
        try persist(updated, primary: keys.key, alternate: other, replacing: server)
        return updated
    }

    func rename(_ server: SavedServer, to name: String) throws -> SavedServer {
        let updated = try server.renamed(name)
        let keys = try boundKeys(for: server)
        guard updated != server else { return server }
        try persist(updated, primary: keys.key, alternate: keys.alternateKey, replacing: server)
        return updated
    }

    func enroll(_ server: SavedServer, key: Data) throws {
        guard try SavedServer.registration(at: server.target(), in: profiles()) == nil else { throw ProfileIssue.changed }
        try write(server, key: key, replacing: nil)
    }

    func write(_ server: SavedServer, key: Data, replacing previous: SavedServer?) throws {
        if let previous {
            guard server.replaces(previous) else { throw ProfileIssue.changed }
        } else if server.alternate != nil { throw ProfileIssue.changed }
        let other = try previous.flatMap { try boundKeys(for: $0).alternateKey }
        try persist(server, primary: key, alternate: other, replacing: previous)
    }

    private func persist(_ server: SavedServer, primary: Data, alternate: Data?, replacing previous: SavedServer?) throws {
        _ = try server.target()
        guard (server.alternate == nil) == (alternate == nil) else { throw ProfileIssue.changed }
        for key in [primary, alternate].compactMap({ $0 }) {
            guard (1...8192).contains(key.count), key.allSatisfy({ (33...126).contains($0) }) else { throw VaultError.empty }
            guard Data(server.name.utf8).range(of: key) == nil else { throw ProfileIssue.name }
            let fields = [server.hostname, server.serverID, server.origin, server.alternate?.origin ?? ""]
            guard fields.allSatisfy({ Data($0.utf8).range(of: key) == nil }) else { throw ProfileIssue.changed }
        }
        let rows = try profiles()
        if let previous {
            guard previous.id == server.id, previous.revision != server.revision, rows.contains(previous) else {
                throw ProfileIssue.changed
            }
        }
        if rows.contains(where: { $0.id != server.id && $0.name.caseInsensitiveCompare(server.name) == .orderedSame }) {
            throw ProfileIssue.duplicate
        }
        let metadata = try JSONEncoder().encode(server)
        let payload = try JSONEncoder().encode(BoundKey(profile: server, key: primary, alternateKey: alternate))
        guard metadata.count <= 4096, payload.count <= 32768 else { throw ProfileIssue.changed }
        let attributes: [String: Any] = [
            kSecAttrGeneric as String: metadata,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: payload
        ]
        let request = query(server.id)
        try Task.checkCancellation()
        if let previous {
            // A revision change invalidates both address summaries. Prefer a
            // missing preview to leaving readings from an obsolete binding.
            try eraseReadings(previous)
            try Task.checkCancellation()
            try check(SecItemUpdate(request as CFDictionary, attributes as CFDictionary))
        } else {
            let item = request.merging(attributes) { _, value in value }
            try check(SecItemAdd(item as CFDictionary, nil))
        }
    }

    func removeProfile(_ server: SavedServer) throws {
        guard try profiles().contains(server) else { throw ProfileIssue.changed }
        try Task.checkCancellation()
        try eraseReadings(server)
        try Task.checkCancellation()
        try check(SecItemDelete(query(server.id) as CFDictionary))
    }
}
