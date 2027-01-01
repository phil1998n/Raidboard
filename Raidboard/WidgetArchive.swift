// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import WidgetKit

/// Include this file in the widget extension. It deliberately has no app
/// model, network, Keychain, server address or textual measurements.
struct RaidWidgetValue: Codable, Equatable, Sendable {
    let source: UUID
    let measured: Date
    let cpu: Int?
    let freeBytes: Int64?
    let runningContainers: Int?
    let runningMachines: Int?

    var expires: Date { measured.addingTimeInterval(15 * 60) }

    func valid(_ source: UUID, at now: Date) -> Bool {
        guard self.source == source, measured <= now, expires > now,
              cpu.map({ (0...100).contains($0) }) != false,
              freeBytes.map({ $0 >= 0 }) != false,
              runningContainers.map({ $0 >= 0 }) != false,
              runningMachines.map({ $0 >= 0 }) != false else { return false }
        return true
    }
}

struct RaidWidgetEntry: TimelineEntry, Sendable {
    let date: Date
    let value: RaidWidgetValue?
}

actor WidgetArchive {
    private let file: URL
    init(directory: URL) { file = directory.appendingPathComponent("raidboard-widget-v1.json") }

    static func shared(group: String) -> WidgetArchive? {
        guard group.hasPrefix("group."), let directory = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: group) else { return nil }
        return WidgetArchive(directory: directory)
    }

    struct Lease: Codable, Equatable, Sendable {
        let revision: UUID
        fileprivate let generation: UUID
    }
    private struct Record: Codable {
        let lease: Lease
        let value: RaidWidgetValue?
    }

    // Only the app writes. Serialize even multiple app-side instances.
    // The extension reads the atomic file and needs an explicit lease.
    private static let writer = NSLock()

    /// Only call from the ordered selection/lock handler, never from a
    /// completion. Even selecting the same revision creates a new generation.
    @discardableResult
    func select(_ revision: UUID?) throws -> Lease? {
        try Self.writer.withLock {
            guard let revision else {
                do { try FileManager.default.removeItem(at: file) }
                catch CocoaError.fileNoSuchFile { }
                return nil
            }
            let lease = Lease(revision: revision, generation: UUID())
            try store(Record(lease: lease, value: nil))
            return lease
        }
    }

    @discardableResult
    func publish(_ value: RaidWidgetValue?, for lease: Lease, now: Date = Date()) throws -> Bool {
        try Self.writer.withLock {
            guard let record = load(), record.lease == lease else { return false }
            if let value {
                guard value.valid(lease.revision, at: now), record.value.map({ $0.measured <= value.measured }) != false
                else { return false }
            }
            try store(Record(lease: lease, value: value))
            return true
        }
    }

    private func encoded(_ record: Record) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(record)
    }

    private func store(_ record: Record) throws {
        try encoded(record).write(to: file, options: [.atomic, .completeFileProtection])
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        var url = file
        try url.setResourceValues(attributes)
    }

    private func load() -> Record? {
        guard let stream = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? stream.close() }
        guard let bytes = try? stream.read(upToCount: 1025), bytes.count <= 1024,
              let record = try? JSONDecoder().decode(Record.self, from: bytes),
              (try? encoded(record)) == bytes else { return nil }
        return record
    }

    func entries(for lease: Lease?, now: Date = Date()) -> [RaidWidgetEntry] {
        let empty = RaidWidgetEntry(date: now, value: nil)
        guard let lease, let record = load(), record.lease == lease,
              let value = record.value, value.valid(lease.revision, at: now) else { return [empty] }
        return [.init(date: now, value: value), .init(date: value.expires, value: nil)]
    }

    func timeline(for lease: Lease?, now: Date = Date()) -> Timeline<RaidWidgetEntry> {
        Timeline(entries: entries(for: lease, now: now), policy: .never)
    }
}
