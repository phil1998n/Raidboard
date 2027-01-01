// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

struct LogEntry: Identifiable, Equatable, Sendable {
    enum Level: Sendable { case normal, warning, error }
    /// Grows with every line and stays the same when old ones go.
    let id: Int
    let at: Date?
    let text: String
    let level: Level
}

/// Splits the output of `docker logs --timestamps` and keeps the newest lines.
/// The complete log goes straight into a file, a talkative container would
/// otherwise soon fill the memory.
actor LogBuffer {
    private let maxLines, maxCharacters: Int
    private var lines: [LogEntry] = []
    private var characters = 0
    private var next = 0
    private var open = Data()

    init(maxLines: Int = 20_000, maxCharacters: Int = 4_000_000) {
        self.maxLines = maxLines
        self.maxCharacters = maxCharacters
    }

    /// May end within a line and even within a character.
    func add(_ data: Data) {
        var rest = data[...]
        while let end = rest.firstIndex(of: 10) {
            open += rest[rest.startIndex..<end].prefix(max(0, Self.maxLine - open.count))
            finishLine()
            rest = rest[rest.index(after: end)...]
        }
        open += rest.prefix(max(0, Self.maxLine - open.count))
        // Dropping single lines from the front would move all others each time.
        if lines.count > maxLines + maxLines / 10 || characters > maxCharacters + maxCharacters / 10 { trim() }
    }

    func finish() { if !open.isEmpty { finishLine() } }

    func snapshot() -> [LogEntry] {
        trim()
        return lines
    }

    private func trim() {
        var drop = max(0, lines.count - maxLines)
        characters -= lines.prefix(drop).reduce(0) { $0 + $1.text.utf8.count }
        while characters > maxCharacters, drop < lines.count { characters -= lines[drop].text.utf8.count; drop += 1 }
        lines.removeFirst(drop)
    }

    private func finishLine() {
        var line = String(decoding: open, as: UTF8.self)
        open = Data()
        if line.contains("\u{1B}") { line = Self.replace(Self.control, in: line) }
        let stamp = line.prefix { $0 != " " && $0 != "\r" && $0 != "\r\n" }
        let at = ReadingTimestamp(String(stamp))?.date
        if at != nil { line = String(line.dropFirst(stamp.count)); if line.first == " " { line.removeFirst() } }
        // Progress bars write over their line. What was there last counts.
        let last = line.unicodeScalars.split(separator: "\r").last.map(String.init) ?? ""
        let text = String(String.UnicodeScalarView(last.unicodeScalars.filter { scalar in
            switch scalar.value {
            case 9: true
            case 0...31, 127...159, 0x061C, 0x200E...0x200F, 0x2028...0x202E, 0x2066...0x2069: false
            default: true
            }
        }))
        lines.append(LogEntry(id: next, at: at, text: text, level: Self.level(text)))
        next += 1
        characters += text.utf8.count
    }

    private static func level(_ text: String) -> LogEntry.Level {
        let range = NSRange(text.startIndex..., in: text)
        if error.firstMatch(in: text, range: range) != nil { return .error }
        return warning.firstMatch(in: text, range: range) == nil ? .normal : .warning
    }

    private static func replace(_ pattern: NSRegularExpression, in text: String) -> String {
        pattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
    }

    private static let maxLine = 16_000
    /// Colours and other control sequences of a terminal.
    private static let control = try! NSRegularExpression(
        pattern: #"\x1B(\[[0-?]*[ -/]*[@-~]|\][^\x07\x1B]*(\x07|\x1B\\)?|[()][0-9A-Za-z]|[@-Z\\^_=>78])"#)
    /// Also finds “IOException” and “TypeError” but not “terror”. “0 errors” is good news.
    private static let error = try! NSRegularExpression(
        pattern: #"(?<!\b(?:no|0) )(?:\b(?:error|exception|fatal|critical|panic)|(?-i:[A-Za-z](?:Error|Exception)))s?\b(?!=(?:0|null|none|""))|\[(?:E|ERR|F)\]|\b(?:ERR|CRIT)\b"#,
        options: .caseInsensitive)
    private static let warning = try! NSRegularExpression(
        pattern: #"\bwarn(?:ing)?s?\b|\[(?:W|WRN)\]|\bWRN\b"#, options: .caseInsensitive)
}
