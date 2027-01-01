// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import Darwin
import os

/// One nonblocking TCP stream for a literal IPv4 address. No resolver, proxy
/// selection, credential store or reconnect. The queue owns all descriptor
/// state and keeps this instance alive until the last syscall has returned.
final class LANSocket: LANExchange, @unchecked Sendable {
    private struct Route: Equatable {
        let local: UInt32
        let port: UInt16
        let interface: String
    }

    private let target: LANAddress
    private let queue = DispatchQueue(label: "Raidboard.LocalRead", qos: .utility)
    private let closed = OSAllocatedUnfairLock(initialState: false)
    private var fd: Int32 = -1
    private var route: Route?
    private var deadline = ContinuousClock.now

    init(_ target: LANAddress) { self.target = target }

    func close() {
        let first = closed.withLock { state in
            defer { state = true }
            return !state
        }
        if first { queue.async { self.disconnect() } }
    }

    private func disconnect() {
        if fd >= 0 { Darwin.close(fd); fd = -1 }
    }

    deinit { disconnect() }

    func post(_ request: URLRequest, watch: ServerPathWatch) async throws -> ServerReply {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    do { continuation.resume(returning: try self.exchange(request, watch)) }
                    catch {
                        self.close()
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: { self.close() }
    }

    private func check(_ watch: ServerPathWatch) throws {
        try watch.requireCurrent()
        guard ContinuousClock.now < deadline, !closed.withLock({ $0 }) else { throw ReadFailure.connectionLost }
    }

    private func wait(_ events: Int32, _ watch: ServerPathWatch) throws {
        var item = pollfd(fd: fd, events: Int16(events), revents: 0)
        while true {
            try check(watch)
            let result = poll(&item, 1, 100)
            if result == 0 || (result < 0 && errno == EINTR) { continue }
            guard result > 0, item.revents & Int16(events) != 0 else { throw ReadFailure.connectionLost }
            try check(watch)
            return
        }
    }

    private func start(_ watch: ServerPathWatch) throws {
        var remote = sockaddr_in()
        remote.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        remote.sin_family = sa_family_t(AF_INET)
        remote.sin_port = target.port.bigEndian
        guard inet_pton(AF_INET, target.ip, &remote.sin_addr) == 1 else { throw ReadFailure.invalid }
        fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        var flag: Int32 = 1
        var size = socklen_t(MemoryLayout<Int32>.size)
        guard fd >= 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &flag, size) == 0 else { throw ReadFailure.connectionLost }
        try check(watch)
        let result = withUnsafePointer(to: &remote) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result != 0 {
            guard errno == EINPROGRESS else { throw ReadFailure.connectionLost }
            try wait(POLLOUT, watch)
            guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &flag, &size) == 0, flag == 0 else {
                throw ReadFailure.connectionLost
            }
        }
        route = try currentRoute()
    }

    private func socketAddress(peer: Bool) throws -> sockaddr_in {
        var value = sockaddr_in()
        var size = socklen_t(MemoryLayout<sockaddr_in>.size)
        let result = withUnsafeMutablePointer(to: &value) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                peer ? getpeername(fd, $0, &size) : getsockname(fd, $0, &size)
            }
        }
        guard result == 0, size == MemoryLayout<sockaddr_in>.size,
              value.sin_family == AF_INET else { throw ReadFailure.connectionLost }
        return value
    }

    private func currentRoute() throws -> Route {
        var peer = try socketAddress(peer: true)
        var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        guard inet_ntop(AF_INET, &peer.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil else {
            throw ReadFailure.identity
        }
        let ip = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let local = try socketAddress(peer: false)
        let name = try LANSocket.interface(local.sin_addr.s_addr)
        guard target.permits(peer: ip, port: UInt16(bigEndian: peer.sin_port), interface: name) else {
            throw ReadFailure.identity
        }
        return Route(local: local.sin_addr.s_addr, port: local.sin_port, interface: name)
    }

    private func exchange(_ request: URLRequest, _ watch: ServerPathWatch) throws -> ServerReply {
        deadline = .now.advanced(by: .seconds(10))
        try check(watch)
        let probe = fd < 0
        guard !target.pinned else { throw ReadFailure.tls }
        let packet = try LANSocket.packet(for: target, request: request, probe: probe)
        if probe { try start(watch) }
        // No pipelining. A dropped or expired connection needs a new review.
        var byte: UInt8 = 0
        guard recv(fd, &byte, 1, MSG_PEEK) < 0, errno == EAGAIN else { throw ReadFailure.connectionLost }
        var offset = 0
        while offset < packet.count {
            try wait(POLLOUT, watch)
            guard try currentRoute() == route else { throw ReadFailure.identity }
            let start = offset, socket = fd
            let count = try watch.whileCurrent { [closed] in
                closed.withLock { stopped in
                    guard !stopped else { return 0 }
                    return packet.withUnsafeBytes { bytes in
                        Darwin.send(socket, bytes.baseAddress!.advanced(by: start), bytes.count - start, 0)
                    }
                }
            }
            guard count > 0 else { throw ReadFailure.connectionLost }
            offset += count
        }
        let response = try LANResponse.read(limit: probe ? ServerProbe.limit : 1_048_576) {
            try wait(POLLIN, watch)
            var bytes = [UInt8](repeating: 0, count: 16_384)
            let n = recv(fd, &bytes, 16_384, 0)
            guard n > 0 else { throw ReadFailure.connectionLost }
            return Data(bytes.prefix(n))
        }
        try check(watch)
        guard try currentRoute() == route else { throw ReadFailure.identity }
        return ServerReply(url: target.endpoint.url, status: response.status, mime: response.mime, data: response.data)
    }

    static func interface(_ sourceAddress: UInt32) throws -> String {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let head = list else { throw ReadFailure.connectionLost }
        defer { freeifaddrs(head) }
        var names = Set<String>()
        var node = list
        while let entry = node?.pointee {
            node = entry.ifa_next
            guard let address = entry.ifa_addr, address.pointee.sa_family == AF_INET,
                  address.pointee.sa_len >= MemoryLayout<sockaddr_in>.size else { continue }
            let source = address.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr }
            if source == sourceAddress { names.insert(String(cString: entry.ifa_name)) }
        }
        guard names.count == 1, let name = names.first else { throw ReadFailure.identity }
        return name
    }

    static func packet(for target: LANAddress, request: URLRequest, probe: Bool) throws -> Data {
        let key = request.value(forHTTPHeaderField: "x-api-key")
        guard request.url?.absoluteString == target.endpoint.url.absoluteString,
              request.httpMethod == "POST", !request.httpShouldHandleCookies,
              let body = request.httpBody, (1...65_536).contains(body.count) else { throw ReadFailure.identity }
        var headers = ["POST /graphql HTTP/1.1", "Host: " + target.authority, "Content-Type: application/json",
                       "Accept: application/graphql-response+json, application/json", "Cache-Control: no-store",
                       "Connection: keep-alive", "Content-Length: " + String(body.count)]
        if probe {
            guard key == nil, body == ServerProbe.request(target.endpoint).httpBody ||
                    body == ServerProbe.discovery(target.endpoint).httpBody else { throw ReadFailure.identity }
        } else {
            guard let key, (1...8192).contains(key.utf8.count),
                  key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ReadFailure.denied }
            headers.append("x-api-key: " + key)
        }
        return Data((headers.joined(separator: "\r\n") + "\r\n\r\n").utf8) + body
    }
}
