// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

struct ReadingTarget: Identifiable, Equatable, Sendable {
    var id: String { server.revision.uuidString + (alternate ? ".second" : ".first") }
    let server: SavedServer
    let alternate: Bool
    let endpoint: ServerEndpoint

    init(_ server: SavedServer, alternate: Bool = false) throws {
        self.server = server
        self.alternate = alternate
        endpoint = try server.target(alternate: alternate)
    }

    var origin: String { String(endpoint.url.absoluteString.dropLast("/graphql".count)) }
}

/// Deliberately excludes all server-provided strings, identifiers, notices,
/// logs, permission grants and credentials. It cannot drive a live dashboard.
struct LastRead: Codable, Equatable, Sendable {
    struct Count: Codable, Equatable, Sendable {
        let total, running: Int
        init(_ services: [Overview.Service]) {
            total = services.count
            running = services.filter(\.running).count
        }
        var valid: Bool { total >= 0 && running >= 0 && running <= total }
    }

    let schema: Int
    let id, profileID, revision: UUID
    let alternate: Bool
    let earliest, captured: Date
    let capacity, used, free: Int64?
    let cpu, temperature: Double?
    let memoryTotal, memoryAvailable: Int64?
    let battery, interfaces, shares: Int?
    let containers, machines: Count?

    init?(_ snapshot: ServerReader.Snapshot, for target: ReadingTarget, captured: Date,
          earliest: Date? = nil, retrying: Set<ServerQuery> = [], previous: LastRead? = nil) {
        guard previous?.valid(for: target, now: captured) != false else { return nil }
        guard target.server.identity == snapshot.identity, target.endpoint == snapshot.endpoint else { return nil }
        schema = 1
        id = UUID()
        profileID = target.server.id
        revision = target.server.revision
        alternate = target.alternate
        self.captured = captured
        // A new successful reading cannot advance the age of an older
        // fallback. The numeric summary conservatively shows the oldest time.
        self.earliest = min(earliest ?? captured, retrying.isEmpty ? captured : previous?.earliest ?? captured)
        let value = snapshot.value
        let oldArray = retrying.contains(.array)
        let oldSystem = retrying.contains(.system)
        capacity = oldArray ? previous?.capacity : value.capacity
        used = oldArray ? previous?.used : value.used
        free = oldArray ? previous?.free : value.free
        cpu = oldSystem ? previous?.cpu : value.cpu
        temperature = retrying.contains(.temperatures) ? previous?.temperature : value.cpuCelsius
        memoryTotal = oldSystem ? previous?.memoryTotal : value.memoryTotal
        memoryAvailable = oldSystem ? previous?.memoryAvailable : value.memoryAvailable
        battery = retrying.contains(.ups) ? previous?.battery : value.battery
        interfaces = value.canReadNetwork
            ? (retrying.contains(.network) ? previous?.interfaces : value.interfaces?.items?.count) : nil
        shares = retrying.contains(.shares) ? previous?.shares : value.shares.items?.count
        let oldDocker = retrying.contains(.containers) || retrying.contains(.containersBasic)
        containers = value.canReadContainers && oldDocker ? previous?.containers :
            (value.canReadContainers && value.dockerAvailable ? Count(value.containers) : nil)
        machines = value.canReadVMs && retrying.contains(.vms) ? previous?.machines :
            (value.canReadVMs && value.vmsAvailable ? Count(value.machines) : nil)
    }

    func sameReadings(as other: Self) -> Bool {
        capacity == other.capacity && used == other.used && free == other.free &&
        cpu == other.cpu && temperature == other.temperature &&
        memoryTotal == other.memoryTotal && memoryAvailable == other.memoryAvailable &&
        battery == other.battery && interfaces == other.interfaces && shares == other.shares &&
        containers == other.containers && machines == other.machines
    }

    func valid(for target: ReadingTarget, now: Date) -> Bool {
        guard schema == 1, profileID == target.server.id, revision == target.server.revision,
              alternate == target.alternate, earliest >= Date(timeIntervalSince1970: 0),
              earliest <= captured, captured <= now,
              capacity == StorageReading.positive(capacity),
              used == StorageReading.valid(used, for: capacity),
              free == StorageReading.valid(free, for: capacity),
              (memoryTotal == nil) == (memoryAvailable == nil),
              containers?.valid != false, machines?.valid != false else { return false }
        if let memoryTotal, let memoryAvailable {
            guard memoryTotal > 0, memoryAvailable >= 0, memoryAvailable <= memoryTotal else { return false }
        }
        if let cpu, !(0...100).contains(cpu) { return false }
        if let temperature, !(temperature > 0 && temperature < 120) { return false }
        if let battery, !(0...100).contains(battery) { return false }
        if let interfaces, !(0...256).contains(interfaces) { return false }
        if let shares, shares < 0 { return false }
        return true
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }

    static func decode(_ data: Data, for target: ReadingTarget, now: Date) -> Self? {
        guard data.count <= 2048, let record = try? JSONDecoder().decode(Self.self, from: data),
              record.valid(for: target, now: now), (try? record.encoded()) == data else { return nil }
        return record
    }
}

protocol ReadingArchive: Sendable {
    func lastRead(_ target: ReadingTarget, now: Date) async throws -> LastRead?
    func keep(_ record: LastRead, for target: ReadingTarget, valid: @Sendable () -> Bool) async throws
    func removeLastRead(_ target: ReadingTarget, matching item: LastRead?) async throws
}

@Observable @MainActor
final class ReadingPreview {
    let target: ReadingTarget
    private(set) var record: LastRead?
    private(set) var issue: ProfileIssue?
    private(set) var loading = false
    private var closed = false

    init(_ target: ReadingTarget) { self.target = target }

    func load(_ archive: any ReadingArchive) async {
        guard !closed, !loading else { return }
        loading = true
        record = nil
        issue = nil
        defer { loading = false }
        do {
            let item = try await archive.lastRead(target, now: Date())
            guard !closed, !Task.isCancelled else { return }
            if let item, item.valid(for: target, now: Date()) { record = item }
        } catch {
            if !closed, !Task.isCancelled { issue = .from(error) }
        }
    }

    func remove(_ item: LastRead, from archive: any ReadingArchive) async {
        guard !closed, !loading, record == item else { return }
        loading = true
        record = nil
        defer { loading = false }
        do { try await archive.removeLastRead(target, matching: item) }
        catch {
            if !closed, !Task.isCancelled { issue = .from(error) }
        }
    }

    func close() {
        closed = true
        record = nil
        issue = nil
        loading = false
    }
}
