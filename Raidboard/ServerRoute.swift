// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Darwin
import Network
import Foundation
import os

/// Only a transient key for comparison. No persistence or logging.
struct ServerRoute: Equatable, Sendable {
    let interface: String
    let index: UInt32
    let source: Data
    let mask: Data
    let gateways: [NWEndpoint]
}

struct PathObservation: Sendable {
    let route: ServerRoute?
    let cellularAvailable: Bool
    let expensive: Bool
}

extension ServerPathWatch {
    typealias Updates = @Sendable (@escaping @Sendable (PathObservation) -> Void) -> @Sendable () -> Void

    static func observing(_ updates: @escaping Updates) -> Source {
        { callback in
            let current = OSAllocatedUnfairLock(initialState: ServerRoute?.none)
            return updates { sample in
                let notify = current.withLock { previous -> Bool in
                    // Wait for a usable baseline. After it exists, a missing
                    // route invalidates immediately, even before UI delivery.
                    if previous == nil && sample.route == nil { return false }
                    guard previous != sample.route else { return false }
                    previous = sample.route
                    return true
                }
                if notify { callback() }
            }
        }
    }

    static func device(for endpoint: ServerEndpoint) -> Source {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled {
            if ProcessInfo.processInfo.arguments.contains("-RBWaitForPath") { return { _ in {} } }
            return syntheticRoute
        }
        #endif
        #if DEBUG && targetEnvironment(simulator) && RAIDBOARD_LOOPBACK_LAB
        return syntheticRoute
        #else
        return observing { receive in
            let monitor = RouteMonitor(endpoint, receive)
            monitor.start()
            return { monitor.stop() }
        }
        #endif
    }

    #if DEBUG && targetEnvironment(simulator)
    // Inject equivalent notifications into the same comparison used on
    // device, including while the web view and local streams are active.
    private static var syntheticRoute: Source {
        observing { sink in
            let task = Task {
                let route = ServerRoute(interface: "en0", index: 4, source: Data([10,1,1,12]),
                                        mask: Data([255,255,255,0]), gateways: [])
                for delay in [0, 1, 5, 10, 20, 200, 500, 1000, 2500, 4000, 5000] {
                    do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                    sink(PathObservation(route: route, cellularAvailable: delay % 2 == 0, expensive: delay > 10))
                }
            }
            return { task.cancel() }
        }
    }
    #endif
}

/// Collect all path updates on one queue. For a literal local address ask
/// Darwin which source address it routes there. A UDP connect selects a
/// route without sending a datagram, resolving a name or opening a listener.
private final class RouteMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "Raidboard.ServerRoute", qos: .utility)
    private let target: LANAddress?
    private let monitors: [NWPathMonitor]
    private let receive: @Sendable (PathObservation) -> Void
    private var paths = [Int: NWPath]()

    init(_ endpoint: ServerEndpoint, _ receive: @escaping @Sendable (PathObservation) -> Void) {
        self.receive = receive
        target = endpoint.home
        monitors = target == nil ? [NWPathMonitor()] :
            [NWPathMonitor(), NWPathMonitor(requiredInterfaceType: .wifi),
             NWPathMonitor(requiredInterfaceType: .wiredEthernet)]
    }

    func start() {
        for (index, monitor) in monitors.enumerated() {
            monitor.pathUpdateHandler = { [weak self] path in self?.update(path, index: index) }
            monitor.start(queue: queue)
        }
    }

    func stop() { monitors.forEach { $0.cancel() } }

    private func update(_ path: NWPath, index: Int) {
        paths[index] = path
        guard paths.count == monitors.count, let primary = paths[0] else { return }
        let route = target.map { localRoute($0, primary) } ?? defaultRoute(primary)
        receive(PathObservation(route: route, cellularAvailable: primary.availableInterfaces.contains { $0.type == .cellular },
                                expensive: primary.isExpensive))
    }

    private func defaultRoute(_ path: NWPath) -> ServerRoute? {
        guard path.status == .satisfied else { return nil }
        let active = path.availableInterfaces.filter { path.usesInterfaceType($0.type) }
            .map { "\($0.name)#\($0.index)" }.sorted()
        guard !active.isEmpty else { return nil }
        return ServerRoute(interface: active.joined(separator: ","), index: 0, source: Data(), mask: Data(),
                           gateways: path.gateways)
    }

    private func localRoute(_ target: LANAddress, _ primary: NWPath) -> ServerRoute? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV
        hints.ai_socktype = SOCK_DGRAM
        var info: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(target.ip, String(target.port), &hints, &info) == 0, let info else { return nil }
        defer { freeaddrinfo(info) }
        let remote = info.pointee
        let fd = socket(remote.ai_family, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { Darwin.close(fd) }
        guard Darwin.connect(fd, remote.ai_addr, remote.ai_addrlen) == 0 else { return nil }
        var storage = sockaddr_storage()
        var size = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let source = withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &size) == 0 ? Self.address($0) : nil
            }
        }
        var nodes: UnsafeMutablePointer<ifaddrs>?
        guard let source, getifaddrs(&nodes) == 0, let head = nodes else { return nil }
        defer { freeifaddrs(head) }
        var node = nodes
        var result: ServerRoute?
        while let entry = node?.pointee {
            node = entry.ifa_next
            guard entry.ifa_flags & UInt32(IFF_UP) != 0, let addr = entry.ifa_addr,
                  Self.address(addr) == source else { continue }
            let name = String(cString: entry.ifa_name)
            let index = if_nametoindex(entry.ifa_name)
            guard result == nil, index != 0, target.permits(peer: target.ip, port: target.port, interface: name) else {
                return nil
            }
            let path: NWPath
            if name.hasPrefix("utun") {
                path = primary
            } else {
                guard let local = [paths[1], paths[2]].compactMap({ $0 }).first(where: {
                    $0.status == .satisfied && $0.availableInterfaces.contains { $0.name == name }
                }) else { return nil }
                path = local
            }
            guard path.status == .satisfied else { return nil }
            let mask = entry.ifa_netmask.flatMap(Self.address) ?? Data()
            result = ServerRoute(interface: name, index: index, source: source, mask: mask, gateways: path.gateways)
        }
        return result
    }

    private static func address(_ raw: UnsafeMutablePointer<sockaddr>) -> Data? {
        if raw.pointee.sa_family == AF_INET, raw.pointee.sa_len >= MemoryLayout<sockaddr_in>.size {
            let addr = raw.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            return withUnsafeBytes(of: addr) { Data($0) }
        }
        if raw.pointee.sa_family == AF_INET6, raw.pointee.sa_len >= MemoryLayout<sockaddr_in6>.size {
            let addr = raw.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
            return withUnsafeBytes(of: addr) { Data($0) }
        }
        return nil
    }
}
