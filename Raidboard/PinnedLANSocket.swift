// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Network
import Security
import os

/// One literal IP, one fresh TLS handshake and one serial HTTP/1.1 stream.
/// No redirects, name lookup, early data, resumption or automatic retry.
final class PinnedLANSocket: LANExchange, @unchecked Sendable {
    private let target: LANAddress
    private let expected: ServerCertificate?
    private let legacyPin: LocalPin?
    private let worker = DispatchQueue(label: "Raidboard.PinnedRead", qos: .utility)
    private let callbacks = DispatchQueue(label: "Raidboard.PinnedTLS", qos: .utility)
    private let connection: NWConnection
    private let closed = OSAllocatedUnfairLock(initialState: false)
    private let progress = OSAllocatedUnfairLock(initialState: ConnectionProgress())
    private let authentication = OSAllocatedUnfairLock(initialState: Result<ServerCertificate, ReadFailure>?.none)
    // Access only on worker. Network callbacks never wait for the worker.
    private var local: NWEndpoint?
    private var stage = ConnectionDiagnostic.Stage.connect
    private var deadline = DispatchTime.now()

    convenience init(_ pin: LocalPin) { self.init(target: pin.target, legacyPin: pin) }

    var certificate: ServerCertificate? { authentication.withLock { try? $0?.get() } }

    init(target: LANAddress, expected: ServerCertificate? = nil, legacyPin: LocalPin? = nil) {
        self.target = target
        self.expected = expected
        self.legacyPin = legacyPin
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_peer_authentication_required(options, true)
        sec_protocol_options_set_tls_tickets_enabled(options, false)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_verify_block(options, { [authentication] _, peer, complete in
            let trust = sec_trust_copy_ref(peer).takeRetainedValue()
            let result: Result<ServerCertificate, ReadFailure>
            do {
                result = .success(try HomeTransport.inspect(trust, target: target, expected: expected,
                                                            originalPin: legacyPin))
            } catch { result = .failure(error as? ReadFailure ?? .tls) }
            let accepted = authentication.withLock { state in
                guard state == nil else { state = .failure(.tls); return false }
                state = result
                if case .success = result { return true }
                return false
            }
            complete(accepted)
        }, callbacks)
        let parameters = NWParameters(tls: target.pinned ? tls : nil, tcp: NWProtocolTCP.Options())
        parameters.preferNoProxies = true
        let peer: NWEndpoint.Host
        if let v6 = IPv6Address(target.ip) { peer = .ipv6(v6) }
        else { peer = .ipv4(IPv4Address(target.ip)!) }
        connection = NWConnection(host: peer,
                                  port: NWEndpoint.Port(rawValue: target.port)!, using: parameters)
    }

    deinit { connection.cancel() }

    func close() {
        closed.withLock { $0 = true }
        connection.forceCancel()
    }

    func post(_ request: URLRequest, watch: ServerPathWatch) async throws -> ServerReply {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                worker.async {
                    do { continuation.resume(returning: try self.exchange(request, watch)) }
                    catch {
                        let failure = self.diagnose(error, watch)
                        self.close()
                        continuation.resume(throwing: failure)
                    }
                }
            }
        } onCancel: { self.close() }
    }

    private func diagnose(_ error: Error, _ watch: ServerPathWatch) -> Error {
        guard target.pinned, legacyPin == nil, !Task.isCancelled,
              let reason = error as? ReadFailure else { return error }
        if !watch.valid { return ConnectionDiagnostic(local == nil ? .pathCheck : .pathRead, reason) }
        if case .failure(let trustFailure) = authentication.withLock({ $0 }) {
            return ConnectionDiagnostic(.trust, trustFailure)
        }
        if connection.currentPath?.unsatisfiedReason == .localNetworkDenied {
            return ConnectionDiagnostic(.permission, reason)
        }
        let expired = DispatchTime.now() >= deadline
        if expired || progress.withLock({ $0.terminal != nil }) {
            return progress.withLock { $0.failure(at: stage, timedOut: expired) }
        }
        return ConnectionDiagnostic(stage, reason)
    }

    private func check(_ watch: ServerPathWatch) throws {
        try watch.requireCurrent()
        if case .failure(let reason) = authentication.withLock({ $0 }) { throw reason }
        guard !closed.withLock({ $0 }), progress.withLock({ $0.terminal == nil }), DispatchTime.now() < deadline else { throw ReadFailure.connectionLost }
    }

    private func wait(_ signal: DispatchSemaphore, _ watch: ServerPathWatch) throws {
        while signal.wait(timeout: .now() + .milliseconds(100)) != .success { try check(watch) }
        try check(watch)
    }

    private func start(_ watch: ServerPathWatch) throws {
        let signal = DispatchSemaphore(value: 0)
        connection.stateUpdateHandler = { [progress] state in
            progress.withLock { $0.record(state) }
            switch state {
            case .ready, .failed, .cancelled: signal.signal()
            default: break
            }
        }
        connection.start(queue: callbacks)
        try wait(signal, watch)
        guard case .ready = connection.state, let endpoint = connection.currentPath?.localEndpoint else {
            throw ReadFailure.connectionLost
        }
        local = endpoint
    }

    private func requirePeer(_ watch: ServerPathWatch) throws {
        try check(watch)
        if target.pinned {
            guard let certificate, certificate.expiry > Date() else { throw ReadFailure.tls }
        }
        guard case .ready = connection.state, let path = connection.currentPath, path.status == .satisfied,
              path.localEndpoint == local else { throw ReadFailure.identity }
        try Self.verify(path: path, target: target)
    }

    static func verify(path: NWPath, target: LANAddress) throws {
        guard path.status == .satisfied,
              case .hostPort(let remote, let port) = path.remoteEndpoint,
              case .hostPort(let source, _) = path.localEndpoint else {
            throw ReadFailure.identity
        }
        let name: String
        switch (remote, source) {
        case (.ipv4(let remote), .ipv4(let source)) where remote.rawValue == IPv4Address(target.ip)?.rawValue:
            name = try LANSocket.interface(source.rawValue.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) })
        case (.ipv6(let remote), .ipv6(let source)) where remote.rawValue == IPv6Address(target.ip)?.rawValue:
            name = try Self.interface6(source.rawValue)
        default: throw ReadFailure.identity
        }
        guard target.permits(peer: target.ip, port: port.rawValue, interface: name) else { throw ReadFailure.identity }
    }

    private static func interface6(_ source: Data) throws -> String {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let head = list else { throw ReadFailure.connectionLost }
        defer { freeifaddrs(head) }
        var names = Set<String>()
        var node = list
        while let entry = node?.pointee {
            node = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == AF_INET6,
                  address.pointee.sa_len >= MemoryLayout<sockaddr_in6>.size else { continue }
            let bytes = address.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
            if withUnsafeBytes(of: bytes, { Data($0) }) == source { names.insert(String(cString: entry.ifa_name)) }
        }
        guard names.count == 1, let name = names.first else { throw ReadFailure.identity }
        return name
    }

    private func exchange(_ request: URLRequest, _ watch: ServerPathWatch) throws -> ServerReply {
        deadline = .now() + .seconds(10)
        try check(watch)
        let probe = local == nil
        stage = probe ? .connect : .request
        // An anonymous discovery socket can only send a single keyless query.
        if target.pinned && !probe && expected == nil && legacyPin == nil { throw ReadFailure.denied }
        let packet = try LANSocket.packet(for: target, request: request, probe: probe)
        if probe { try start(watch) }
        try requirePeer(watch)
        stage = .request
        let sent = DispatchSemaphore(value: 0)
        let success = OSAllocatedUnfairLock(initialState: false)
        let queued = try watch.whileCurrent { [closed, connection] in
            closed.withLock { stopped in
                guard !stopped else { return 0 }
                connection.send(content: packet, completion: .contentProcessed { error in
                    success.withLock { $0 = error == nil }
                    sent.signal()
                })
                return 1
            }
        }
        guard queued == 1 else { throw ReadFailure.connectionLost }
        try wait(sent, watch)
        guard success.withLock({ $0 }) else { throw ReadFailure.connectionLost }
        stage = .response
        let response = try LANResponse.read(limit: probe ? ServerProbe.limit : 1_048_576) {
            try requirePeer(watch)
            stage = .receive
            let received = DispatchSemaphore(value: 0)
            let data = OSAllocatedUnfairLock(initialState: Data?.none)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { bytes, _, _, error in
                if error == nil { data.withLock { $0 = bytes } }
                received.signal()
            }
            try wait(received, watch)
            guard let bytes = data.withLock({ $0 }) else { throw ReadFailure.connectionLost }
            stage = .response
            return bytes
        }
        try requirePeer(watch)
        return ServerReply(url: target.endpoint.url, status: response.status, mime: response.mime, data: response.data)
    }
}
