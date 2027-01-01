// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation

struct WakeAddress: Hashable, Sendable {
    let bytes: [UInt8]
    var formatted: String { bytes.map { String(format: "%02x", $0) }.joined(separator: ":") }
    init?(_ text: String) {
        let input = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        guard input.count == 12 || (input.count == 17 && [45,58].contains(input[2]) &&
            [5,8,11,14].allSatisfy({ input[$0] == input[2] })) else { return nil }
        let digits = input.filter { $0 != 45 && $0 != 58 }
        guard digits.count == 12, digits.allSatisfy({ (48...57).contains($0) ||
            (65...70).contains($0) || (97...102).contains($0) }) else { return nil }
        var values = [UInt8]()
        for index in stride(from: 0, to: 12, by: 2) {
            guard let byte = UInt8(String(decoding: digits[index...index+1], as: UTF8.self), radix: 16) else { return nil }
            values.append(byte)
        }
        guard values[0] & 1 == 0, values.contains(where: { $0 != 0 }) else { return nil }
        bytes = values
    }

    var packet: Data {
        var data = Data(repeating: 255, count: 6)
        for _ in 0..<16 { data.append(contentsOf: bytes) }
        return data
    }
}

struct WakePlan: Sendable {
    struct Adapter: Decodable, Sendable {
        let name: String
        let ipAddress, macAddress: String?
    }
    let addresses: [WakeAddress]
    let manual: Bool

    init(manual text: String) throws {
        guard text.utf8.count <= 200 else { throw ReadFailure.invalid }
        let items = text.split { ",;".contains($0) || $0.isWhitespace }
        let values = items.compactMap { WakeAddress(String($0)) }
        guard values.count == items.count, Set(values).count == values.count else { throw ReadFailure.invalid }
        addresses = values
        manual = true
    }

    init(discovered adapters: [Adapter]) {
        var found = [WakeAddress]()
        for item in adapters where item.name.wholeMatch(of: /(eth|br|bond)[0-9]+/) != nil {
            guard item.name.hasPrefix("eth") || item.ipAddress?.isEmpty == false,
                  let mac = item.macAddress.flatMap(WakeAddress.init), !found.contains(mac) else { continue }
            found.append(mac)
            if found.count == 4 { break }
        }
        addresses = found
        manual = false
    }
}

struct WakeLink: Hashable, Sendable {
    let index: UInt32
    let ip, mask: UInt32
    var broadcast: UInt32? {
        let bits = mask.nonzeroBitCount
        guard index > 0, (1...30).contains(bits), mask == UInt32.max << (32 - bits) else { return nil }
        return ip | ~mask
    }
}

struct WakeSender: Sendable {
    let links: @Sendable () -> Set<WakeLink>
    let transmit: @Sendable (WakeLink, UInt32, UInt16, Data) -> Bool
    var pause: @Sendable () async throws -> Void = { try await Task.sleep(for: .milliseconds(200)) }

    func wake(_ plan: WakePlan, allowed: @Sendable () -> Bool) async throws -> Bool {
        guard allowed() else { throw ReadFailure.denied }
        var sent = false
        let initial = links()
        guard !plan.addresses.isEmpty, !initial.isEmpty else { return false }
        for round in 0..<3 {
            if round > 0 { try await pause() }
            try Task.checkCancellation()
            for link in initial.intersection(links()) {
                guard let subnet = link.broadcast else { continue }
                for address in plan.addresses {
                    let packet = address.packet
                    for host in Set([subnet, UInt32.max]) {
                        for port: UInt16 in [9, 7] {
                            try Task.checkCancellation()
                            guard allowed() else { throw ReadFailure.denied }
                            sent = transmit(link, host, port, packet) || sent
                        }
                    }
                }
            }
        }
        return sent
    }
}
