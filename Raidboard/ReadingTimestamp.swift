// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

struct ReadingTimestamp: Equatable, Sendable {
    let wholeSeconds: Date
    let nanos: Int64
    var date: Date { wholeSeconds.addingTimeInterval(Double(nanos) / 1_000_000_000) }

    init?(_ raw: String?) {
        guard let text = raw, text.utf8.count <= 35 else { return nil }
        // Parse the fraction separately so Date rounding cannot admit an out-of-window pair.
        let format = /([0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2})(?:\.([0-9]{1,9}))?(Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])/
        // Foundation normalizes impossible dates and times (e.g. February 30).
        // Check the written fields at UTC before applying the supplied offset.
        guard let parts = text.wholeMatch(of: format) else { return nil }
        let local = String(parts.1) + "Z"
        guard let check = try? Date(local, strategy: .iso8601), check.ISO8601Format() == local,
              let date = try? Date(String(parts.1) + String(parts.3), strategy: .iso8601) else { return nil }
        let fraction = String(parts.2 ?? "")
        let nanos = Int64(fraction + String(repeating: "0", count: 9 - fraction.count)) ?? 0
        self.wholeSeconds = date
        self.nanos = nanos
    }
}
