// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// A separate local view with no transport, credential or dashboard actions.
struct LastReadScreen: View {
    private enum Action: Equatable {
        case load(UUID)
        case remove(LastRead)
    }

    let archive: any ReadingArchive
    @State private var preview: ReadingPreview
    @State private var action = Action.load(UUID())
    @State private var removal: LastRead?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var lifecycle

    init(target: ReadingTarget, archive: any ReadingArchive) {
        self.archive = archive
        _preview = State(initialValue: ReadingPreview(target))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button { preview.close(); dismiss() } label: {
                    Label("Close", systemImage: "xmark")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .background(.background, in: Circle())
                }.accessibilityIdentifier("closeLastRead")
                Spacer(minLength: 0)
                Text("Saved overview").font(.headline).multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button(role: .destructive) { removal = preview.record } label: {
                    Label("Remove saved overview", systemImage: "trash")
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .background(.background, in: Circle())
                }
                .disabled(preview.record == nil)
                .opacity(preview.record == nil ? 0 : 1)
                .accessibilityIdentifier("removeLastRead")
            }
            .padding(.horizontal, 16).padding(.top, 12)
            List {
                if preview.loading {
                    ProgressView()
                } else if let problem = preview.issue {
                    Text(problem.message).foregroundStyle(.red)
                    Button("Try again") { action = .load(UUID()) }
                } else if let record = preview.record {
                    header(record)
                    SavedNumbers(record: record)
                } else {
                    ContentUnavailableView {
                        Label("No saved readings", systemImage: "clock")
                            .accessibilityIdentifier("noLastRead")
                    } description: {
                        Text("A successful read with this profile saves a summary for this address.")
                    }
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .alert("Remove saved overview?", isPresented: Binding(get: { removal != nil },
                set: { if !$0 { removal = nil } }), presenting: removal) { record in
            Button("Remove", role: .destructive) {
                guard lifecycle == .active, preview.record == record else { return }
                action = .remove(record)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Only the readings for this address will be removed. The profile and keys stay on this device.")
        }
        .task(id: action) { [action] in
            guard lifecycle == .active, !Task.isCancelled else { return }
            switch action {
            case .load: await preview.load(archive)
            case .remove(let record): await preview.remove(record, from: archive)
            }
        }
        .privacySensitive()
        .coveredWhenInactive()
        .onChange(of: lifecycle) { _, state in
            if state == .background { removal = nil; preview.close() }
        }
        .onDisappear { preview.close() }
    }

    private func header(_ record: LastRead) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("Offline · Unconfirmed", systemImage: "clock.badge.exclamationmark")
                    .font(.subheadline.bold()).accessibilityIdentifier("lastReadUnconfirmed")
                Text(verbatim: preview.target.server.name).font(.title2.bold())
                Text(verbatim: preview.target.origin)
                    .font(.callout.monospaced()).accessibilityIdentifier("lastReadOrigin")
                Text(record.captured, format: .dateTime.day().month().year().hour().minute().second())
                    .font(.subheadline).accessibilityIdentifier("lastReadDate")
                if record.captured.timeIntervalSince(record.earliest) >= 1 {
                    LabeledContent("Oldest reading") {
                        Text(record.earliest, format: .dateTime.day().month().hour().minute().second())
                    }.font(.caption)
                }
            }.padding(.vertical, 4)
        } footer: {
            Text("These readings may be outdated. This view does not contact the server.")
        }
    }

}

struct SavedNumbers: View {
    let record: LastRead

    var body: some View {
        Section("Array") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Free in the array").font(.subheadline)
                Text(verbatim: storageBytes(record.free)).font(.largeTitle.bold())
                    .accessibilityIdentifier("lastReadFree")
                if let total = record.capacity, let used = record.used {
                    Meter(used: used, total: total)
                    Usage(used: used, total: total)
                } else {
                    LabeledContent("Used space", value: String(localized: "Unavailable"))
                }
            }.padding(.vertical, 5)
        }
        Section("System") {
            if let cpu = record.cpu {
                LabeledContent("CPU", value: (cpu / 100).formatted(.percent.precision(.fractionLength(0...1))))
            }
            if let total = record.memoryTotal, let available = record.memoryAvailable {
                LabeledContent("RAM", value: bytes(total - available) + " / " + bytes(total))
            }
            if let temperature = record.temperature {
                LabeledContent("Temperature", value: temperature.formatted(.number.precision(.fractionLength(0...1))) + " °C")
            }
            if let battery = record.battery {
                LabeledContent("UPS battery", value: (Double(battery) / 100).formatted(.percent))
            }
            if let count = record.interfaces { LabeledContent("Network interfaces", value: count.formatted()) }
            if let count = record.shares { LabeledContent("Shares", value: count.formatted()) }
            if let count = record.containers {
                LabeledContent("Containers") { Text("\(count.running) of \(count.total) running") }
            }
            if let count = record.machines {
                LabeledContent("VMs") { Text("\(count.running) of \(count.total) running") }
            }
        }
    }
}
