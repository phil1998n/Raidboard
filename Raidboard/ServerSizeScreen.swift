// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct ServerSizeScreen: View {
    let detail: ServerDetail
    let item: Overview.Service
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ServerDetailHeader(title: "Storage use", closeID: "closeServerSizes", close: close)
            List {
                Section {
                    Text(verbatim: item.name).font(.headline)
                    if let image = item.image { Text(verbatim: image).font(.callout.monospaced()) }
                }
                Section("Storage") {
                    switch detail.usage {
                    case nil:
                        ProgressView("Checking storage use…").accessibilityIdentifier("serverMeasuring")
                    case .failure:
                        Text("This section could not be loaded.")
                    case .success(let size):
                        amount("Root filesystem", size.sizeRootFs, id: "serverRootSize")
                        amount("Writable layer", size.sizeRw, id: "serverWritableSize")
                        amount("Log size", size.sizeLog, id: "serverLogSize")
                    }
                }
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .privacySensitive()
    }

    private func amount(_ label: LocalizedStringKey, _ count: ByteCount?, id: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(verbatim: count.map { bytes($0.value) } ?? String(localized: "Unavailable"))
                .monospacedDigit().foregroundStyle(.secondary)
                .accessibilityIdentifier(id)
        }
        .accessibilityElement(children: .contain)
    }
}
