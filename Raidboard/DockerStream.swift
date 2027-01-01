// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Network
import Security
import os

/// This connection only subscribes to Docker measurements. No credentials in
/// the URL, HTTP upgrade or log. The key is sent only after the pinned handshake.
final class DockerStream: Sendable {
    private let connection: NWConnection
    private let certificate: ServerCertificate
    private let watch: ServerPathWatch
    private let verified = OSAllocatedUnfairLock(initialState: false)
    private let queue = DispatchQueue(label: "Raidboard.DockerStats", qos: .utility)
    private static let transport = "graphql-transport-ws"

    init(certificate: ServerCertificate, watch: ServerPathWatch) throws {
        self.certificate = certificate
        self.watch = watch
        let endpoint = certificate.endpoint
        guard endpoint.url.scheme == "https",
              var address = URLComponents(url: endpoint.url, resolvingAgainstBaseURL: false) else {
            throw ReadFailure.invalid
        }
        address.scheme = "wss"
        guard let url = address.url else { throw ReadFailure.invalid }
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_peer_authentication_required(options, true)
        sec_protocol_options_set_tls_tickets_enabled(options, false)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        sec_protocol_options_set_verify_block(options, { [verified] _, peer, complete in
            let trust = sec_trust_copy_ref(peer).takeRetainedValue()
            let accepted: Bool
            do {
                if let target = endpoint.home {
                    accepted = try HomeTransport.inspect(trust, target: target, expected: certificate) == certificate
                } else {
                    accepted = try ServerTrust.evaluate(trust, endpoint: endpoint, expected: certificate) == .verified(certificate)
                }
            } catch { accepted = false }
            verified.withLock { $0 = accepted }
            complete(accepted)
        }, queue)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.preferNoProxies = true
        let ws = NWProtocolWebSocket.Options()
        ws.autoReplyPing = true
        ws.maximumMessageSize = 65536
        ws.setSubprotocols([Self.transport])
        parameters.defaultProtocolStack.applicationProtocols.insert(ws, at: 0)
        connection = NWConnection(to: .url(url), using: parameters)
    }

    private func ready() async throws {
        let signal = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready: signal.continuation.yield(true)
            case .failed, .cancelled: signal.continuation.yield(false)
            default: return
            }
            signal.continuation.finish()
        }
        connection.start(queue: queue)
        var iterator = signal.stream.makeAsyncIterator()
        guard await iterator.next() == true,
              let meta = connection.metadata(definition: NWProtocolWebSocket.definition) as? NWProtocolWebSocket.Metadata,
              meta.selectedSubprotocol == Self.transport else { throw ReadFailure.connectionLost }
        try check()
    }

    private func check() throws {
        try Task.checkCancellation()
        try watch.requireCurrent()
        guard verified.withLock({ $0 }), certificate.expiry > Date(),
              case .ready = connection.state else { throw ReadFailure.tls }
        if let target = certificate.endpoint.home {
            guard let path = connection.currentPath else { throw ReadFailure.connectionLost }
            try PinnedLANSocket.verify(path: path, target: target)
        }
    }

    private func send(_ body: Data) async throws {
        try check()
        let frame = NWProtocolWebSocket.Metadata(opcode: .text)
        let context = NWConnection.ContentContext(identifier: "stats", metadata: [frame])
        try await withCheckedThrowingContinuation { (reply: CheckedContinuation<Void, Error>) in
            connection.send(content: body, contentContext: context, isComplete: true,
                            completion: .contentProcessed { error in
                if let error { reply.resume(throwing: error) }
                else { reply.resume() }
            })
        }
    }

    private func receive() async throws -> Data {
        try check()
        return try await withCheckedThrowingContinuation { reply in
            connection.receiveMessage { data, context, complete, error in
                guard error == nil, complete, let data, data.count <= 65536,
                      let meta = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                        as? NWProtocolWebSocket.Metadata, meta.opcode == .text else {
                    reply.resume(throwing: ReadFailure.connectionLost)
                    return
                }
                reply.resume(returning: data)
            }
        }
    }

    func listen(secret: @Sendable @escaping () async throws -> Data,
                report: @Sendable (DockerStats) async throws -> Void) async throws {
        defer { connection.forceCancel() }
        try await withTaskCancellationHandler {
            try await withReadDeadline(.seconds(12)) { [self] in
                try await ready()
                let bytes = try await secret()
                guard (1...8192).contains(bytes.count), bytes.allSatisfy({ (33...126).contains($0) }) else {
                    throw ReadFailure.denied
                }
                let initMessage = try JSONSerialization.data(withJSONObject: [
                    "type": "connection_init", "payload": ["x-api-key": String(decoding: bytes, as: UTF8.self)]
                ])
                try await send(initMessage)
                let ack = try await receive()
                guard try JSONDecoder().decode(DockerStats.Frame.self, from: ack).type == "connection_ack" else {
                    throw ReadFailure.denied
                }
                let document = "subscription ContainerStats { dockerContainerStats { id cpuPercent memUsage memPercent } }"
                let subscribe = try JSONSerialization.data(withJSONObject: [
                    "type": "subscribe", "id": "stats", "payload": ["operationName": "ContainerStats", "query": document]
                ])
                try await send(subscribe)
            }
            var skipped = 0
            while !Task.isCancelled {
                let message = try await withReadDeadline(.seconds(20)) { [self] in try await receive() }
                try check()
                let frame = try JSONDecoder().decode(DockerStats.Frame.self, from: message)
                if frame.type == "ping" { try await send(Data(#"{"type":"pong"}"#.utf8)); continue }
                if frame.type == "pong" { continue }
                if let stats = try DockerStats.next(message, skipped: &skipped) { try await report(stats) }
            }
        } onCancel: { self.connection.forceCancel() }
    }
}
