// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Security

// Separate generic password items let the offline view load a summary without
// retrieving the saved credentials. All operations share the profile actor.
extension DeviceKeychain: ReadingArchive {
    private func readingQuery(_ id: UUID, alternate: Bool) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: profileService + ".lastRead",
         kSecAttrAccount as String: id.uuidString + (alternate ? ".second" : ".first"),
         kSecAttrSynchronizable as String: false]
    }

    private func eraseReading(_ id: UUID, alternate: Bool) throws {
        try Task.checkCancellation()
        let status = SecItemDelete(readingQuery(id, alternate: alternate) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    func eraseReadings(_ server: SavedServer) throws {
        try eraseReading(server.id, alternate: false)
        try eraseReading(server.id, alternate: true)
    }

    func lastRead(_ target: ReadingTarget, now: Date) throws -> LastRead? {
        guard try profiles().contains(target.server) else { throw ProfileIssue.changed }
        var query = readingQuery(target.server.id, alternate: target.alternate)
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        try Task.checkCancellation()
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        try check(status)
        try Task.checkCancellation()
        guard let row = item as? [String: Any],
              row[kSecAttrAccessible as String] as? String == kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String,
              let data = row[kSecValueData as String] as? Data,
              let record = LastRead.decode(data, for: target, now: now) else {
            try eraseReading(target.server.id, alternate: target.alternate)
            return nil
        }
        return record
    }

    func keep(_ record: LastRead, for target: ReadingTarget, valid: @Sendable () -> Bool) throws {
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
        let now = Date()
        guard record.valid(for: target, now: now) else { throw ProfileIssue.changed }
        let previous = try lastRead(target, now: now)
        if let previous, previous.captured >= record.captured { throw ProfileIssue.changed }
        let data = try record.encoded()
        guard data.count <= 2048 else { throw ProfileIssue.unavailable }
        let query = readingQuery(target.server.id, alternate: target.alternate)
        let fields: [String: Any] = [
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
        if previous != nil {
            try check(SecItemUpdate(query as CFDictionary, fields as CFDictionary))
        } else {
            try check(SecItemAdd(query.merging(fields) { _, value in value } as CFDictionary, nil))
        }
    }

    func removeLastRead(_ target: ReadingTarget, matching item: LastRead?) throws {
        if let item {
            guard try lastRead(target, now: Date()) == item else { throw ProfileIssue.changed }
        } else {
            guard try profiles().contains(target.server) else { throw ProfileIssue.changed }
        }
        try eraseReading(target.server.id, alternate: target.alternate)
    }
}

extension ServerReader.Snapshot {
    /// Only a verified server read can enter the archive. A cache write is
    /// optional, but a superseded profile must never publish a new dashboard.
    func remember(in store: any ProfileStorage, server: SavedServer, alternate: Bool,
                  watch: ServerPathWatch, plan: ServerPollPlan? = nil) async throws {
        guard let archive = store as? any ReadingArchive else { return }
        let target = try ReadingTarget(server, alternate: alternate)
        do {
            let retrying = plan?.retrying ?? []
            let old = retrying.isEmpty ? nil : try await archive.lastRead(target, now: Date())
            guard let record = LastRead(self, for: target, captured: captured, earliest: plan?.oldestReading,
                                        retrying: retrying, previous: old) else { throw ProfileIssue.changed }
            // An unchanged set with a pending retry must keep its old age
            // and deletion token, even if the user has left the affected tab.
            if let old, record.sameReadings(as: old) { return }
            try await archive.keep(record, for: target, valid: { watch.valid })
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A locked, removed or revised profile is a session failure.
            guard try await store.profiles().contains(server) else { throw ProfileIssue.changed }
        }
    }
}

extension ProfileStorage {
    func discardReading(for server: SavedServer, alternate: Bool, after error: Error) async {
        guard let archive = self as? any ReadingArchive, let reason = error as? ReadFailure,
              reason == .denied || reason == .identity || reason == .certificateChanged,
              let target = try? ReadingTarget(server, alternate: alternate) else { return }
        try? await archive.removeLastRead(target, matching: nil)
    }
}
