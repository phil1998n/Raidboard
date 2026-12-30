// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

struct PluginReport: Sendable {
    let now: Int64
    let version: String
    let fans: [Fan]
    let gpus: [GPU]
    let pools: [Pool]
    let updates: [Update]
    let smart: [SavedSMART]
    let histories: [HistoryPeriod: PluginHistory]
    var history: PluginHistory? { histories[.weeks] }

    struct Fan: Decodable, Sendable { let name: String; let rpm: Int }
    struct GPU: Decodable, Sendable { let name: String; let asleep: Bool; let load, power: Double? }
    struct Pool: Decodable, Sendable { let name, state: String; let used, size: Int64? }
    struct Update: Decodable, Sendable { let name, installed: String; let available: String? }
}

/// Decode independent rows separately so a malformed optional entry cannot hide another device.
struct PluginElement<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

private struct PluginFields: Decodable {
    let version: String
    let time: Int64
    let fans: [PluginReport.Fan]
    let gpu: [PluginReport.GPU]
    let pools: [PluginReport.Pool]
    let updates: [PluginReport.Update]
    private enum Keys: CodingKey { case version, time, fans, gpu, zfs, pools, updates, plugins }

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Keys.self)
        version = try root.decode(String.self, forKey: .version)
        time = try root.decode(Int64.self, forKey: .time)
        func rows<T: Decodable>(_ key: Keys, in parent: Keys? = nil) -> [T] {
            do {
                let box = try parent.map { try root.nestedContainer(keyedBy: Keys.self, forKey: $0) } ?? root
                let decoded = try box.decode([PluginElement<T>].self, forKey: key)
                return decoded.prefix(300).compactMap(\.value)
            } catch { return [] }
        }
        fans = rows(.fans)
        gpu = rows(.gpu)
        pools = rows(.pools, in: .zfs)
        updates = rows(.plugins, in: .updates)
    }
}

private struct PluginList: Decodable { let installedUnraidPlugins: [String] }
private struct StatusLine: Decodable {
    let logFile: Row
    struct Row: Decodable { let content: String }
}

extension DemoReader {
    // All plugin measurements and the freshness check share a frozen demo clock.
    static let referenceTime: Int64 = 1798621200

    func plugin() throws -> PluginReport {
        _ = try verifiedIdentity()
        let account: Account = try response(.me)
        try account.requireViewer()
        guard account.canRead("LOGS") else { throw ReadFailure.denied }
        let installed: PluginList = try response(.plugins)
        guard installed.installedUnraidPlugins.contains("raidboard.plg") else { throw ReadFailure.unavailable }
        let status: StatusLine = try response(.pluginStatus)
        let state = try PluginSnapshot.parse(plugins: bytes(.plugins), status: bytes(.pluginStatus), now: Self.referenceTime)
        guard case .current(let features) = state else {
            if state == .needsUpdate { throw ReadFailure.unsupported }
            if state == .stale { throw ReadFailure.unavailable }
            throw ReadFailure.invalid
        }
        let decoder = JSONDecoder()
        guard let fields = try? decoder.decode(PluginFields.self, from: Data(status.logFile.content.utf8)) else {
            throw ReadFailure.invalid
        }
        var histories = [HistoryPeriod: PluginHistory]()
        if features.contains(.history) {
            for period in HistoryPeriod.allCases {
                try Task.checkCancellation()
                guard let line: StatusLine = try? response(period.operation),
                      let values = try? decoder.decode(PluginHistory.self, from: Data(line.logFile.content.utf8)),
                      period.accepts(values, at: Self.referenceTime) else { continue }
                histories[period] = values
            }
        }
        try Task.checkCancellation()
        return PluginReport(
            now: Self.referenceTime,
            version: fields.version,
            fans: features.contains(.fans) ? fields.fans.filter { $0.rpm >= 0 } : [],
            gpus: features.contains(.gpu) ? fields.gpu : [],
            pools: features.contains(.zfs) ? fields.pools : [],
            updates: features.contains(.updates) ? fields.updates.filter { $0.available != nil } : [],
            smart: features.contains(.smart) ? SavedSMART.parse(Data(status.logFile.content.utf8), now: fields.time) : [],
            histories: histories
        )
    }
}
