// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Darwin
import Foundation
import Network

extension WakeSender {
    /// Supply the current NWPath at the moment of the explicit wake request.
    /// No default-route fallback on VPN or cellular, even when binding fails.
    static func local(on path: NWPath) -> WakeSender {
        let candidates = path.availableInterfaces.filter { $0.type == .wifi || $0.type == .wiredEthernet }
        let interfaces = Set(candidates.map { "\($0.name)#\($0.index)" })
        return WakeSender(links: { links(in: interfaces) }, transmit: { link, host, port, packet in
            guard links(in: interfaces).contains(link), let broadcast = link.broadcast,
                  host == broadcast || host == .max, port == 9 || port == 7, packet.count == 102 else { return false }
            let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
            guard fd >= 0 else { return false }
            defer { Darwin.close(fd) }
            var flag: Int32 = 1
            var index = link.index
            let length = socklen_t(MemoryLayout<UInt32>.size)
            guard setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, length) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &flag, length) == 0 else { return false }
            var remote = sockaddr_in()
            remote.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            remote.sin_family = sa_family_t(AF_INET)
            remote.sin_addr.s_addr = host.bigEndian
            remote.sin_port = port.bigEndian
            return withUnsafePointer(to: &remote) { address in
                address.withMemoryRebound(to: sockaddr.self, capacity: 1) { dest in
                    packet.withUnsafeBytes { bytes in
                        Darwin.sendto(fd, bytes.baseAddress, bytes.count, MSG_DONTWAIT, dest,
                                      socklen_t(MemoryLayout<sockaddr_in>.size)) == bytes.count
                    }
                }
            }
        })
    }

    private static func links(in interfaces: Set<String>) -> Set<WakeLink> {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return [] }
        defer { freeifaddrs(head) }
        var result = Set<WakeLink>()
        var node: UnsafeMutablePointer<ifaddrs>? = head
        while let record = node?.pointee {
            node = record.ifa_next
            let flags = record.ifa_flags
            let index = if_nametoindex(record.ifa_name)
            guard index > 0, interfaces.contains("\(String(cString: record.ifa_name))#\(index)"),
                  flags & UInt32(IFF_UP | IFF_RUNNING | IFF_BROADCAST) == UInt32(IFF_UP | IFF_RUNNING | IFF_BROADCAST),
                  flags & UInt32(IFF_LOOPBACK | IFF_POINTOPOINT) == 0,
                  let ip = ipv4(record.ifa_addr), let mask = ipv4(record.ifa_netmask),
                  ip != 0, ip >> 24 != 127, ip >> 24 < 224 else { continue }
            let link = WakeLink(index: index, ip: ip, mask: mask)
            if link.broadcast != nil { result.insert(link) }
        }
        return result
    }

    private static func ipv4(_ value: UnsafeMutablePointer<sockaddr>?) -> UInt32? {
        guard let value, value.pointee.sa_family == AF_INET,
              value.pointee.sa_len >= MemoryLayout<sockaddr_in>.size else { return nil }
        return value.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
    }
}
