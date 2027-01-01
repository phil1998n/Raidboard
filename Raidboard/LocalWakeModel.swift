// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import Network
import Observation

extension WakeSender {
    static func sendLocal(_ plan: WakePlan, lease: ToolLease) async throws -> Bool {
        let monitor = NWPathMonitor()
        let paths = AsyncStream<NWPath>.makeStream(bufferingPolicy: .bufferingNewest(1))
        monitor.pathUpdateHandler = { path in
            paths.continuation.yield(path)
            paths.continuation.finish()
        }
        monitor.start(queue: DispatchQueue(label: "Raidboard.Wake"))
        defer { monitor.cancel() }
        var events = paths.stream.makeAsyncIterator()
        guard let path = await events.next(), path.status == .satisfied,
              path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet) else { return false }
        let sender = WakeSender.local(on: path)
        return try await sender.wake(plan) { lease.valid && !ToolEnvironment.viewOnly }
    }
}

extension DeviceKeychain {
    func saveWake(_ plan: WakePlan, for server: SavedServer, lease: ToolLease) throws {
        guard try profiles().contains(server), lease.valid, !Task.isCancelled else { throw ProfileIssue.changed }
        let key = SecretKey(profile: server.id, kind: .wake)
        if plan.addresses.isEmpty { try remove(key) }
        else { try put(Data(plan.addresses.map(\.formatted).joined(separator: ",").utf8), for: key) }
    }
}

@MainActor @Observable
final class LocalWakeModel: WakeModel {
    typealias Send = @Sendable (WakePlan, ToolLease) async throws -> Bool
    private(set) var state = WakeStage.unavailable
    @ObservationIgnored private var plan: WakePlan?
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var lease = ToolLease()
    private let environment: ToolEnvironment
    private let send: Send
    private let timeout: Duration

    init(_ environment: ToolEnvironment, timeout: Duration = .seconds(180), send: @escaping Send = WakeSender.sendLocal) {
        self.environment = environment
        self.timeout = timeout
        self.send = send
    }

    /// May load only a local record here, never a network request on creation.
    func restore() {
        loading?.cancel()
        loading = Task { [weak self, environment] in
            let key = SecretKey(profile: environment.target.server.id, kind: .wake)
            guard let raw = try? await environment.vault.get(key),
                  let plan = try? WakePlan(manual: String(decoding: raw, as: UTF8.self)),
                  !Task.isCancelled, !plan.addresses.isEmpty else { return }
            self?.plan = plan
            self?.state = .ready
        }
    }

    func connected(_ discover: @escaping @Sendable () async throws -> WakePlan) {
        stop()
        loading = Task { [weak self, environment, lease] in
            guard let plan = try? await discover(), !Task.isCancelled, lease.valid else { return }
            do { try await environment.vault.saveWake(plan, for: environment.target.server, lease: lease) }
            catch { return }
            guard lease.valid, !Task.isCancelled else { return }
            self?.plan = plan
            self?.state = plan.addresses.isEmpty ? .unavailable : .ready
        }
    }

    func wake() {
        guard let plan, !ToolEnvironment.viewOnly, state == .ready || state == .noAnswer || state == .noHomeNetwork else { return }
        state = .sending
        sending = Task { [weak self, environment, lease, send, timeout] in
            do {
                guard try await environment.vault.profiles().contains(environment.target.server),
                      lease.valid, !ToolEnvironment.viewOnly else { throw ProfileIssue.changed }
                let sent = try await send(plan, lease)
                guard lease.valid, !Task.isCancelled else { return }
                guard sent else { self?.state = .noHomeNetwork; return }
                self?.state = .waiting
                try await Task.sleep(for: timeout)
                if lease.valid { self?.state = .noAnswer }
            } catch { if lease.valid, !Task.isCancelled { self?.state = .noHomeNetwork } }
        }
    }

    func stop() {
        lease.end()
        loading?.cancel()
        sending?.cancel()
        lease = ToolLease()
        state = plan?.addresses.isEmpty == false ? .ready : .unavailable
    }

    func end() { stop(); plan = nil; state = .unavailable }
}
