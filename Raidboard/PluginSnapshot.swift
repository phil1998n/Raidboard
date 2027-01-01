// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// Offline adapter for the two GraphQL responses described in Plugin/docs/PROTOCOL.md.
/// Only features useful for display can pass this boundary.
enum PluginSnapshot: Equatable {
    enum Feature: String, CaseIterable {
        case smart, updates, fans, gpu, zfs, history
    }

    case absent, invalid, needsUpdate, stale
    case current(Set<Feature>)

    private struct Response<Payload: Decodable>: Decodable {
        let data: Payload
        let errors: [GraphQLError]?
        struct GraphQLError: Decodable {}
    }

    private struct Plugins: Decodable { let installedUnraidPlugins: [String] }
    private struct Log: Decodable {
        let logFile: Line
        struct Line: Decodable { let content: String }
    }

    private struct Header: Decodable { let schema: Int }
    private struct Status: Decodable {
        let time: Int64
        let interval: Int64
        let features: [String: FeatureState]
        struct FeatureState: Decodable {
            let state: String?
            private enum CodingKeys: String, CodingKey { case state }
            init(from decoder: Decoder) {
                let object = try? decoder.container(keyedBy: CodingKeys.self)
                state = try? object?.decode(String.self, forKey: .state)
            }
        }
    }

    static func parse(plugins: Data, status: Data?, now: Int64) -> Self {
        let decoder = JSONDecoder()
        guard let list = try? decoder.decode(Response<Plugins>.self, from: plugins),
              list.errors?.isEmpty != false else { return .invalid }
        guard list.data.installedUnraidPlugins.contains("raidboard.plg") else { return .absent }
        guard let status, let response = try? decoder.decode(Response<Log>.self, from: status),
              response.errors?.isEmpty != false else { return .invalid }

        let line = Data(response.data.logFile.content.utf8)
        return parse(line: line, now: now)
    }

    static func parse(line: Data, now: Int64) -> Self {
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: line) else { return .invalid }
        if header.schema > 1 { return .needsUpdate }
        guard header.schema == 1, let info = try? decoder.decode(Status.self, from: line),
              (1...86_400).contains(info.interval), info.time > 0, info.time <= now
        else { return .invalid }
        guard now - info.time <= 3 * info.interval else { return .stale }
        return .current(Set(Feature.allCases.filter { info.features[$0.rawValue]?.state == "ok" }))
    }
}
