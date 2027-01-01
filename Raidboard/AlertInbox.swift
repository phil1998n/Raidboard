// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import CryptoKit

/// Input is already authenticated and decrypted by a future provider.
/// There is intentionally no URL, command, credential or device token in an event.
struct RaidAlert: Equatable, Sendable {
    enum Level: String, Codable, Sendable { case normal, warning, alert }
    let level: Level
    let subject, text: String
    let test: Bool
}

struct AlertInbox: Codable, Sendable {
    private struct Payload: Decodable {
        let v, time: Int64
        let id, ref: String
        let level: RaidAlert.Level
        let subject, text: String?
        let test: Bool?
    }
    private let revision: UUID
    private var seen = [Data]()
    private var missed = 0
    private var offline = false
    private var reportedProblem = false
    enum Event: Equatable { case offline, online, checkAccess }

    init(revision: UUID) { self.revision = revision }

    /// The caller selects the expected reference from protected settings.
    /// Input must never select a profile on its own.
    mutating func receive(_ data: Data, revision: UUID, reference: String, minimum: RaidAlert.Level,
                          now: Int64 = Int64(Date().timeIntervalSince1970)) -> RaidAlert? {
        guard self.revision == revision, data.count <= 16_384,
              reference.wholeMatch(of: /[A-Za-z0-9_-]{1,64}/) != nil,
              let payload = try? JSONDecoder().decode(Payload.self, from: data),
              payload.ref == reference, payload.v == 1, (1...100).contains(payload.id.utf8.count),
              (1...32_503_680_000).contains(payload.time), payload.time - 300 <= now else { return nil }
        if payload.test != true {
            if minimum == .alert && payload.level != .alert { return nil }
            if minimum == .warning && payload.level == .normal { return nil }
        }
        let digest = Data(SHA256.hash(data: Data(payload.id.utf8)))
        guard !seen.contains(digest) else { return nil }
        seen.insert(digest, at: 0)
        seen = Array(seen.prefix(300))
        func clean(_ text: String?) -> String {
            String(String.UnicodeScalarView((text ?? "").unicodeScalars.filter {
                !CharacterSet.controlCharacters.contains($0) && !$0.properties.isDefaultIgnorableCodePoint
            }.prefix(1000)))
        }
        return RaidAlert(level: payload.level, subject: clean(payload.subject),
                         text: clean(payload.text), test: payload.test == true)
    }

    enum Result { case success, unreachable, accessProblem }
    mutating func monitor(_ result: Result, revision: UUID, atHome: Bool) -> Event? {
        guard self.revision == revision else { return nil }
        if result == .success {
            let event: Event? = offline ? .online : nil
            offline = false
            missed = 0
            reportedProblem = false
            return event
        }
        guard atHome else { return nil }
        if result == .accessProblem {
            missed = 0
            defer { reportedProblem = true }
            return reportedProblem ? nil : .checkAccess
        }
        missed = max(0, min(1, missed)) + 1
        guard missed == 2, !offline else { return nil }
        offline = true
        return .offline
    }
}
