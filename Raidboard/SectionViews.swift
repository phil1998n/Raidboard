// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct SectionRows<Row: Identifiable & Equatable & Sendable, Content: View>: View {
    let section: ReadSection<Row>
    @ViewBuilder let content: (Row) -> Content

    var body: some View {
        switch section {
        case .unavailable(.denied):
            Label("This profile lacks the required read permissions.", systemImage: "lock")
        case .unavailable:
            Label("This section could not be loaded.", systemImage: "exclamationmark.triangle")
        case .loaded(let rows):
            if rows.isEmpty { Text("No entries").foregroundStyle(.secondary) }
            ForEach(rows) { row in content(row) }
        }
    }
}

struct ShareList: View {
    let origin: DashboardOrigin
    let shares: ReadSection<Share>

    var body: some View {
        Section("Shares") { ShareRows(origin: origin, shares: shares, inCard: false) }
    }
}

struct ShareRows: View {
    let origin: DashboardOrigin
    let shares: ReadSection<Share>
    let inCard: Bool

    var body: some View {
        SectionRows(section: shares) { share in
            ReadLink(origin: origin, page: .share(share.id)) {
                ShareDetail(origin: origin, share: share)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                        .frame(width: inCard ? 42 : nil, height: inCard ? 42 : nil)
                        .background(inCard ? Color.raidBackground : .clear, in: Circle())
                        .accessibilityHidden(true)
                    LabeledContent {
                        if let free = share.free {
                            Text("\(bytes(free)) free").font(.subheadline.bold()).foregroundStyle(.primary)
                        } else {
                            Text("Unavailable")
                        }
                    } label: { Text(verbatim: share.name).font(.headline) }
                }
                .frame(minHeight: inCard ? 52 : nil)
                .contentShape(Rectangle())
            }.accessibilityIdentifier("share-" + share.id)
        }
    }
}

struct AlertList: View {
    let origin: DashboardOrigin
    let value: Overview
    var selection: Binding<Bool>? = nil
    @State private var localArchive = false

    var body: some View {
        let archive = selection ?? $localArchive
        Picker("Alerts", selection: archive) {
            Text("Unread").tag(false)
            Text("Archive").tag(true)
        }
        .pickerStyle(.segmented)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())

        Section {
            SectionRows(section: archive.wrappedValue ? value.archived : value.unread) { item in
                ReadLink(origin: origin, page: .notice(item.id, archived: archive.wrappedValue)) {
                    NoticeDetail(origin: origin, item: item)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: item.title).font(.headline)
                            Text(verbatim: item.subject).foregroundStyle(.secondary)
                        }
                    } icon: {
                        if item.importance == "INFO" { Image(systemName: "info.circle") }
                        else { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.raidOrange) }
                    }
                }.accessibilityIdentifier("notice-" + item.id)
            }
        }
    }
}

struct ShareDetail: View {
    let origin: DashboardOrigin
    let share: Share

    var body: some View {
        List {
            Section(origin.sectionTitle) {
                LabeledContent("Used space", value: share.used.map(bytes) ?? String(localized: "Unavailable"))
                    .accessibilityIdentifier("usedShare")
                LabeledContent("Free space", value: share.free.map(bytes) ?? String(localized: "Unavailable"))
                if let cache = share.cache {
                    LabeledContent("Uses cache") {
                        if cache { Text("Yes") } else { Text("No") }
                    }
                }
            }
            if origin == .demo(.tower), share.id == "s3", share.rawName == "media" {
                SampleFilesButton()
            }
        }.navigationTitle(share.name)
    }
}

struct NoticeDetail: View {
    let origin: DashboardOrigin
    let item: Notice

    var body: some View {
        List {
            Section(origin.sectionTitle) {
                Text(verbatim: item.subject).font(.headline)
                Text(verbatim: item.description).accessibilityIdentifier("noticeBody")
                if let date = item.date { Text(date, format: .dateTime.day().month().year().hour().minute()) }
            }
        }.navigationTitle(item.title)
    }
}
