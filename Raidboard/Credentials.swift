// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Security

// A record ID is independent of hostname and display name.
// DemoProfile has no credential identifier and never instantiates a vault.
struct SecretKey: Sendable {
    enum Kind: String, Sendable { case api, ssh, wake, identity }
    let profile: UUID
    let kind: Kind
}

enum VaultError: Error { case empty, locked, unavailable }

protocol CredentialStore: Sendable {
    func get(_ key: SecretKey) async throws -> Data?
    func put(_ data: Data, for key: SecretKey) async throws
    func remove(_ key: SecretKey) async throws
}

actor DeviceKeychain: CredentialStore {
    let profileService: String

    init(profileNamespace: UUID = UUID()) {
        profileService = "io.github.phil1998n.raidboard.ios.local.profiles.v1." + profileNamespace.uuidString
    }

    // Only the explicit server entry uses this store. Simulator fixtures always
    // have a separate service, even if a test did not specify its own namespace.
    @MainActor static let serverStore: DeviceKeychain = {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled {
            let raw = ProcessInfo.processInfo.environment["RBTestProfiles"] ?? ""
            return DeviceKeychain(profileNamespace: UUID(uuidString: raw) ?? UUID())
        }
        #endif
        let defaults = UserDefaults.standard
        let name = "serverProfileNamespace"
        if let stored = defaults.string(forKey: name), let id = UUID(uuidString: stored) {
            return DeviceKeychain(profileNamespace: id)
        }
        let id = UUID()
        defaults.set(id.uuidString, forKey: name)
        return DeviceKeychain(profileNamespace: id)
    }()


    private func attributes(_ key: SecretKey) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "io.github.phil1998n.raidboard.ios.local." + key.kind.rawValue,
         kSecAttrAccount as String: key.profile.uuidString,
         kSecAttrSynchronizable as String: false]
    }

    func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess: break
        case errSecInteractionNotAllowed, errSecAuthFailed: throw VaultError.locked
        default: throw VaultError.unavailable
        }
    }

    func get(_ key: SecretKey) throws -> Data? {
        var query = attributes(key)
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        guard let data = item as? Data, !data.isEmpty else { throw VaultError.unavailable }
        return data
    }

    func put(_ data: Data, for key: SecretKey) throws {
        guard !data.isEmpty else { throw VaultError.empty }
        let query = attributes(key)
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        let entry = query.merging(values) { _, value in value }
        let status = SecItemAdd(entry as CFDictionary, nil)
        if status == errSecDuplicateItem {
            try check(SecItemUpdate(query as CFDictionary, values as CFDictionary))
        } else { try check(status) }
    }

    func remove(_ key: SecretKey) throws {
        let status = SecItemDelete(attributes(key) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }
}
