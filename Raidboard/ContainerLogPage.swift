// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// A log entry is plain text from the server. Keep each event on one
/// logical line and prevent terminal or direction overrides in labels.
struct LogLine: Decodable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    let timestamp: String
    let message: String
    var description: String { "LogLine" }
    var debugDescription: String { description }

    private enum Keys: CodingKey { case timestamp, message }

    init(from decoder: Decoder) throws {
        let row = try decoder.container(keyedBy: Keys.self)
        timestamp = try row.decode(String.self, forKey: .timestamp)
        let raw = try row.decode(String.self, forKey: .message)
        guard ReadingTimestamp(timestamp) != nil, raw.utf8.count <= 16_384 else { throw ReadFailure.invalid }
        var text = ""
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 9: text += "\\t"
            case 10: text += "\\n"
            case 13: text += "\\r"
            case 0...31, 127...159, 0x061C, 0x200E...0x200F, 0x2028...0x202E, 0x2066...0x2069:
                text += "\\u{" + String(scalar.value, radix: 16, uppercase: true) + "}"
            default: text.unicodeScalars.append(scalar)
            }
        }
        message = text
    }
}

struct ContainerLogPage: Decodable, Sendable {
    static let limit = 300
    let containerId: String
    let lines: [LogLine]

    private enum Keys: CodingKey { case containerId, lines }
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        containerId = try box.decode(String.self, forKey: .containerId)
        var rows = try box.nestedUnkeyedContainer(forKey: .lines)
        var result: [LogLine] = []
        while !rows.isAtEnd {
            guard result.count < Self.limit else { throw ReadFailure.invalid }
            result.append(try rows.decode(LogLine.self))
        }
        lines = result
    }

    func checked(for id: String) throws -> [LogLine] {
        guard !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              containerId.utf8.elementsEqual(id.utf8) else { throw ReadFailure.identity }
        return lines
    }
}

struct ContainerLogReply: Decodable, Sendable {
    struct Docker: Decodable, Sendable {
        let id: String
        let logs: ContainerLogPage
    }
    let docker: Docker
}
