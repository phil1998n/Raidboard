// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct ContainerUsage: Decodable, Sendable {
    let id: String
    let sizeRootFs, sizeRw, sizeLog: ByteCount?
}

struct LogLine: Decodable, Sendable {
    let timestamp: String?
    let message: String
}

private struct Sizes: Decodable {
    let docker: Docker
    struct Docker: Decodable { let containers: [ContainerUsage] }
}

private struct LogFixtures: Decodable {
    // One response per synthetic container, keyed locally. No untrusted file paths.
    let byContainer: [String: Page]
    struct Page: Decodable {
        let docker: Docker
        struct Docker: Decodable {
            let logs: Logs
            struct Logs: Decodable { let containerId: String; let lines: [LogLine] }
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
        let sizes: Sizes = try response(.sizes)
        let matches = sizes.docker.containers.filter { $0.id == id }
        guard matches.count == 1, let size = matches.first else { throw ReadFailure.invalid }
        return size
    }

    func logs(for id: String) throws -> [LogLine] {
        try checkContainer(id, requiresLogs: true)
        let fixture: LogFixtures = try response(.logs)
        guard let log = fixture.byContainer[id]?.docker.logs, log.containerId == id else {
            throw ReadFailure.identity
        }
        return log.lines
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
                        if let time = line.timestamp { Text(verbatim: time).font(.caption).foregroundStyle(.secondary) }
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
