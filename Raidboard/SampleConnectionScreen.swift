// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct SampleConnectionScreen: View {
    @Environment(\.scenePhase) private var lifecycle
    @State private var check: SampleConnection
    @State private var probe: SampleConnection.Probe?
    @State private var snapshot: Overview?
    @State private var changed: Set<SampleConnection.Endpoint> = []
    @State private var networkB = false
    @State private var failed = false

    init(profile: DemoProfile) {
        _check = State(initialValue: SampleConnection(profile: profile))
    }

    var body: some View {
        List {
            Section {
                Picker("Route", selection: Binding(
                    get: { check.endpoint },
                    set: { route in
                        guard check.endpoint != route else { return }
                        reset()
                        check.select(route)
                    }
                )) {
                    Text("Local").tag(SampleConnection.Endpoint.local)
                    Text("Remote").tag(SampleConnection.Endpoint.remote)
                }.pickerStyle(.segmented)
                LabeledContent("Profile", value: check.displayName)
                LabeledContent("Network", value: networkB ? "Demo B" : "Demo A")
                result
                Button("Check sample", systemImage: "checkmark.shield") {
                    guard lifecycle == .active else { return }
                    snapshot = nil
                    failed = false
                    probe = check.begin()
                }.accessibilityIdentifier("checkSample")
            } header: {
                Text("Offline simulation")
            } footer: {
                Text("This exercise uses sample data. No network connection is made.")
            }
            Section {
                Button("Change network", systemImage: "arrow.triangle.swap") {
                    reset()
                    check.changeNetwork()
                    networkB.toggle()
                }.accessibilityIdentifier("changeSampleNetwork")
                if changed.contains(check.endpoint) {
                    Button("Restore example", systemImage: "arrow.counterclockwise") {
                        reset()
                        changed.remove(check.endpoint)
                    }.accessibilityIdentifier("restoreSample")
                } else {
                    Button("Replace certificate", systemImage: "doc.text") {
                        reset()
                        changed.insert(check.endpoint)
                    }.accessibilityIdentifier("replaceSampleCertificate")
                }
            }
        }
        .navigationTitle("Connection check")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: lifecycle) { _, state in
            if state != .active { reset() }
        }
        .onDisappear { reset() }
        .task(id: probe) { [request = probe] in
            guard let request, lifecycle == .active, !Task.isCancelled else { return }
            do {
                let reader = DemoReader(profile: check.profile)
                var observation = try request.observation(using: reader)
                if changed.contains(check.endpoint) { observation.certificate = .replacement }
                guard check.complete(request, with: observation) else { return }
                let value = try await reader.read()
                guard !Task.isCancelled, check.accepts(request), lifecycle == .active else { return }
                snapshot = value
            } catch {
                guard !Task.isCancelled, probe == request else { return }
                reset()
                failed = true
            }
        }
    }

    private func reset() {
        check.invalidate()
        snapshot = nil
        probe = nil
        failed = false
    }

    @ViewBuilder private var result: some View {
        switch check.status {
        case .unchecked:
            if failed { Text("This section could not be loaded.") }
            else { Text("Check required").foregroundStyle(.secondary) }
        case .checking: ProgressView()
        case .verified:
            if let snapshot, let probe, check.accepts(probe) {
                Text(verbatim: String(localized: "Free space") + " · " + storageBytes(snapshot.free))
                    .accessibilityIdentifier("checkedReading")
            } else { ProgressView() }
        case .blocked(.certificateChanged):
            Text("Certificate changed. The sample reading is blocked.")
                .foregroundStyle(.red)
                .accessibilityIdentifier("changedCertificate")
        case .blocked(.denied): Text("This profile lacks the required read permissions.")
        case .blocked(.identity): Text("The response belongs to a different server.")
        case .blocked: Text("This section could not be loaded.")
        }
    }
}
