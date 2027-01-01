// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct ServerLogScreen: View {
    let detail: ServerDetail
    let item: Overview.Service
    let refresh: () -> Task<Void, Never>?
    let close: () -> Void
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            ServerDetailHeader(title: "Logs", closeID: "closeServerLogs", close: close)
            Text(verbatim: item.name).font(.headline)
                .lineLimit(2).truncationMode(.middle).padding(.horizontal)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search logs", text: $query)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                    .submitLabel(.search).accessibilityIdentifier("serverLogSearch")
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Label("Clear search", systemImage: "xmark.circle.fill")
                            .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    }
                }
            }
            .padding(.horizontal, 12).frame(minHeight: 48)
            .background(.background, in: RoundedRectangle(cornerRadius: 14))
            .padding(.horizontal, 20).padding(.top, 12)
            List {
                switch detail.logs {
                case nil:
                    ProgressView("Checking access…").accessibilityIdentifier("serverLogLoading")
                case .failure:
                    Text("This section could not be loaded.")
                    Button("Try again") { _ = refresh() }.accessibilityIdentifier("retryServerLogs")
                case .success(let lines):
                    let matches = query.isEmpty ? lines : lines.filter { $0.message.localizedCaseInsensitiveContains(query) }
                    Section {
                        if lines.isEmpty { Text("No entries") }
                        else if matches.isEmpty { Text("No matching entries") }
                        ForEach(Array(matches.enumerated()), id: \.offset) { index, line in
                            VStack(alignment: .leading, spacing: 5) {
                                Text(verbatim: line.timestamp).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                Text(verbatim: line.message).font(.system(.body, design: .monospaced))
                                    .fixedSize(horizontal: false, vertical: true)
                                    .accessibilityIdentifier("serverLogLine-\(index)")
                            }.padding(.vertical, 4)
                        }
                    } header: {
                        Text("Newest first · Updates every 5 seconds").textCase(nil)
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .privacySensitive()
        // Restart the delay only after a successful page. A failed read
        // requires a tap. An old sheet cannot schedule work for a new one.
        .task(id: detail.logRevision) {
            guard case .success = detail.logs else { return }
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            guard !Task.isCancelled else { return }
            _ = refresh()
        }
        .onDisappear { query = "" }
    }
}
