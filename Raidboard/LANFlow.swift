// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Observation

protocol LANExchange: Sendable {
    func post(_ request: URLRequest, watch: ServerPathWatch) async throws -> ServerReply
    func close()
}

/// The existing single-use HTTP path stays on the checked stream. A local
/// session requires new consent and a fresh anonymous probe for each read.
/// No saved profiles, login callbacks, Keychain or automatic refresh.
@Observable @MainActor
final class LANFlow {
    struct Consent: Identifiable, Equatable {
        enum Mode { case once, start, refresh }
        let mode: Mode
        fileprivate let session: UUID
        let id = UUID()
    }
    let address: LANAddress
    private let open: @Sendable (LocalPin?) throws -> any LANExchange
    @ObservationIgnored private var pin: LocalPin?
    @ObservationIgnored private var retained: (secret: Data, identity: ServerReader.ServerIdentity)?
    var fingerprint = "" {
        didSet { if session != nil && fingerprint != oldValue { reset() } }
    }
    var canCheck: Bool { !address.pinned || (try? LocalPin(address, fingerprint)) != nil }
    var canRefresh: Bool { !busy && value != nil && retained != nil && watch?.valid == true }
    var refreshID: UUID? { canRefresh ? session : nil }
    private let observe: ServerPathWatch.Source
    private var session: UUID?
    private var watch: ServerPathWatch?
    private var channel: (any LANExchange)?
    @ObservationIgnored private var task: Task<Void, Never>?
    private(set) var reading = false
    private(set) var busy = false
    private(set) var ready = false
    private(set) var consent: Consent?
    private(set) var failure: ReadFailure?
    private(set) var navigation = ServerNavigation()
    var value: Overview? { navigation.value }
    private(set) var readAt: Date?
    var key = "" {
        didSet { if key != oldValue { consent = nil } }
    }
    var canRead: Bool {
        ready && !busy && (1...8192).contains(key.utf8.count) && key.utf8.allSatisfy { (33...126).contains($0) }
    }

    init(_ address: LANAddress, observe: @escaping ServerPathWatch.Source = ServerPathWatch.immediate,
         open: @escaping @Sendable (LANAddress) -> any LANExchange) {
        self.address = address
        self.observe = observe
        self.open = { pin in
            guard !address.pinned, pin == nil else { throw ReadFailure.tls }
            return open(address)
        }
    }

    init(_ address: LANAddress, observe: @escaping ServerPathWatch.Source = ServerPathWatch.immediate,
         openPinned: @escaping @Sendable (LocalPin) -> any LANExchange) {
        self.address = address
        self.observe = observe
        self.open = { pin in
            guard let pin, pin.target == address else { throw ReadFailure.tls }
            return openPinned(pin)
        }
    }

    func reset() {
        session = nil
        retained = nil
        pin = nil
        fingerprint = ""
        task?.cancel()
        task = nil
        watch?.stop()
        watch = nil
        channel?.close()
        channel = nil
        key = ""
        consent = nil
        ready = false
        busy = false
        reading = false
        navigation.clear()
        navigation = ServerNavigation()
        readAt = nil
        failure = nil
    }

    private func fail(_ id: UUID, _ error: Error) {
        guard session == id else { return }
        reset()
        if !(error is CancellationError) { failure = error as? ReadFailure ?? .connectionLost }
    }

    @discardableResult
    func check() -> Task<Void, Never>? {
        guard !busy, !ready, value == nil, canCheck else { return nil }
        let entered = fingerprint
        let expected = try? LocalPin(address, entered)
        reset()
        fingerprint = entered
        pin = expected
        let id = UUID()
        session = id
        busy = true
        let monitor = ServerPathWatch(source: observe) { [weak self] in
            Task { @MainActor [weak self] in self?.fail(id, ReadFailure.connectionLost) }
        }
        watch = monitor
        let link: any LANExchange
        do { link = try open(pin) }
        catch { fail(id, error); return nil }
        channel = link
        let target = address.endpoint
        task = Task {
            do {
                try await monitor.wait(for: .seconds(5))
                try await Self.probe(target, link, monitor)
                guard session == id else { return }
                busy = false
                ready = true
                task = nil
            } catch { fail(id, error) }
        }
        return task
    }

    private nonisolated static func probe(_ target: ServerEndpoint, _ link: any LANExchange,
                                          _ monitor: ServerPathWatch) async throws {
        let response = try await withReadDeadline(.seconds(12)) {
            try monitor.requireCurrent()
            return try await link.post(ServerProbe.request(target), watch: monitor)
        }
        try Task.checkCancellation()
        try monitor.requireCurrent()
        try ServerProbe.validate(response, for: target)
    }

    @discardableResult
    func requestConsent(keep: Bool = false) -> Consent? {
        guard let session, canRead, watch?.valid == true, consent == nil,
              keep || !address.pinned else { return nil }
        let prompt = Consent(mode: keep ? .start : .once, session: session)
        consent = prompt
        return prompt
    }

    @discardableResult
    func requestRefresh() -> Consent? {
        guard let session = refreshID, consent == nil else { return nil }
        let prompt = Consent(mode: .refresh, session: session)
        consent = prompt
        return prompt
    }

    func decline(_ prompt: Consent) {
        if prompt == consent { consent = nil }
    }

    @discardableResult
    func read(_ prompt: Consent) -> Task<Void, Never>? {
        guard let id = session, id == prompt.session, consent == prompt,
              let monitor = watch, monitor.valid else { return nil }
        let secret: Data
        let expected: ServerReader.ServerIdentity?
        if prompt.mode == .refresh {
            guard canRefresh, let retained else { return nil }
            secret = retained.secret
            expected = retained.identity
        } else {
            guard canRead else { return nil }
            secret = Data(key.utf8)
            expected = nil
        }
        consent = nil
        let link: any LANExchange
        if prompt.mode == .once {
            guard !address.pinned, let channel else { return nil }
            link = channel
        } else {
            // A server's idle timeout may expire while the user enters the key.
            // Start a reviewed read on a new stream. Never retry a failed send.
            channel?.close()
            do { link = try open(pin) }
            catch { fail(id, error); return nil }
            channel = link
        }
        key = ""
        ready = false
        reading = true
        busy = true
        task = Task {
            do {
                try Task.checkCancellation()
                try monitor.requireCurrent()
                if prompt.mode != .once { try await Self.probe(address.endpoint, link, monitor) }
                try Task.checkCancellation()
                try monitor.requireCurrent()
                guard session == id else { return }
                let reader = try ServerReader(endpoint: address.endpoint, key: secret, expected: expected) { request in
                    try Task.checkCancellation()
                    try monitor.requireCurrent()
                    do {
                        let reply = try await withTaskCancellationHandler {
                            try await link.post(request, watch: monitor)
                        } onCancel: {
                            monitor.stop()
                            link.close()
                        }
                        try Task.checkCancellation()
                        try monitor.requireCurrent()
                        return reply
                    } catch {
                        // A broken stream is fatal even for optional sections.
                        // A per-query deadline must not leave a usable session.
                        monitor.stop()
                        link.close()
                        if error is CancellationError { throw error }
                        switch error as? ReadFailure {
                        case .identity, .denied: throw error
                        default: throw ReadFailure.connectionLost
                        }
                    }
                }
                let snapshot = try await reader.snapshot()
                try Task.checkCancellation()
                try monitor.requireCurrent()
                guard session == id else { return }
                link.close()
                channel = nil
                if prompt.mode != .once { retained = (secret, snapshot.identity) }
                navigation.publish(snapshot.value)
                readAt = snapshot.captured
                reading = false
                busy = false
                task = nil
            } catch { fail(id, error) }
        }
        return task
    }

    #if DEBUG && targetEnvironment(simulator)
    func simulateLoss() { watch?.signal() }
    #endif
}
