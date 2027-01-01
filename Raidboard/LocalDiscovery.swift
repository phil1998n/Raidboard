// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI
import dnssd

struct LocalSuggestion: Equatable {
    let name: String
    let target: LANAddress
    var address: String? { target.origin }
    var ip: String { target.ip }

    init?(name: String, address ip: String, port: Int, txt: [String: Data], resolvedHost: String? = nil) {
        guard (1...65535).contains(port), txt["v"] == Data("1".utf8),
              txt["https"] == Data("1".utf8) || txt["https"] == Data("0".utf8),
              !ip.contains("%"), !ip.contains("["), !ip.contains("]") else { return nil }
        let secure = txt["https"] == Data("1".utf8)
        let host = ip.contains(":") ? "[" + ip + "]" : ip
        let authority = host + (port == (secure ? 443 : 80) ? "" : ":\(port)")
        // Neither the SRV host nor the display name may replace the peer.
        guard let literal = try? secure ? LANAddress(pinned: "https://" + authority) : LANAddress("http://" + authority),
              literal.ip == ip else { return nil }
        #if DEBUG && targetEnvironment(simulator) && RAIDBOARD_LOOPBACK_LAB
        guard ip == "127.0.0.1" else { return nil }
        #else
        guard literal.permits(peer: ip, port: UInt16(port), interface: "en0") else { return nil }
        #endif
        target = literal
        let clean = String(name.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !CharacterSet.newlines.contains($0)
        }).trimmingCharacters(in: .whitespaces)
        self.name = String(clean.prefix(40))
    }
}

struct DiscoveryList {
    private(set) var session: UUID?
    private struct Result {
        let group: String
        let item: LocalSuggestion
    }
    private var entries = [String: Result]()
    var results: [LocalSuggestion] {
        var seen = Set<String>()
        var groups = Set<String>()
        let sorted = entries.values.sorted { a, b in
            let lhs = a.item, rhs = b.item
            if lhs.target.pinned != rhs.target.pinned { return lhs.target.pinned }
            if lhs.ip.contains(":") != rhs.ip.contains(":") { return !lhs.ip.contains(":") }
            return (lhs.target.origin, lhs.name) < (rhs.target.origin, rhs.name)
        }
        var result = [LocalSuggestion]()
        for record in sorted {
            guard groups.insert(record.group).inserted, seen.insert(record.item.target.origin).inserted else { continue }
            result.append(record.item)
            if result.count == 10 { break }
        }
        return result
    }

    mutating func start() -> UUID {
        stop()
        let id = UUID()
        session = id
        return id
    }

    mutating func set(_ suggestion: LocalSuggestion?, for name: String, session: UUID, group: String? = nil) {
        guard session == self.session else { return }
        entries[name] = suggestion.map { Result(group: group ?? name, item: $0) }
    }

    mutating func stop() { session = nil; entries.removeAll() }
}

@MainActor @Observable
final class LocalDiscovery {
    typealias Service = BonjourRequest.Service
    typealias Probe = @Sendable (LANAddress) async throws -> Void
    private(set) var list = DiscoveryList()
    private(set) var finished = false
    private(set) var denied = false
    private(set) var lastError: Int32?
    private(set) var found = 0
    private(set) var checked = 0
    @ObservationIgnored private var browser: BonjourRequest?
    @ObservationIgnored private var services = [Service: Entry]()
    @ObservationIgnored private var searches = 0
    private let probe: Probe

    init(probe: @escaping Probe = HomeInput.reachable) { self.probe = probe }

    private final class Entry {
        let id = UUID()
        var resolver: BonjourRequest?
        var lookup: BonjourRequest?
        var peers = [String: Task<Void, Never>]()
        var generation = UUID()
        func key(_ ip: String) -> String { id.uuidString + ip }
    }

    func search() async {
        let id = begin()
        searches += 1
        #if DEBUG && targetEnvironment(simulator) && RAIDBOARD_LOOPBACK_LAB
        // The lab injects only the advertised records. Exercise real loopback
        // TLS, anonymous schema probe, selection and subsequent keychain read.
        if ProcessInfo.processInfo.environment["RBLabDiscovery"] == "1",
           let port = Int(ProcessInfo.processInfo.environment["RBLoopbackPort"] ?? "") {
            let txt = NetService.dictionary(fromTXTRecord: NetService.data(fromTXTRecord: [
                "v": Data("1".utf8), "https": Data("1".utf8)
            ]))
            candidate(Service(name: "Loopback", index: 1), ip: "127.0.0.1", port: port,
                      txt: txt, add: true, session: id)
        }
        #elseif DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled {
            if searches == 1 && ProcessInfo.processInfo.arguments.contains("-RBDenyDiscoveryOnce") {
                fail(Int32(kDNSServiceErr_PolicyDenied))
                return
            }
            for (name, port, secure, ips) in [
                ("Tower", 5443, "1", ["192.168.10.240", "fd00::7", "192.168.10.12"]),
                ("Studio", 8080, "0", ["192.168.10.17"])
            ] {
                let service = Service(name: name, index: 1)
                let txt = ["v": Data("1".utf8), "https": Data(secure.utf8)]
                for ip in ips { candidate(service, ip: ip, port: port, txt: txt, add: true, session: id) }
            }
        } else { browse(id) }
        #else
        browse(id)
        #endif
        defer { if list.session == id { finish() } }
        try? await Task.sleep(for: .seconds(18))
    }

    func begin() -> UUID {
        close()
        denied = false
        lastError = nil
        found = 0
        checked = 0
        finished = false
        return list.start()
    }

    private func browse(_ id: UUID) {
        let request = BonjourRequest { [weak self] event in
            guard let self, list.session == id, !finished else { return }
            switch event {
            case .found(let service, let add):
                if add { resolve(service, id) } else { remove(service, id) }
            case .error(let code): fail(code, terminal: true)
            default: break
            }
        }
        browser = request
        request.browse()
    }

    func fail(_ code: Int32, terminal: Bool = false) {
        lastError = code
        if [Int32(kDNSServiceErr_PolicyDenied), Int32(kDNSServiceErr_NoAuth)].contains(code) {
            denied = true
            close()
        } else if terminal { finish() }
    }

    private func resolve(_ service: Service, _ id: UUID) {
        guard services.count < 24, services[service] == nil else { return }
        found += 1
        let entry = Entry()
        services[service] = entry
        let request = BonjourRequest { [weak self, weak entry] event in
            guard let self, let entry, services[service] === entry, !finished, list.session == id else { return }
            if case .error(let code) = event { fail(code); return }
            guard case let .resolved(host, port, data) = event else { return }
            clearPeers(entry, id)
            let normalized = host.lowercased()
            guard normalized.hasSuffix(".local."), normalized.utf8.count <= 254,
                  (try? ServerEndpoint("https://" + normalized.dropLast())) != nil else { return }
            let txt = NetService.dictionary(fromTXTRecord: data)
            let generation = entry.generation
            let lookup = BonjourRequest { [weak self, weak entry] event in
                guard let self, let entry, entry.generation == generation, services[service] === entry,
                      list.session == id, !finished else { return }
                if case .error(let code) = event { fail(code); return }
                guard case let .address(ip, add) = event else { return }
                candidate(service, ip: ip, port: port, txt: txt, add: add, session: id)
            }
            entry.lookup = lookup
            lookup.addresses(host, on: service.index)
        }
        entry.resolver = request
        request.resolve(service)
    }

    func candidate(_ service: Service, ip: String, port: Int, txt: [String: Data], add: Bool, session id: UUID) {
        guard list.session == id, !finished else { return }
        let entry = services[service, default: Entry()]
        services[service] = entry
        let key = entry.key(ip)
        guard add else {
            entry.peers.removeValue(forKey: ip)?.cancel()
            list.set(nil, for: key, session: id)
            return
        }
        guard entry.peers[ip] == nil, checked < 48,
              let item = LocalSuggestion(name: service.name, address: ip, port: port, txt: txt) else { return }
        checked += 1
        let generation = entry.generation
        entry.peers[ip] = Task { [weak self, weak entry, probe] in
            do { try Task.checkCancellation(); try await probe(item.target) }
            catch { return }
            guard let self, let entry, !Task.isCancelled, services[service] === entry,
                  generation == entry.generation, !finished else { return }
            list.set(item, for: key, session: id, group: service.name)
        }
    }

    private func clearPeers(_ entry: Entry, _ id: UUID) {
        entry.generation = UUID()
        entry.lookup?.close()
        for (ip, task) in entry.peers {
            task.cancel()
            list.set(nil, for: entry.key(ip), session: id)
        }
        entry.peers.removeAll()
    }

    func remove(_ service: Service, _ id: UUID) {
        guard id == list.session, let entry = services.removeValue(forKey: service) else { return }
        entry.resolver?.close()
        clearPeers(entry, id)
    }

    private func finish() {
        finished = true
        browser?.close()
        browser = nil
        for entry in services.values {
            entry.resolver?.close()
            entry.lookup?.close()
            for task in entry.peers.values { task.cancel() }
        }
        services.removeAll()
    }

    func close() { finish(); list.stop() }
}

struct DiscoveryScreen: View {
    @State private var finder = LocalDiscovery()
    @State private var run = UUID()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let select: (LANAddress) -> Void

    var body: some View {
        NavigationStack {
            List {
                if !finder.finished { ProgressView("Searching the local network…") }
                if finder.denied {
                    Text("Allow Local Network in Settings › Apps › Raidboard, then try again.")
                        .accessibilityIdentifier("discoveryDenied")
                } else if finder.finished && finder.list.results.isEmpty {
                    if finder.checked > 0 {
                        Text("No server answered on the advertised port. Check the Unraid address and port.")
                    } else if finder.found > 0 {
                        Text("The plugin was found but its local address could not be resolved.")
                    } else {
                        Text("No server found. Check Wi-Fi and the Raidboard plugin, or enter the address manually.")
                    }
                    if let code = finder.lastError { Text("Bonjour error \(Int(code))").font(.footnote) }
                }
                ForEach(finder.list.results, id: \.address) { item in
                    Button {
                        guard phase == .active, finder.list.results.contains(item) else { return }
                        finder.close()
                        select(item.target)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading) {
                            if !item.name.isEmpty { Text(verbatim: item.name) }
                            Text(verbatim: item.target.origin).font(.callout.monospaced())
                        }
                    }.accessibilityIdentifier(item.target.pinned ? "suggestServer" : "suggestHTTP")
                }
                Text("Only addresses announced by the plugin are checked. No key is sent. Check the address before trusting a server.")
                    .foregroundStyle(.secondary).font(.subheadline)
                Button("Search again") { finder.close(); run = UUID() }.accessibilityIdentifier("retryDiscovery")
                Button("Enter address") { finder.close(); dismiss() }.accessibilityIdentifier("manualAddress")
            }
            .navigationTitle("Find on local network")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { finder.close(); dismiss() }.accessibilityIdentifier("stopDiscovery")
                }
            }
        }
        .task(id: run) { await finder.search() }
        .onDisappear { finder.close() }
        .onChange(of: phase) { _, state in
            if state == .background { finder.close(); dismiss() }
        }
        .coveredWhenInactive()
    }
}
