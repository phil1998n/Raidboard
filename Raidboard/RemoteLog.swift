// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

/// The log of one container, live and searchable. What has arrived stays
/// readable when the connection ends.
@MainActor @Observable
final class RemoteLog: RootConnection, LogModel {
    private(set) var entries: [LogEntry] = []
    private(set) var ended = false
    private(set) var saving: Int64?
    private let name: String
    private let full: SSHDestination?
    @ObservationIgnored private var reader: Task<Void, Never>?
    @ObservationIgnored private var folder: URL?

    init(_ environment: ToolEnvironment, id: String, name: String) {
        self.name = name
        let id = SSHDestination.container(id)
        full = id.map { .fullLog(id: $0, name: name) }
        super.init(environment, id.map { .logs(id: $0, name: name) })
    }

    override func opened(_ channel: any ToolChannel, lease: ToolLease) {
        ended = false
        let buffer = LogBuffer()
        reader = Task { [weak self] in
            var shownAt = ContinuousClock.now - .seconds(1), changed = false
            do {
                while lease.valid, !ToolEnvironment.viewOnly {
                    guard let data = try await channel.read() else { break }
                    if !data.isEmpty { await buffer.add(data); changed = true }
                    if changed, ContinuousClock.now - shownAt >= .milliseconds(250) {
                        let lines = await buffer.snapshot()
                        guard lease.valid else { return }
                        self?.entries = lines
                        changed = false
                        shownAt = .now
                    }
                    if data.isEmpty { try await Task.sleep(for: .milliseconds(40)) }
                }
            } catch {}
            await buffer.finish()
            let lines = await buffer.snapshot()
            guard lease.valid, let self else { return }
            if ToolEnvironment.viewOnly { self.close(); self.stage = .failed(.viewOnly); return }
            self.entries = lines
            self.ended = true
        }
    }

    override func cleanUp() {
        reader?.cancel()
        reader = nil
        entries = []
        ended = false
        saving = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }

    /// Reads everything Docker still has over the open connection. Without it
    /// the file holds the lines on screen.
    func save() async -> SavedLog? {
        guard saving == nil, stage == .open, let channel, let full else { return nil }
        saving = 0
        let lease = lease
        defer { if lease.valid { saving = nil } }
        let manager = FileManager.default
        if let folder { try? manager.removeItem(at: folder) }
        let place = manager.temporaryDirectory.appending(path: "log-" + UUID().uuidString)
        folder = place
        let day = Date().formatted(.iso8601.year().month().day())
        let file = place.appending(path: "\(name)-\(day).log")
        do {
            try manager.createDirectory(at: place, withIntermediateDirectories: true,
                                        attributes: [.protectionKey: FileProtectionType.complete])
            try await channel.export(full, to: file) { [weak self] bytes in
                Task { @MainActor in if lease.valid, self?.saving != nil { self?.saving = bytes } }
            }
            guard lease.valid else { try? manager.removeItem(at: place); return nil }
            return SavedLog(file: file, complete: true)
        } catch {
            guard lease.valid, !Task.isCancelled else { try? manager.removeItem(at: place); return nil }
            let text = entries.map { ($0.at.map { $0.ISO8601Format() + " " } ?? "") + $0.text + "\n" }.joined()
            guard (try? Data(text.utf8).write(to: file, options: .completeFileProtection)) != nil else { return nil }
            return SavedLog(file: file, complete: false)
        }
    }
}

/// CPU and RAM of all running containers, for a server whose API is silent.
/// Stays connected after its page has closed, until the app is left.
@MainActor @Observable
final class RemoteUsage: RootConnection, UsageModel {
    private struct Sample { let stats: DockerStats; let received: ContinuousClock.Instant }
    private var samples: [String: Sample] = [:]
    @ObservationIgnored private var reader: Task<Void, Never>?

    init(_ environment: ToolEnvironment) { super.init(environment, .usage) }

    func reading(for item: Overview.Service) -> DockerStats? {
        guard let sample = samples[DockerStats.short(item.id)], sample.received.duration(to: .now) < .seconds(30),
              sample.stats.target(in: [item]) == item.id else { return nil }
        return sample.stats
    }

    override func opened(_ channel: any ToolChannel, lease: ToolLease) {
        reader = Task { [weak self] in
            var open = Data()
            do {
                while lease.valid, !ToolEnvironment.viewOnly, let data = try await channel.read() {
                    open += data
                    guard lease.valid, let self, open.count < 65_536 else { break }
                    while let end = open.firstIndex(of: 10) {
                        if let stats = DockerStats(line: String(decoding: open[open.startIndex..<end], as: UTF8.self)) {
                            self.samples[DockerStats.short(stats.id)] = Sample(stats: stats, received: .now)
                        }
                        open = Data(open[open.index(after: end)...])
                    }
                    if data.isEmpty { try await Task.sleep(for: .milliseconds(250)) }
                }
            } catch {}
            if lease.valid { self?.close() }
        }
    }

    override func cleanUp() {
        reader?.cancel()
        reader = nil
        samples = [:]
    }
}
