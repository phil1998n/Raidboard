// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import os

/// A single snapshot owns this short-lived trace. Codes come exclusively
/// from the app. No parser text, indices, values or variable paths are kept.
final class ReadingTrace: Sendable {
    enum Field: String, Sendable {
        case identity = "IDENTITY info", me = "ME permissions"
        case system = "SYSTEM metrics", cpu = "SYSTEM cpu", memory = "SYSTEM memory"
        case array = "ARRAY response", state = "ARRAY state", capacity = "ARRAY capacity"
        case devices = "ARRAY drives", ids = "ARRAY drive.id", parity = "ARRAY parity"
        case identityHTTP = "IDENTITY http.format", meHTTP = "ME http.format"
        case systemHTTP = "SYSTEM http.format", arrayHTTP = "ARRAY http.format"
        case identityJSON = "IDENTITY json.envelope", meJSON = "ME json.envelope"
        case systemJSON = "SYSTEM json.envelope", arrayJSON = "ARRAY json.envelope"
    }

    private let marker = OSAllocatedUnfairLock(initialState: Field?.none)
    var field: Field? { marker.withLock { $0 } }
    func mark(_ field: Field) { marker.withLock { $0 = field } }

    func format(_ query: ServerQuery, json: Bool = false) {
        switch query {
        case .identity: mark(json ? .identityJSON : .identityHTTP)
        case .me: mark(json ? .meJSON : .meHTTP)
        case .system: mark(json ? .systemJSON : .systemHTTP)
        case .array: mark(json ? .arrayJSON : .arrayHTTP)
        default: break
        }
    }

    func decoding(_ error: Error, query: ServerQuery) {
        let path: [String]
        switch error {
        case DecodingError.keyNotFound(let key, let context): path = context.codingPath.map(\.stringValue) + [key.stringValue]
        case DecodingError.valueNotFound(_, let context), DecodingError.typeMismatch(_, let context),
             DecodingError.dataCorrupted(let context): path = context.codingPath.map(\.stringValue)
        default: path = []
        }
        switch query {
        case .array:
            if path.contains("parityCheckStatus") { mark(.parity) }
            else if path.contains("capacity") { mark(.capacity) }
            else if path.contains("state") { mark(.state) }
            else if path.contains("id") { mark(.ids) }
            else if !Set(path).isDisjoint(with: ["disks", "caches", "parities"]) { mark(.devices) }
            else { mark(.array) }
        case .system:
            mark(path.contains("cpu") ? .cpu : path.contains("memory") ? .memory : .system)
        case .identity: mark(.identity)
        case .me: mark(.me)
        default: break
        }
    }
}
