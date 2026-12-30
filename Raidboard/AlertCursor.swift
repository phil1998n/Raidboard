// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

extension Notice {
    var isWarning: Bool { type == "UNREAD" && ["WARNING", "ALERT"].contains(importance) }
}

/// In-memory only. One instance per active profile, no titles or message contents.
struct AlertCursor {
    private(set) var since: Date?
    private(set) var seen: [String] = []

    mutating func accept(_ unread: [Notice], now: Date) -> [String] {
        let warnings = unread.filter(\.isWarning)
        let cutoff = since.map { min($0, now) }
        let previous = Set(seen)
        var unique = Set<String>()
        var incoming: [String] = []
        var recent: [String] = []
        var newest = cutoff ?? Date(timeIntervalSince1970: 0)
        for notice in warnings where unique.insert(notice.id).inserted {
            recent.append(notice.id)
            let date = notice.date
            if let cutoff, !previous.contains(notice.id), date.map({ $0 >= cutoff }) ?? true {
                incoming.append(notice.id)
            }
            if let date { newest = max(newest, date) }
        }
        let limit = max(300, recent.count)
        for id in seen where recent.count < limit && unique.insert(id).inserted {
            recent.append(id)
        }
        seen = recent
        since = min(newest, now)
        return incoming
    }
}
