// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

enum ReadSection<Item: Equatable & Sendable>: Equatable, Sendable {
    case loaded([Item])
    case unavailable(ReadFailure)

    var items: [Item]? {
        if case .loaded(let items) = self { return items }
        return nil
    }
}

struct Share: Identifiable, Equatable, Sendable {
    let id, name: String
    let rawName: String?
    let used, free: Int64?
    let cache: Bool?
}

struct Notice: Identifiable, Equatable, Decodable, Sendable {
    let id, title, subject, description, importance, type: String
    let timestamp: String?

    var date: Date? {
        guard let timestamp else { return nil }
        return (try? Date(timestamp, strategy: .iso8601)) ??
            (try? Date(timestamp, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}

struct SharesReply: Decodable {
    let shares: [Item]
    struct Item: Decodable {
        let id: String
        let name: String?
        let used, free: ByteCount?
        let cache: Bool?
    }
}

struct NoticesReply: Decodable {
    let notifications: Page
    struct Page: Decodable { let list: [Notice] }
}

struct Supplement: Equatable, Sendable {
    let shares: ReadSection<Share>
    let unread, archived: ReadSection<Notice>
}

extension Supplement {
    private static func section<Row: Identifiable & Sendable & Equatable>(
        allowed: Bool, rows: () async throws -> [Row]
    ) async throws -> ReadSection<Row> where Row.ID == String {
        guard allowed else { return .unavailable(.denied) }
        do {
            let result = try await rows()
            let ids = Set(result.map(\.id))
            guard !ids.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }),
                  result.count == ids.count else { throw ReadFailure.invalid }
            return .loaded(result)
        } catch let reason as ReadFailure {
            return .unavailable(reason)
        }
    }

    static func load(
        for account: Account, includeSampleWarning: Bool = false,
        fetchShares: () async throws -> SharesReply,
        fetchNotices: (Bool) async throws -> NoticesReply
    ) async throws -> Supplement {
        let shares: ReadSection<Share> = try await section(allowed: account.canRead("SHARE")) {
            let reply = try await fetchShares()
            return try reply.shares.map { row in
                let name = row.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return Share(id: row.id, name: name.isEmpty ? row.id : name, rawName: row.name, used: try row.used?.fromKiB(),
                      free: try row.free?.fromKiB(), cache: row.cache)
            }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }

        func notices(type: String) async throws -> ReadSection<Notice> {
            try await section(allowed: account.canRead("NOTIFICATIONS")) {
                let reply = try await fetchNotices(type == "ARCHIVE")
                let items = reply.notifications.list
                guard items.allSatisfy({ $0.type == type }) else { throw ReadFailure.invalid }
                return items.sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
            }
        }

        // Both views use the same NOTIFICATIONS grant. A denial on either
        // request revokes both lists, even if the other one succeeded.
        func deniedNotices() -> Supplement {
            Supplement(shares: shares, unread: .unavailable(.denied), archived: .unavailable(.denied))
        }
        var unread = try await notices(type: "UNREAD")
        if unread == .unavailable(.denied) { return deniedNotices() }
        if includeSampleWarning, let rows = unread.items,
           !rows.contains(where: { $0.id == "sample" }) {
            let item = Notice(id: "sample", title: String(localized: "UPS on battery"),
                              subject: String(localized: "Test alert from Demo-Tower"),
                              description: String(localized: "The demo UPS is running on battery power."),
                              importance: "WARNING", type: "UNREAD", timestamp: nil)
            unread = .loaded([item] + rows)
        }
        var archive = try await notices(type: "ARCHIVE")
        if archive == .unavailable(.denied) { return deniedNotices() }
        if let latest = unread.items, let past = archive.items,
           !Set(latest.map(\.id)).isDisjoint(with: past.map(\.id)) {
            archive = .unavailable(.invalid)
        }
        return Supplement(shares: shares, unread: unread, archived: archive)
    }
}

extension DemoReader {
    func supplement(for account: Account) async throws -> Supplement {
        try await Supplement.load(for: account, includeSampleWarning: includeSampleWarning && profile == .tower,
                                  fetchShares: { try await fetch(.shares) },
                                  fetchNotices: { try await fetch($0 ? .archive : .unread) })
    }
}
