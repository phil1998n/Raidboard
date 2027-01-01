// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct ContainerUsage: Decodable, Sendable {
    let id: String
    let sizeRootFs, sizeRw, sizeLog: ByteCount?

    private enum Keys: CodingKey { case id, sizeRootFs, sizeRw, sizeLog }

    init(from decoder: Decoder) throws {
        let row = try decoder.container(keyedBy: Keys.self)
        id = try row.decode(String.self, forKey: .id)
        // GraphQL null is a legitimate unknown. An omitted selection is not.
        sizeRootFs = try row.decode(ByteCount?.self, forKey: .sizeRootFs)
        sizeRw = try row.decode(ByteCount?.self, forKey: .sizeRw)
        sizeLog = try row.decode(ByteCount?.self, forKey: .sizeLog)
    }
}

struct ContainerSizes: Decodable, Sendable {
    let docker: Docker
    struct Docker: Decodable {
        let id: String?
        let containers: [ContainerUsage]
    }

    func selected(_ id: String) throws -> ContainerUsage {
        guard Overview.validIDs(docker.containers.map(\.id)) else { throw ReadFailure.invalid }
        guard let row = docker.containers.first(where: { $0.id.utf8.elementsEqual(id.utf8) }) else {
            throw ReadFailure.identity
        }
        return row
    }
}

private struct LogFixtures: Decodable {
    // One response per synthetic container, keyed locally. No untrusted file paths.
    let byContainer: [String: Page]
    struct Page: Decodable {
        let docker: Docker
        struct Docker: Decodable {
            let logs: ContainerLogPage
        }
    }
}

extension DemoReader {
    private func checkContainer(_ id: String, requiresLogs: Bool) throws {
        _ = try verifiedIdentity()
        let account: Account = try response(.me)
        try account.requireViewer()
        guard account.canRead("DOCKER"), !requiresLogs || account.canRead("LOGS") else { throw ReadFailure.denied }
        let services: ServicesReply = try response(.services)
        guard let ids = services.docker?.containers.map(\.id),
              Overview.validIDs(ids), ids.contains(id) else {
            throw ReadFailure.identity
        }
    }

    func usage(for id: String) throws -> ContainerUsage {
        try checkContainer(id, requiresLogs: false)
        let sizes: ContainerSizes = try response(.sizes)
        return try sizes.selected(id)
    }

    func logs(for id: String) throws -> [LogLine] {
        try checkContainer(id, requiresLogs: true)
        let fixture: LogFixtures = try response(.logs)
        guard let log = fixture.byContainer[id]?.docker.logs else { throw ReadFailure.identity }
        return try log.checked(for: id)
    }
}

struct ContainerDetail: View {
    let service: Overview.Service
    let profile: DemoProfile
    let store: OverviewStore
    @Binding var pinned: Bool
    @State private var size: ContainerUsage?
    @State private var failed = false

    var body: some View {
        List {
            Section("Demo · Read only") {
                let shown = store.updates.display(service)
                ServiceLabel(service: shown)
                if shown.update, let scope = store.containerScope {
                    Button("Update now") {
                        store.beginUpdate(.one(shown.id), from: scope)
                    }.accessibilityIdentifier("updateOne")
                }
                if let image = service.image {
                    LabeledContent("Image", value: image)
                }
                ForEach(service.ports, id: \.self) { port in
                    LabeledContent("Port", value: port)
                }
                Button {
                    pinned.toggle()
                } label: {
                    if pinned { Label("Unpin", systemImage: "pin.slash") }
                    else { Label("Pin", systemImage: "pin") }
                }.accessibilityIdentifier("pin")
            }
            Section("Storage") {
                if let size {
                    LabeledContent("Root filesystem", value: size.sizeRootFs.map { bytes($0.value) } ?? String(localized: "Unavailable"))
                    LabeledContent("Writable layer", value: size.sizeRw.map { bytes($0.value) } ?? String(localized: "Unavailable"))
                    LabeledContent("Log size", value: size.sizeLog.map { bytes($0.value) } ?? String(localized: "Unavailable"))
                        .accessibilityIdentifier("logSize")
                } else {
                    if failed { Text("This section could not be loaded.") }
                    Button("Check storage use") {
                        do { size = try DemoReader(profile: profile).usage(for: service.id) }
                        catch { failed = true }
                    }.accessibilityIdentifier("measure")
                }
            }
            if case .ready(let value) = store.phase, value.canReadLogs {
                Section {
                    NavigationLink {
                        ContainerLog(profile: profile, id: service.id)
                    } label: { Label("Logs", systemImage: "text.alignleft") }
                    .accessibilityIdentifier("logs")
                }
            }
        }
        .navigationTitle(service.name)
    }
}

private struct ContainerLog: View {
    let profile: DemoProfile
    let id: String
    @State private var query = ""
    @State private var lines: [LogLine] = []
    @State private var error: ReadFailure?
    @State private var loaded = false

    private var filtered: [LogLine] {
        query.isEmpty ? lines : lines.filter { $0.message.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        List {
            if let error {
                if error == .denied { Text("This profile lacks the required read permissions.") }
                else { Text("This section could not be loaded.") }
            } else if !loaded {
                ProgressView()
            } else if filtered.isEmpty {
                Text("No entries")
            } else {
                ForEach(Array(filtered.enumerated()), id: \.offset) { _, line in
                    VStack(alignment: .leading, spacing: 5) {
                        Text(verbatim: line.timestamp).font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: line.message).font(.system(.body, design: .monospaced))
                    }
                }
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle("Logs")
        .task {
            do { lines = try DemoReader(profile: profile).logs(for: id) }
            catch { self.error = error as? ReadFailure ?? .invalid }
            loaded = true
        }
    }
}
