// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

struct ParityRun: Sendable, Equatable {
    let date: Date
    let duration: Int?
    let bytesPerSecond: Int64?
    let status: String
    let errors: Int?

    static func speed(_ text: String?) -> Int64? {
        guard let text, text.utf8.count <= 64,
              let matches = text.uppercased().wholeMatch(of: /[ \t]*([0-9]+(?:\.[0-9]+)?)[ \t]*([KMG]?)(B?)(?:\/S)?[ \t]*/),
              let value = Double(matches.1), value > 0 else { return nil }
        let factor: Double = switch matches.2 {
        case "K": 1_000
        case "M": 1_000_000
        case "G": 1_000_000_000
        default: matches.3.isEmpty && value < 100_000 ? 1_000_000 : 1
        }
        let result = value * factor
        guard result >= 1, result < Double(Int64.max) else { return nil }
        return Int64(result)
    }
}

struct ParityReply: Decodable, Sendable {
    static func isMissingFile(_ data: Data, profile: String? = nil) -> Bool {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (root["extensions"] as? [String: Any])?["fixtureProfile"] as? String == profile,
              root["data"] == nil || root["data"] is NSNull,
              let issues = root["errors"] as? [[String: Any]], issues.count == 1,
              (issues[0]["extensions"] as? [String: Any])?["code"] as? String == "INTERNAL_SERVER_ERROR",
              let message = issues[0]["message"] as? String else { return false }
        let prefix = "Parity history file not found: "
        return message.hasPrefix(prefix) &&
            !message.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func runs(at now: Date) throws -> [ParityRun] {
        guard parityHistory.count <= 1024 else { throw ReadFailure.invalid }
        let rows = try parityHistory.compactMap { try $0.parsed(at: now) }
        guard !rows.isEmpty || parityHistory.isEmpty else { throw ReadFailure.invalid }
        return rows.sorted { $0.date > $1.date }
    }

    let parityHistory: [Row]
    struct Row: Decodable, Sendable {
        let date, status, speed: String?
        let duration, errors: Int?

        func parsed(at now: Date) throws -> ParityRun? {
            try Task.checkCancellation()
            let valid = 0...Int(Int32.max)
            guard valid.contains(errors ?? 0), valid.contains(duration ?? 0) else { throw ReadFailure.invalid }
            guard let date, !date.isEmpty else { return nil }
            guard let instant = ReadingTimestamp(date)?.date, instant <= now else { throw ReadFailure.invalid }
            return ParityRun(date: instant, duration: duration.flatMap { $0 > 0 ? $0 : nil },
                             bytesPerSecond: ParityRun.speed(speed), status: status ?? "", errors: errors)
        }
    }
}

extension DemoReader {
    func parityRuns() throws -> [ParityRun] {
        _ = try verifiedIdentity()
        let account: Account = try response(.me)
        try account.requireViewer()
        do {
            let reply: ParityReply = try response(.parityHistory)
            return try reply.runs(at: Date(timeIntervalSince1970: Double(Self.referenceTime)))
        } catch ReadFailure.partial {
            // One specific API error means the server has never recorded a run.
            guard ParityReply.isMissingFile(try bytes(.parityHistory), profile: profile.rawValue)
            else { throw ReadFailure.partial }
            return []
        }
    }

    func smart(for disk: Overview.Disk) throws -> SavedSMART {
        let report = try plugin()
        let reply: ArrayReply = try response(.array)
        let all = reply.array.disks + reply.array.caches + reply.array.parities
        let matching = all.filter { $0.name == disk.name || $0.id == disk.id }
        guard matching.count == 1, matching.first?.id == disk.id, matching.first?.name == disk.name,
              matching.first?.status != "DISK_NP" else { throw ReadFailure.identity }
        let samples = report.smart.filter { $0.name == disk.name }
        guard samples.count == 1, let sample = samples.first else { throw ReadFailure.unavailable }
        return sample
    }
}

struct SavedSMART: Sendable {
    enum Level { case normal, warning, critical }
    struct Row: Sendable {
        let name, raw: String
        let level: Level
    }

    let name: String
    let time: Int64
    let asleep: Bool
    let health: String?
    let rows: [Row]

    private struct Samples: Decodable {
        let smart: [PluginElement<Sample>]

        struct Counter: Decodable {
            let count: Int64?
            init(from decoder: Decoder) throws {
                let field = try decoder.singleValueContainer()
                if let value = try? field.decode(Int64.self) {
                    count = value
                } else if let raw = try? field.decode(String.self), raw.utf8.count <= 30 {
                    count = raw.hasPrefix("0x") ? Int64(raw.dropFirst(2), radix: 16) : Int64(raw)
                } else { count = nil }
            }
        }

        struct Sample: Decodable {
            let name: String
            let time: Int64?
            let asleep: Bool
            let health: String?
            let attributes: [PluginElement<Attribute>]?
            let nvme: [String: Counter]?
        }
        struct Attribute: Decodable {
            let id: Int?
            let name, raw: String
            let failed: String?

            var row: Row {
                let digits = raw.drop(while: \.isWhitespace).prefix(while: \.isNumber)
                let suspect = [5, 187, 188, 197, 198].contains(id ?? -1) && digits.contains { $0 != "0" }
                let level: Level = failed == "now" ? .critical : (failed == "past" || suspect ? .warning : .normal)
                return Row(name: name.replacingOccurrences(of: "_", with: " "), raw: raw, level: level)
            }
        }
    }

    static func parse(_ data: Data, now: Int64) -> [SavedSMART] {
        guard let entries = try? JSONDecoder().decode(Samples.self, from: data).smart, entries.count <= 256 else { return [] }
        let samples = entries.compactMap(\.value)
        let groups = Dictionary(grouping: samples, by: \.name)
        return samples.compactMap { sample in
            guard groups[sample.name]?.count == 1, !sample.name.isEmpty,
                  let time = sample.time, time > 0, time <= now,
                  (sample.attributes?.count ?? 0) <= 256 else { return nil }
            var rows = (sample.attributes ?? []).compactMap(\.value).map(\.row)
            if let nvme = sample.nvme {
                let limit = nvme["availableSpareThreshold"]?.count
                for field in ["criticalWarning", "availableSpare", "availableSpareThreshold", "percentageUsed",
                              "dataUnitsRead", "dataUnitsWritten", "powerCycles", "powerOnHours", "unsafeShutdowns", "mediaErrors"] {
                    guard let count = nvme[field]?.count, count >= 0 else { continue }
                    var level = Level.normal
                    if field == "criticalWarning" && count > 0 { level = .critical }
                    if field == "availableSpare", let limit, count < limit { level = .critical }
                    if (field == "mediaErrors" && count > 0) || (field == "percentageUsed" && count >= 100) { level = .warning }
                    let percentage = ["availableSpare", "availableSpareThreshold", "percentageUsed"].contains(field)
                    let text: String
                    if field == "dataUnitsRead" || field == "dataUnitsWritten" {
                        text = String(format: "%.1f TB", locale: Locale(identifier: "en_US_POSIX"), Double(count) * 512_000 / 1e12)
                    } else { text = String(count) + (percentage ? "%" : "") }
                    let name = field.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
                    rows.append(Row(name: name.capitalized, raw: text, level: level))
                }
            }
            guard !rows.isEmpty || ["ok", "failed"].contains(sample.health ?? "") else { return nil }
            return SavedSMART(name: sample.name, time: time, asleep: sample.asleep, health: sample.health, rows: rows)
        }
    }
}
