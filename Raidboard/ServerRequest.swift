// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Darwin

/// Normal input authorizes a single HTTPS origin. Never resolve a path relative
/// to an address from a response, and never reconstruct an origin from a host label.
struct ServerEndpoint: Sendable, Equatable {
    let url: URL

    fileprivate init(local: URL) { url = local }

    func sameAuthority(as other: Self) -> Bool {
        let standardPort = url.scheme == "http" ? 80 : 443
        guard url.scheme == other.url.scheme, (url.port ?? standardPort) == (other.url.port ?? standardPort),
              let left = url.host, let right = other.url.host else { return false }
        if left == right { return true }
        func ipv6(_ host: String) -> Data? {
            var bytes = in6_addr()
            let text = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            guard inet_pton(AF_INET6, text, &bytes) == 1 else { return nil }
            return withUnsafeBytes(of: bytes) { Data($0) }
        }
        guard let a = ipv6(left), let b = ipv6(right) else { return false }
        return a == b
    }

    init(_ input: String) throws {
        guard input.utf8.count <= 280, input.prefix(8).lowercased() == "https://",
              input.utf8.allSatisfy({ (33...126).contains($0) }) else { throw ReadFailure.invalid }
        var authority = input.dropFirst(8).lowercased()
        if authority.hasSuffix("/") { authority.removeLast() }
        guard !authority.isEmpty, !authority.contains(where: { "/\\?#%@".contains($0) }) else {
            throw ReadFailure.invalid
        }
        let host: String
        let suffix: String
        if authority.hasPrefix("["), let end = authority.firstIndex(of: "]") {
            host = String(authority[...end])
            suffix = String(authority[authority.index(after: end)...])
            var ipv6 = in6_addr()
            guard inet_pton(AF_INET6, String(host.dropFirst().dropLast()), &ipv6) == 1 else {
                throw ReadFailure.invalid
            }
        } else {
            host = String(authority.prefix(while: { $0 != ":" }))
            suffix = String(authority.dropFirst(host.count))
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            guard !host.isEmpty, host.count <= 253, labels.allSatisfy({ label in
                (1...63).contains(label.count) && label.first != "-" && label.last != "-" &&
                    label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
            }) else { throw ReadFailure.invalid }
            // Reject decimal integers, octal, hex and shortened IPv4 spellings.
            if let last = labels.last, last.allSatisfy(\.isNumber) ||
                (last.hasPrefix("0x") && last.dropFirst(2).allSatisfy(\.isHexDigit)) {
                guard labels.count == 4, labels.allSatisfy({ part in
                    guard let octet = UInt8(part) else { return false }
                    return String(octet) == part
                }) else { throw ReadFailure.invalid }
            }
        }
        if !suffix.isEmpty {
            guard suffix.first == ":", let port = UInt16(suffix.dropFirst()),
                  port > 0, ":\(port)" == suffix else { throw ReadFailure.invalid }
        }
        let address = "https://" + host + suffix + "/graphql"
        guard let target = URL(string: address, encodingInvalidCharacters: false),
              target.absoluteString == address, target.host != nil else { throw ReadFailure.invalid }
        url = target
    }
}

/// An explicit, local session. No name resolver, saved profile or TLS
/// fallback participates in selecting this origin.
struct LANAddress: Sendable, Equatable {
    let endpoint: ServerEndpoint
    let ip: String
    let port: UInt16
    let authority: String
    let pinned: Bool
    var origin: String { (pinned ? "https://" : "http://") + authority }
    private let tunnelOnly: Bool

    init(_ input: String) throws { try self.init(input, pinned: false) }
    init(pinned input: String) throws { try self.init(input, pinned: true) }

    private init(_ input: String, pinned: Bool) throws {
        self.pinned = pinned
        let prefix = pinned ? "https://" : "http://"
        guard input.hasPrefix(prefix) else { throw ReadFailure.invalid }
        let https = try ServerEndpoint("https://" + input.dropFirst(prefix.count))
        guard let name = https.url.host else { throw ReadFailure.invalid }
        let host = name.contains(":") && !name.hasPrefix("[") ? "[" + name + "]" : name
        port = UInt16(https.url.port ?? (pinned ? 443 : 80))
        authority = host + (https.url.port.map { ":\($0)" } ?? "")
        ip = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let lan: Bool
        if host.hasPrefix("[") {
            var v6 = in6_addr()
            guard inet_pton(AF_INET6, ip, &v6) == 1 else { throw ReadFailure.invalid }
            lan = withUnsafeBytes(of: v6) { $0[0] & 0xfe == 0xfc }
            tunnelOnly = false
        } else {
            let bytes = ip.split(separator: ".").compactMap { UInt8($0) }
            guard bytes.count == 4, bytes.map(String.init).joined(separator: ".") == ip else {
                throw ReadFailure.invalid
            }
            tunnelOnly = bytes[0] == 100 && (64...127).contains(bytes[1])
            lan = bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1])) ||
                (bytes[0] == 192 && bytes[1] == 168)
        }
        var allowed = lan || tunnelOnly
        #if DEBUG && targetEnvironment(simulator)
        if ip == "127.0.0.1", ProcessInfo.processInfo.environment["RBLoopbackPort"] == String(port) {
            allowed = true
        }
        #endif
        guard allowed, let url = URL(string: prefix + authority + "/graphql", encodingInvalidCharacters: false),
              url.host == name, (url.port ?? (pinned ? 443 : 80)) == Int(port) else { throw ReadFailure.invalid }
        endpoint = ServerEndpoint(local: url)
    }

    func permits(peer: String, port: UInt16, interface: String) -> Bool {
        guard peer == ip, port == self.port else { return false }
        #if DEBUG && targetEnvironment(simulator)
        if ip == "127.0.0.1" { return interface == "lo0" }
        #endif
        func matches(_ prefix: String) -> Bool {
            let suffix = interface.utf8.dropFirst(prefix.utf8.count)
            return interface.hasPrefix(prefix) && !suffix.isEmpty && suffix.allSatisfy { (48...57).contains($0) }
        }
        return matches("utun") || (!tunnelOnly && matches("en"))
    }
}

struct ServerReply: Sendable {
    let url: URL
    let status: Int
    let mime: String?
    let data: Data
}

/// Closed subset of Android 1.3 operations.graphql. Only request the values we display.
/// Container sizes and logs never belong to an overview refresh.
enum ServerQuery: Sendable, Hashable {
    case identity, me, system, array, temperatures, containers, containersBasic, vms, network, ups, shares
    case notifications(archived: Bool)
    case parityHistory, containerSizes, containerLogs(String)

    private var definition: (name: String, selection: String) {
        let identity = "info { id os { hostname } versions { core { unraid api } } }"
        switch self {
        case .identity: return ("Identity", "{ \(identity) }")
        case .me: return ("Me", "{ me { roles permissions { resource actions } } }")
        case .system:
            let system = identity.replacingOccurrences(of: "os { hostname }", with: "os { hostname uptime }")
            return ("System", "{ \(system) metrics { cpu { percentTotal } memory { total available percentTotal } } }")
        case .array:
            let disk = "{ id name device fsType size status temp numErrors fsSize fsFree fsUsed color isSpinning }"
            return ("Array", """
                { array {
                  id state capacity { kilobytes { free used total } }
                  parities \(disk) disks \(disk) caches \(disk)
                  parityCheckStatus { status errors progress speed correcting date paused running }
                } }
                """)
        case .containerLogs:
            return ("ContainerLogs", "($id: PrefixedID!, $tail: Int!) { docker { id logs(id: $id, tail: $tail) { containerId lines { timestamp message } } } }")
        case .containerSizes:
            return ("ContainerSizes", "{ docker { id containers { id sizeRootFs sizeRw sizeLog } } }")
        case .parityHistory:
            return ("ParityHistory", "{ parityHistory { date duration speed status errors } }")
        case .temperatures:
            return ("Temperatures", "{ metrics { temperature { sensors { id name type current { value unit status } } } } }")
        case .containers, .containersBasic:
            let basic: Bool = if case .containersBasic = self { true } else { false }
            let update = basic ? "" : "iconUrl webUiUrl isUpdateAvailable"
            return (basic ? "ContainersBasic" : "Containers", """
                { docker { containers { id names image state status autoStart \(update) ports { privatePort publicPort type } } } }
                """)
        case .vms: return ("VirtualMachines", "{ vms { domains { id name state } } }")
        case .network:
            return ("Network", """
                { info { id networkInterfaces { name speed ipAddress } }
                  metrics { network { id name operstate bytesReceived bytesSent lastUpdated } } }
                """)
        case .ups:
            return ("Ups", """
                { upsDevices { name status battery { chargeLevel estimatedRuntime } power { loadPercentage currentPower } } }
                """)
        case .shares: return ("Shares", "{ shares { id name free used cache } }")
        case .notifications:
            return ("NotificationList", """
                ($type: NotificationType!, $limit: Int!) {
                  notifications { list(filter: { type: $type, offset: 0, limit: $limit }) {
                    id title subject description importance type timestamp
                  } }
                }
                """)
        }
    }

    func request(for endpoint: ServerEndpoint, key: String) throws -> URLRequest {
        let (name, selection) = definition
        var variables = [String: Any]()
        if case .containerLogs(let id) = self {
            variables = ["id": id, "tail": ContainerLogPage.limit]
        }
        if case .notifications(let archived) = self {
            variables = ["type": archived ? "ARCHIVE" : "UNREAD", "limit": 50]
        }
        return try endpoint.graphQL(name, document: "query \(name) \(selection)", variables: variables, key: key)
    }
}

extension ServerEndpoint {
    func graphQL(_ name: String, document: String, variables: [String: Any], key: String) throws -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/graphql-response+json, application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "operationName": name, "query": document, "variables": variables
        ])
        return request
    }
}
