// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

struct InterfaceCounter: Sendable {
    let session: UUID
    let name, id: String
    let milliseconds, received, sent: Int64
    var submillisecondNanos: Int64 = 0

    struct Rates: Sendable, Equatable {
        let received, sent: Int64
    }

    func rates(after old: Self?) -> Rates? {
        guard let old, old.session == session, old.name == name, old.id == id,
              old.received >= 0, old.sent >= 0, received >= old.received, sent >= old.sent else { return nil }
        let (elapsed, overflow) = milliseconds.subtractingReportingOverflow(old.milliseconds)
        guard !overflow, (500...60_000).contains(elapsed) else { return nil }
        guard (0..<1_000_000).contains(submillisecondNanos),
              (0..<1_000_000).contains(old.submillisecondNanos) else { return nil }
        let nanos = elapsed * 1_000_000 + submillisecondNanos - old.submillisecondNanos
        guard (500_000_000...60_000_000_000).contains(nanos) else { return nil }
        func rate(_ delta: Int64) -> Int64? {
            let product = UInt64(delta).multipliedFullWidth(by: 1_000_000_000)
            guard product.high < UInt64(nanos) else { return nil }
            return Int64(exactly: UInt64(nanos).dividingFullWidth(product).quotient)
        }
        guard let incoming = rate(received - old.received), let outgoing = rate(sent - old.sent) else { return nil }
        return Rates(received: incoming, sent: outgoing)
    }
}

struct InterfaceReading: Identifiable, Equatable, Sendable {
    let id, name: String
    let address: String?
    let speed: Int?
    let up: Bool?
    let received, sent: Int64
    var rates: InterfaceCounter.Rates?
}

struct NetworkReply: Decodable {
    let info: Info
    let metrics: Metrics

    struct Info: Decodable {
        let id: String?
        let networkInterfaces: [Adapter]
        struct Adapter: Decodable {
            let name: String
            let speed: Int?
            let ipAddress: String?
        }
    }

    struct Metrics: Decodable {
        let network: [Row]
        struct Row: Decodable {
            let id, name: String
            let operstate, lastUpdated: String?
            let bytesReceived, bytesSent: ByteCount

            func counter(session: UUID) -> InterfaceCounter? {
                guard let stamp = ReadingTimestamp(lastUpdated) else { return nil }
                let date = stamp.wholeSeconds
                let nanos = stamp.nanos
                let time = Int64(date.timeIntervalSince1970.rounded()) * 1000 + nanos / 1_000_000
                return InterfaceCounter(session: session, name: name, id: id, milliseconds: time,
                                        received: bytesReceived.value, sent: bytesSent.value, submillisecondNanos: nanos % 1_000_000)
            }
        }
    }

    private static let hidden = ["lo", "veth", "docker", "br-", "virbr", "vnet", "vhost", "shim", "tunl",
                                 "sit", "ip6", "dummy", "erspan", "gre", "teql", "ifb", "vibr", "macvtap"]

    func validate() throws {
        for keys in [info.networkInterfaces.map(\.name), metrics.network.map(\.name), metrics.network.map(\.id)] {
            guard keys.count <= 256, Set(keys).count == keys.count,
                  !keys.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
            else { throw ReadFailure.invalid }
        }
    }

    struct Sample: Sendable {
        let session: UUID
        let rows: [InterfaceReading]
        fileprivate let counters: [String: InterfaceCounter]
    }

    func sample(after previous: Sample? = nil) throws -> Sample {
        try validate()
        let session = previous?.session ?? UUID()
        var counters = [String: InterfaceCounter]()
        var result: [InterfaceReading] = []
        for row in metrics.network where !Self.hidden.contains(where: row.name.hasPrefix) {
            let info = info.networkInterfaces.first { $0.name == row.name }
            let address = info?.ipAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
            let speed = info?.speed.flatMap { $0 > 0 && !row.name.hasPrefix("br") ? $0 : nil }
            let state: Bool? = switch row.operstate {
            case "up": true
            case "down": false
            default: nil
            }
            let current = row.counter(session: session)
            let old = previous?.counters[row.name]
            // A replayed or out-of-order time must not seed the next interval.
            if let current {
                if let old, old.id == current.id,
                   (current.milliseconds, current.submillisecondNanos) <= (old.milliseconds, old.submillisecondNanos) {
                    counters[row.name] = nil
                } else {
                    counters[row.name] = current
                }
            }
            result.append(InterfaceReading(id: row.id, name: row.name,
                address: address?.isEmpty == false ? address : nil, speed: speed, up: state,
                received: row.bytesReceived.value, sent: row.bytesSent.value,
                rates: current?.rates(after: old)))
        }
        result.sort {
            if ($0.address == nil) != ($1.address == nil) { return $0.address != nil }
            if ($0.up == true) != ($1.up == true) { return $0.up == true }
            return $0.name < $1.name
        }
        return Sample(session: session, rows: result, counters: counters)
    }
}

extension DemoReader {
    func interfaces() throws -> [InterfaceReading] {
        _ = try verifiedIdentity()
        let account: Account = try response(.me)
        try account.requireViewer()
        guard account.canRead("NETWORK") else { throw ReadFailure.denied }
        // The two local replies represent one snapshot pair. Never carry a counter across calls.
        let previous: NetworkReply? = try? response(.networkPrevious)
        let current: NetworkReply = try response(.network)
        try Task.checkCancellation()
        return try current.sample(after: try? previous?.sample()).rows
    }
}

struct PowerReport: Equatable, Decodable, Sendable {
    enum State { case online, onBattery, low, replace, disconnected, unknown }
    let name: String?
    let state: State
    let charge, runtime, load, watts: Int?

    private enum Field: CodingKey {
        case name, status, battery, power, chargeLevel, estimatedRuntime, loadPercentage, currentPower
    }

    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Field.self)
        name = try? fields.decode(String.self, forKey: .name)
        let words = try fields.decode(String.self, forKey: .status).uppercased().split(whereSeparator: \.isWhitespace)
        if words.contains("COMMLOST") { state = .disconnected }
        else if words.contains("LOWBATT") { state = .low }
        else if words.contains("ONBATT") { state = .onBattery }
        else if words.contains("REPLACEBATT") { state = .replace }
        else if words.contains("ONLINE") { state = .online }
        else { state = .unknown }
        guard state != .disconnected else {
            charge = nil
            runtime = nil
            load = nil
            watts = nil
            return
        }
        let battery = try? fields.nestedContainer(keyedBy: Field.self, forKey: .battery)
        let power = try? fields.nestedContainer(keyedBy: Field.self, forKey: .power)
        charge = (try? battery?.decode(Int.self, forKey: .chargeLevel)).flatMap { (0...100).contains($0) ? $0 : nil }
        runtime = (try? battery?.decode(Int.self, forKey: .estimatedRuntime)).flatMap { $0 > 0 ? $0 : nil }
        load = (try? power?.decode(Int.self, forKey: .loadPercentage)).flatMap { $0 >= 0 ? $0 : nil }
        watts = (try? power?.decode(Double.self, forKey: .currentPower)).flatMap { $0 >= 0 ? Int(exactly: $0.rounded()) : nil }
    }
}
