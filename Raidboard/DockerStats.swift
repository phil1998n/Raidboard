// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

struct DockerStats: Decodable, Sendable {
    let id: String
    let cpuPercent: Double
    let memUsage: String
    let memPercent: Double

    private init(id: String, cpuPercent: Double, memUsage: String, memPercent: Double) {
        self.id = id
        self.cpuPercent = cpuPercent
        self.memUsage = memUsage
        self.memPercent = memPercent
    }

    struct Frame: Decodable {
        let type: String
        let id: String?
    }
    private struct Result: Decodable {
        let payload: Payload
        struct Payload: Decodable {
            let data: Row
            let errors: [Errors.Issue]?
        }
        struct Row: Decodable { let dockerContainerStats: DockerStats }
    }

    static func parse(_ message: Data) throws -> Self {
        let decoder = JSONDecoder()
        let frame = try decoder.decode(Frame.self, from: message)
        guard frame.id == "stats", frame.type == "next" else { throw ReadFailure.invalid }
        let response = try decoder.decode(Result.self, from: message).payload
        let stats = response.data.dockerContainerStats
        guard response.errors?.isEmpty != false, stats.cpuPercent >= 0, (0...100).contains(stats.memPercent),
              stats.id.utf8.count <= 512, stats.memUsage.utf8.count <= 160 else { throw ReadFailure.invalid }
        return stats
    }

    static func short(_ id: String) -> String {
        String((id.components(separatedBy: ":").last ?? "").prefix(12))
    }

    func target(in items: [Overview.Service]) -> String? {
        let plain = id.replacingOccurrences(of: "\u{1B}\\[[0-9;?]*[A-Za-z]", with: "", options: .regularExpression)
        let short = Self.short(plain)
        guard !short.isEmpty else { return nil }
        let matches = items.filter { Self.short($0.id) == short }
        guard matches.count == 1, let row = matches.first, row.running else { return nil }
        return row.id
    }

    /// The server may send rows without values while a container starts. They
    /// must not end the readings of all others.
    static func next(_ message: Data, skipped: inout Int) throws -> Self? {
        guard try JSONDecoder().decode(Frame.self, from: message).type == "next" else { throw ReadFailure.invalid }
        if let stats = try? parse(message) { skipped = 0; return stats }
        skipped += 1
        guard skipped < 200 else { throw ReadFailure.invalid }
        return nil
    }

    static func used(_ text: String) -> Int64? {
        let prefix = text.prefix { $0 != "/" }.trimmingCharacters(in: .whitespaces)
        let number = prefix.prefix { $0.isNumber || $0 == "." }
        let suffix = prefix.dropFirst(number.count).trimmingCharacters(in: .whitespaces).lowercased()
        let units = ["b", "kb", "mb", "gb", "tb"]
        let binary = suffix.hasSuffix("ib")
        let unit = binary ? String(suffix.dropLast(2)) + "b" : suffix
        guard let value = Double(number), value >= 0, let n = units.firstIndex(of: unit),
              !binary || n > 0 else { return nil }
        let bytes = value * pow(binary ? 1024.0 : 1000.0, Double(n))
        guard bytes < Double(Int64.max) else { return nil }
        return Int64(bytes)
    }

    static func bytes(_ bytes: Int64, locale: Locale = .current) -> String {
        let units = ["B", "KB", "MB", "GB", "TB", "PB"]
        var value = Double(bytes)
        var unit = 0
        while value >= 1000 && unit < units.count - 1 { value /= 1000; unit += 1 }
        let digits = unit >= 2 && value < 100 && (value * 10).rounded().truncatingRemainder(dividingBy: 10) != 0 ? 1 : 0
        return decimal(value, digits, locale) + " " + units[unit]
    }

    /// A line like `0123456789ab;7.50%;1.5GiB / 62.7GiB;2.39%` of `docker stats`.
    init?(line: String) {
        let parts = line.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ";")
        guard parts.count == 4, parts[0].wholeMatch(of: /[a-f0-9]{12,64}/) != nil, parts[1].hasSuffix("%"), parts[3].hasSuffix("%"),
              let cpu = Double(parts[1].dropLast()), cpu >= 0, cpu.isFinite,
              let memory = Double(parts[3].dropLast()), (0...100).contains(memory), Self.used(parts[2]) != nil else { return nil }
        self.init(id: parts[0], cpuPercent: cpu, memUsage: parts[2], memPercent: memory)
    }

    static func percent(_ value: Double, locale: Locale = .current) -> String {
        decimal(value, value < 10 ? 1 : 0, locale) + " %"
    }

    private static func decimal(_ value: Double, _ digits: Int, _ locale: Locale) -> String {
        let scale = digits == 1 ? 10.0 : 1.0
        return ((value * scale).rounded() / scale).formatted(.number.locale(locale)
            .grouping(.never).precision(.fractionLength(digits)))
    }
}

/// Notices when a server accepts the question for readings but never answers.
struct StatsSilence {
    private(set) var silent = false
    private var since: ContinuousClock.Instant?

    mutating func waiting(_ now: ContinuousClock.Instant = .now) {
        let start = since ?? now
        since = start
        if start.duration(to: now) >= .seconds(12), !silent { silent = true }
    }
    mutating func heard(_ now: ContinuousClock.Instant = .now) { since = now; if silent { silent = false } }
    /// Nobody waits any more. What was found out stays known for the next time.
    mutating func paused() { if since != nil { since = nil } }
}
