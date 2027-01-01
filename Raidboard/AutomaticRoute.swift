// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation

/// One instance per saved profile and network generation. This surface can
/// only read a dashboard. A pending action must never migrate between routes.
actor AutomaticRoute {
    struct Selection: Sendable {
        let target: ReadingTarget
        let snapshot: ServerReader.Snapshot
        let watch: ServerPathWatch
    }

    private let profile: SavedServer
    private let store: any ProfileStorage
    private let probe: ServerAccess.Probe
    private let source: @Sendable (ServerEndpoint) -> ServerPathWatch.Source
    private var preferAlternate = false
    private var running = false
    private var closed = false
    private var active: ServerPathWatch?
    private var pending: ServerPathWatch?

    init(_ profile: SavedServer, store: any ProfileStorage, probe: @escaping ServerAccess.Probe,
         source: @escaping @Sendable (ServerEndpoint) -> ServerPathWatch.Source = ServerPathWatch.device) {
        self.profile = profile
        self.store = store
        self.probe = probe
        self.source = source
    }

    func close() {
        closed = true
        pending?.stop()
        active?.stop()
    }

    private func check() async throws {
        try Task.checkCancellation()
        guard try await store.profiles().contains(profile), !closed else { throw ProfileIssue.changed }
        try Task.checkCancellation()
    }

    static func fallback(after reason: ReadFailure, from target: ReadingTarget) -> ReadingTarget? {
        guard [.resolution, .unavailable, .connectionLost].contains(reason),
              target.server.alternate != nil else { return nil }
        return try? ReadingTarget(target.server, alternate: !target.alternate)
    }

    func read() async throws -> Selection {
        guard !running else { throw ReadFailure.unavailable }
        running = true
        defer { running = false }
        try await check()
        if active?.valid != true { preferAlternate = false }
        let first = preferAlternate
        let preferred = try ReadingTarget(profile, alternate: first)
        do {
            return try await read(preferred)
        } catch let error as ReadFailure {
            // Only transient reachability errors can switch the read. Keep pin,
            // identity, keychain, permission and protocol errors visible.
            guard let next = Self.fallback(after: error, from: preferred) else { throw error }
            try await check()
            return try await read(next)
        }
    }

    private func read(_ target: ReadingTarget) async throws -> Selection {
        let endpoint = target.endpoint
        let watch = ServerPathWatch(source: source(endpoint), onLoss: {})
        pending = watch
        defer {
            pending = nil
            if watch !== active { watch.stop() }
        }
        try await watch.wait(for: .seconds(3))
        // A path loss during a probe or transfer invalidates this generation.
        // Never reinterpret it as permission to continue on another network.
        do {
            return try await snapshot(target, watch: watch)
        } catch {
            try Task.checkCancellation()
            guard !closed, watch.valid else { throw ProfileIssue.changed }
            throw error
        }
    }

    private func snapshot(_ target: ReadingTarget, watch: ServerPathWatch) async throws -> Selection {
        let endpoint = target.endpoint
        let server = try await profile.verifiedChannel(for: endpoint, alternate: target.alternate,
                                                       watch: watch, probe: probe)
        try await check()
        try watch.requireCurrent()
        let key = target.alternate ? try await store.alternateSecret(for: profile) : try await store.secret(for: profile)
        let reader = try ServerReader(endpoint: endpoint, key: key, expected: profile.identity) { request in
            try Task.checkCancellation()
            try watch.requireCurrent()
            guard server.certificate.expiry > Date() else { throw ReadFailure.tlsDate }
            return try await server.transfer(request)
        }
        let snapshot = try await reader.snapshot()
        try await check()
        try watch.requireCurrent()
        active?.stop()
        preferAlternate = target.alternate
        active = watch
        return Selection(target: target, snapshot: snapshot, watch: watch)
    }
}
