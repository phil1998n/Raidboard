// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// A single, bounded HTTP/1.1 GraphQL response on an exclusive connection.
/// No redirects, compression, cookies, upgrades, trailers or pipelining.
struct LANResponse {
    let status: Int
    let mime: String
    let data: Data

    static func read(limit: Int, receive: () throws -> Data) throws -> LANResponse {
        var buffer = Data()
        var budget = 32_768
        let newline = Data([13, 10])
        func more() throws {
            let bytes = try receive()
            guard !bytes.isEmpty, bytes.count <= 16_384 else { throw ReadFailure.connectionLost }
            buffer.append(bytes)
        }
        func line() throws -> String {
            while true {
                if let range = buffer.range(of: newline) {
                    let bytes = buffer[..<range.lowerBound]
                    budget -= bytes.count + 2
                    guard budget >= 0, bytes.allSatisfy({ (32...126).contains($0) }) else { throw ReadFailure.invalid }
                    buffer.removeSubrange(..<range.upperBound)
                    return String(decoding: bytes, as: UTF8.self)
                }
                guard buffer.count < budget else { throw ReadFailure.invalid }
                try more()
            }
        }
        var body = Data()
        func append(_ length: Int) throws {
            guard length >= 0, length <= limit - body.count else { throw ReadFailure.invalid }
            var count = length
            while count > 0 {
                if buffer.isEmpty { try more() }
                let n = min(count, buffer.count)
                body.append(buffer.prefix(n))
                buffer.removeFirst(n)
                count -= n
            }
        }

        let first = try line().split(separator: " ", maxSplits: 2, omittingEmptySubsequences: false)
        guard first.count >= 2, first[0] == "HTTP/1.1", first[1].count == 3,
              let status = Int(first[1]), String(status) == first[1] else { throw ReadFailure.invalid }
        if (300..<400).contains(status) { throw ReadFailure.identity }
        guard [200, 400, 401, 403].contains(status) else { throw ReadFailure.unavailable }
        var fields = [String: String]()
        while true {
            let header = try line()
            if header.isEmpty { break }
            let parts = header.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty,
                  parts[0].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
            else { throw ReadFailure.invalid }
            let name = parts[0].lowercased()
            let value = parts[1].trimmingCharacters(in: .whitespaces).lowercased()
            switch name {
            case "content-type", "content-length", "transfer-encoding", "connection":
                guard fields.updateValue(value, forKey: name) == nil else { throw ReadFailure.invalid }
            case "location", "upgrade", "content-encoding", "trailer", "proxy-authenticate":
                throw ReadFailure.invalid
            default: break
            }
        }
        guard fields["connection"] == nil || fields["connection"] == "keep-alive",
              let type = fields["content-type"]?.split(separator: ";", omittingEmptySubsequences: false).first,
              type == "application/json" || type == "application/graphql-response+json" else { throw ReadFailure.invalid }
        if let text = fields["content-length"] {
            guard fields["transfer-encoding"] == nil, let length = Int(text),
                  String(length) == text, length > 0 else { throw ReadFailure.invalid }
            try append(length)
        } else {
            guard fields["transfer-encoding"] == "chunked" else { throw ReadFailure.invalid }
            while true {
                let hex = try line()
                guard (1...8).contains(hex.count), hex.allSatisfy(\.isHexDigit),
                      let length = Int(hex, radix: 16) else { throw ReadFailure.invalid }
                try append(length)
                guard try line().isEmpty else { throw ReadFailure.invalid }
                if length == 0 { break }
            }
        }
        guard buffer.isEmpty, !body.isEmpty else { throw ReadFailure.invalid }
        return LANResponse(status: status, mime: String(type), data: body)
    }
}
