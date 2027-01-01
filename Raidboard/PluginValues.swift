// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation

enum PluginReading: Sendable {
    case state(PluginSnapshot)
    case active(PluginValues)
}

struct PluginValues: Sendable {
    struct Feature: Decodable, Sendable {
        let state: String
        let reason: String?
    }
    struct Device: Decodable, Sendable {
        let id, state, level: String
    }
    struct Plan: Decodable, Sendable {
        let id, action, time: String
        let target, date: String?
        let days: [Int]?
        let enabled, skipped: Bool
        let next: Int64?
        struct Last: Decodable, Sendable { let time: Int64; let outcome: String }
        let last: Last?
    }

    let report: PluginReport
    let features: [String:Feature]
    let devices: [Device]
    let plans: [Plan]
    let zone: TimeZone?
    let timestamp: Int64
    let interval: Int64
    let checked: Int64?
    let cacheSize: Int64?
    let cacheHit: Double?

    init(status: Data, features enabled: Set<PluginSnapshot.Feature>, now: Int64,
         histories: [HistoryPeriod:PluginHistory], array: ArrayReply?) throws {
        guard let object = try? JSONSerialization.jsonObject(with: status) as? [String:Any],
              let version = object["version"] as? String, (1...80).contains(version.utf8.count),
              let timestamp = object["time"] as? Int64 else { throw ReadFailure.invalid }
        self.timestamp = timestamp
        interval = object["interval"] as? Int64 ?? 300
        let decoder = JSONDecoder()
        func decode<T: Decodable>(_ raw: Any?) -> T? {
            guard let raw, let data = try? JSONSerialization.data(withJSONObject: raw, options: .fragmentsAllowed) else { return nil }
            return try? decoder.decode(T.self, from: data)
        }
        func list<T: Decodable>(_ raw: Any?) -> [T] {
            guard let rows = raw as? [Any] else { return [] }
            return rows.prefix(300).compactMap { decode($0) }
        }
        let flags = (object["features"] as? [String:Any] ?? [:]).compactMapValues { value -> Feature? in decode(value) }
        features = flags
        let push = object["push"] as? [String:Any]
        devices = flags["push"]?.state == "ok" ? list(push?["devices"]) : []
        let schedule = object["schedule"] as? [String:Any]
        let tz = (schedule?["zone"] as? String).flatMap(TimeZone.init(identifier:))
        zone = tz
        plans = flags["schedule"]?.state == "ok" && tz != nil ? list(schedule?["plans"]) : []
        let zfs = object["zfs"] as? [String:Any]
        let pools: [PluginReport.Pool] = enabled.contains(.zfs) ? list(zfs?["pools"]) : []
        let fans: [PluginReport.Fan] = enabled.contains(.fans) ? list(object["fans"]) : []
        let gpu: [PluginReport.GPU] = enabled.contains(.gpu) ? list(object["gpu"]) : []
        let updates = object["updates"] as? [String:Any]
        checked = updates?["checked"] as? Int64
        let cache = zfs?["cache"] as? [String:Any]
        cacheSize = cache?["size"] as? Int64
        cacheHit = cache?["hitPercent"] as? Double
        let plugins: [PluginReport.Update] = enabled.contains(.updates) ? list(updates?["plugins"]) : []
        let forecasts = array.flatMap { histories[.weeks]?.forecasts(at: now, storage: $0.array, pools: pools) } ?? []
        report = PluginReport(now: now, forecasts: forecasts, version: version, fans: fans.filter { $0.rpm >= 0 && !$0.name.isEmpty },
                              gpus: gpu.filter { !$0.name.isEmpty && $0.load.map { (0...100).contains($0) } != false &&
                                  $0.power.map { $0 >= 0 } != false }, pools: pools, updates: plugins.filter { $0.available != nil },
                              smart: enabled.contains(.smart) ? SavedSMART.parse(status, now: timestamp) : [],
                              histories: histories)
    }
}
