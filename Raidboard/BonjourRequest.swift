// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Darwin
import dnssd
import Foundation

/// Browse, SRV/TXT and A/AAAA stay on the same interface. Each callback
/// belongs to one request, scheduled and retired exclusively on main.
@MainActor
final class BonjourRequest {
    struct Service: Hashable, Sendable {
        let name: String
        let index: UInt32
    }

    enum Event: Sendable {
        case found(Service, Bool)
        case resolved(String, Int, Data)
        case address(String, Bool)
        case error(Int32)
    }

    private var reference: DNSServiceRef?
    private let receive: (Event) -> Void

    init(_ receive: @escaping (Event) -> Void) { self.receive = receive }

    func close() {
        if let reference { DNSServiceRefDeallocate(reference) }
        reference = nil
    }

    private func start(_ result: Int32) {
        guard result == 0, let reference else {
            self.reference = nil
            receive(.error(result))
            return
        }
        let status = DNSServiceSetDispatchQueue(reference, .main)
        if status != 0 { close(); receive(.error(status)) }
    }

    private nonisolated static func deliver(_ context: UnsafeMutableRawPointer?, _ event: Event) {
        guard let context else { return }
        let request = Unmanaged<BonjourRequest>.fromOpaque(context).takeUnretainedValue()
        MainActor.assumeIsolated { request.receive(event) }
    }

    func browse() {
        let result = DNSServiceBrowse(&reference, 0, 0, "_raidboard._tcp", "local.", {
            _, flags, index, error, name, _, _, context in
            guard error == 0, let name else { BonjourRequest.deliver(context, .error(error)); return }
            BonjourRequest.deliver(context, .found(Service(name: String(cString: name), index: index),
                                    flags & UInt32(kDNSServiceFlagsAdd) != 0))
        }, Unmanaged.passUnretained(self).toOpaque())
        start(result)
    }

    func resolve(_ service: Service) {
        let result = DNSServiceResolve(&reference, 0, service.index, service.name, "_raidboard._tcp", "local.", {
            _, _, _, error, _, host, port, length, record, context in
            guard error == 0, let host, let record, length <= 2048 else { BonjourRequest.deliver(context, .error(error)); return }
            BonjourRequest.deliver(context, .resolved(String(cString: host), Int(UInt16(bigEndian: port)),
                                       Data(bytes: record, count: Int(length))))
        }, Unmanaged.passUnretained(self).toOpaque())
        start(result)
    }

    func addresses(_ host: String, on index: UInt32) {
        let result = DNSServiceGetAddrInfo(&reference, 0, index,
            UInt32(kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6), host, {
            _, flags, _, error, _, addr, _, context in
            guard error == 0, let addr else { BonjourRequest.deliver(context, .error(error)); return }
            guard [AF_INET, AF_INET6].contains(Int32(addr.pointee.sa_family)) else { return }
            var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &buffer, socklen_t(buffer.count),
                              nil, 0, NI_NUMERICHOST) == 0 else { return }
            let ip = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            BonjourRequest.deliver(context, .address(ip, flags & UInt32(kDNSServiceFlagsAdd) != 0))
        }, Unmanaged.passUnretained(self).toOpaque())
        start(result)
    }
}
