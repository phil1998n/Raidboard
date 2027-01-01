// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// A snapshot of one check. Never fill gaps from a previous run or the history list.
struct ParityCheck: Equatable, Sendable {
    let status: String
    let errors, progress: Int?
    let correcting: Bool?
    let bytesPerSecond: Int64?
    let date: Date?

    var active: Bool { status == "RUNNING" || status == "PAUSED" }

    init(_ raw: ArrayReply.Storage.Parity, state: String, fresh: Bool, now: Date) {
        let active = fresh && state == "STARTED" && ["RUNNING", "PAUSED"].contains(raw.status)
        let finished = ["COMPLETED", "CANCELLED", "FAILED"].contains(raw.status)
        status = active || finished || raw.status == "NEVER_RUN" ? raw.status : "UNKNOWN"
        errors = raw.errors
        progress = active ? raw.progress.flatMap { (0...100).contains($0) ? $0 : nil } : nil
        correcting = active ? raw.correcting : nil
        bytesPerSecond = status == "RUNNING" ? ParityRun.speed(raw.speed) : nil
        if finished, let parsed = ReadingTimestamp(raw.date)?.date, parsed <= now {
            date = parsed
        } else { date = nil }
    }
}

extension ArrayReply.Storage {
    struct Parity: Decodable, Sendable {
        let status: String
        let errors, progress: Int?
        let correcting: Bool?
        let speed, date: String?
        var paused, running: Bool?

        static let unavailable = Self()

        private init() {
            status = "UNKNOWN"
            errors = nil
            progress = nil
            correcting = nil
            speed = nil
            date = nil
        }

        private enum Keys: CodingKey { case status, errors, progress, correcting, speed, date, paused, running }

        init(from decoder: Decoder) throws {
            let fields = try decoder.container(keyedBy: Keys.self)
            status = try fields.decode(String.self, forKey: .status)
            errors = try fields.decodeIfPresent(Int.self, forKey: .errors)
            // A malformed optional measurement must not suppress the check or its error count.
            progress = try? fields.decode(Int.self, forKey: .progress)
            correcting = try? fields.decode(Bool.self, forKey: .correcting)
            speed = try? fields.decode(String.self, forKey: .speed)
            // Keep malformed metadata distinct from a legitimately absent
            // optional timestamp. It may be displayed without allowing control.
            if fields.contains(.date), try !fields.decodeNil(forKey: .date) {
                date = (try? fields.decode(String.self, forKey: .date)) ?? ""
            } else { date = nil }
            paused = try fields.decodeIfPresent(Bool.self, forKey: .paused)
            running = try fields.decodeIfPresent(Bool.self, forKey: .running)
        }
    }
}
