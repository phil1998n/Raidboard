// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// Everything Docker still has of one container: live, searchable and as a file.
struct LogScreen: View {
    let model: any LogModel
    let name: String
    let server: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.stage == .open { OpenLog(model: model) }
                else { SSHSteps(model: model, server: server, leave: { dismiss() }) }
            }
            .navigationTitle(Text(verbatim: name)).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolClose { dismiss() } }
        }
    }
}

private struct OpenLog: View {
    let model: any LogModel
    @State private var query = ""
    @State private var problems = false
    @State private var atEnd = true
    @State private var saved: SavedLog?
    @State private var incomplete = false
    @State private var failed = false

    private var wanted: String { query.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        let wanted = wanted
        let shown = wanted.isEmpty && !problems ? model.entries : model.entries.filter {
            (!problems || $0.level != .normal) && (wanted.isEmpty || $0.text.localizedCaseInsensitiveContains(wanted))
        }
        VStack(spacing: 12) {
            VStack(spacing: 12) {
                search
                Picker("Filter", selection: $problems) {
                    Text("All").tag(false)
                    Text("Warnings and errors").tag(true)
                }.pickerStyle(.segmented).accessibilityIdentifier("logFilter")
                HStack {
                    Text(model.ended ? "\(shown.count) lines, nothing more is coming" : "\(shown.count) lines")
                        .accessibilityIdentifier("logCount")
                    Spacer()
                    if model.ended {
                        Button("Connect again") { model.connect() }.foregroundStyle(Color.raidText)
                            .accessibilityIdentifier("sshReconnect")
                    }
                }.font(.raidSmall).foregroundStyle(Color.raidMuted)
                if incomplete || failed {
                    Text(failed ? "The log could not be saved." : "The server did not deliver everything. The file only holds the lines shown here.")
                        .font(.raidSmall).foregroundStyle(Color.raidBad).frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("logIncomplete")
                }
            }.padding(.horizontal, Gutter.page)
            lines(shown, wanted)
        }
        .padding(.top, 8)
        .background(Color.raidBackground)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if let bytes = model.saving {
                    HStack(spacing: 8) {
                        if bytes > 0 { Text(verbatim: DockerStats.bytes(bytes)).font(.raidSmall).monospacedDigit() }
                        ProgressView()
                    }.accessibilityElement(children: .combine).accessibilityIdentifier("logSaving")
                } else {
                    Button(action: save) { Image(systemName: "square.and.arrow.down") }
                        .disabled(model.entries.isEmpty)
                        .accessibilityLabel("Save full log").accessibilityIdentifier("logSave")
                }
            }
        }
        .sheet(item: $saved) { ShareSheet(files: [$0.file]).presentationDetents([.medium, .large]) }
    }

    private func save() {
        incomplete = false
        failed = false
        Task {
            let result = await model.save()
            guard model.stage == .open else { return }
            failed = result == nil
            incomplete = result?.complete == false
            saved = result
        }
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.raidMuted).accessibilityHidden(true)
            TextField("Search logs", text: $query).font(.raidBody)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                .accessibilityIdentifier("logSearch")
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44) }
                    .foregroundStyle(Color.raidMuted).accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 20).padding(.trailing, 6).frame(minHeight: 52)
        .background(Color.raidCard, in: Capsule())
    }

    /// Starts at the newest line. New ones only pull along who is at the end.
    private func lines(_ shown: [LogEntry], _ wanted: String) -> some View {
        ScrollViewReader { scroll in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 7) {
                ForEach(shown) { Row(entry: $0, wanted: wanted).equatable() }
            }
            .padding(.horizontal, Gutter.page).padding(.bottom, 24)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.top, for: .alignment)
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY >= $0.contentSize.height - 60 } action: { _, end in atEnd = end }
        .scrollDismissesKeyboard(.immediately)
        .overlay {
            if shown.isEmpty {
                Text(!model.entries.isEmpty ? "No line matches." : model.ended
                     ? "This container has not written anything to its log." : "No lines yet. New ones appear by themselves.")
                    .font(.raidBody).foregroundStyle(Color.raidMuted).multilineTextAlignment(.center)
                    .padding(Gutter.page).accessibilityIdentifier("logEmpty")
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if !atEnd, !shown.isEmpty {
                Button { if let last = shown.last { scroll.scrollTo(last.id, anchor: .bottom) } } label: {
                    RoundLabel(symbol: "chevron.down", fill: .raidOrange, tint: .ink)
                }
                .buttonStyle(.raid).accessibilityLabel("To the newest lines").accessibilityIdentifier("logNewest").padding(Gutter.page)
            }
        }
        }
        .id("\(problems) \(wanted)")
    }

    private struct Row: View, Equatable {
        let entry: LogEntry
        let wanted: String

        private var text: AttributedString {
            var result = AttributedString()
            if let at = entry.at {
                let today = Calendar.current.isDateInToday(at)
                result = AttributedString(at.formatted(date: today ? .omitted : .numeric, time: .standard) + "  ")
                result.foregroundColor = .raidMuted
            }
            var line = AttributedString(entry.text)
            var start = line.startIndex
            while !wanted.isEmpty, let found = line[start...].range(of: wanted, options: .caseInsensitive), !found.isEmpty {
                line[found].backgroundColor = .raidOrange
                line[found].foregroundColor = .ink
                start = found.upperBound
            }
            return result + line
        }

        var body: some View {
            Text(text).font(.system(.footnote, design: .monospaced))
                .foregroundStyle(entry.level == .error ? Color.raidBad : entry.level == .warning ? .raidWarning : .raidText)
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("logLine")
        }
    }
}

/// Only the way to the connection. The values then appear on the pages.
struct UsageScreen: View {
    let model: any UsageModel
    let server: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            SSHSteps(model: model, server: server, leave: { dismiss() })
                .navigationTitle("CPU and RAM").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolClose { dismiss() } }
        }
        .onChange(of: model.stage, initial: true) { _, stage in if stage == .open { dismiss() } }
    }
}
