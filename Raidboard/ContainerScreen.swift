// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

struct ContainerScreen: View {
    let value: Overview
    let profile: DemoProfile
    let store: OverviewStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage private var saved: Data
    @State private var query = ""
    @State private var filter = ContainerCatalog.Filter.all
    @FocusState private var searching: Bool

    init(value: Overview, profile: DemoProfile, store: OverviewStore) {
        self.value = value
        self.profile = profile
        self.store = store
        _saved = AppStorage(wrappedValue: Data(), "pins." + profile.rawValue)
    }

    private var pins: Set<String> { (try? JSONDecoder().decode(Set<String>.self, from: saved)) ?? [] }

    private func pinned(_ id: String, scope: ContainerUpdates.Scope?) -> Binding<Bool> {
        Binding(get: { pins.contains(id) }, set: { enabled in
            guard let scope, scope == store.containerScope,
                  scope.services.contains(where: { $0.id == id }) else { return }
            var selected = pins
            if enabled { selected.insert(id) } else { selected.remove(id) }
            if let data = try? JSONEncoder().encode(selected) { saved = data }
        })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !value.canReadContainers {
                    Text("This profile lacks the required read permissions.")
                } else if value.serviceFailure != nil || !value.dockerAvailable {
                    Text("Services could not be loaded.")
                } else if value.containers.isEmpty {
                    Text("No entries")
                } else {
                    let catalog = ContainerCatalog(value.containers.map(store.updates.display),
                                                   pins: pins, query: query, filter: filter)
                    RunningCount(services: value.containers)
                    searchBar
                    if !catalog.searching {
                        if !catalog.updates.isEmpty { updateCard(catalog.updates) }
                        if let scope = store.containerScope {
                            controls(scope)
                        }
                    }
                    if catalog.empty {
                        Label("No container matches.", systemImage: "magnifyingglass")
                            .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.raidCard, in: .rect(cornerRadius: 24))
                    }
                    rows("Pinned", catalog.pinned)
                    rows("Running containers", catalog.running)
                    rows("Stopped", catalog.stopped)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.bottom, 24)
            .buttonStyle(.plain)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Color.raidBackground)
        .navigationTitle("Containers")
        .navigationDestination(for: String.self) { id in
            if let item = value.containers.first(where: { $0.id == id }) {
                ContainerDetail(service: item, profile: profile, store: store,
                                pinned: pinned(id, scope: store.containerScope))
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").imageScale(.small).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("Search containers", text: $query)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .submitLabel(.search).focused($searching).onSubmit { searching = false }
                .accessibilityIdentifier("containerSearch")
            if !query.isEmpty {
                Button { query = ""; searching = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("Clear search").accessibilityIdentifier("clearContainerSearch")
            }
            Menu {
                ForEach(ContainerCatalog.Filter.allCases) { option in
                    Button {
                        filter = option
                        searching = false
                    } label: {
                        Label(option.label, systemImage: option == filter ? "checkmark" : "line.3.horizontal.decrease")
                    }
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(filter == .all ? Color.raidCard : Color.ink)
                    .frame(width: 46, height: 46)
                    .background(filter == .all ? Color.primary : Color.raidOrange, in: Circle())
            }
            .accessibilityLabel("Filter")
            .accessibilityValue(Text(verbatim: filter.label))
            .accessibilityIdentifier("containerFilter")
        }
        .padding(6).padding(.leading, 14)
        .background(Color.raidCard, in: Capsule())
    }

    private func updateCard(_ updates: [Overview.Service]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    if updates.count == 1 { Text("1 update ready").font(.title3.bold()) }
                    else { Text("\(updates.count) updates ready").font(.title3.bold()) }
                    Group {
                        if updates.count == 1 { Text(verbatim: updates[0].name) }
                        else if updates.count == 2 { Text("\(updates[0].name) and \(updates[1].name)") }
                        else { Text("\(updates[0].name) and \(updates.count - 1) more") }
                    }.font(.subheadline.weight(.medium))
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack(spacing: -10) {
                    ForEach(updates.prefix(3)) { item in
                        ContainerIcon(item: item, circle: true)
                            .overlay { Circle().stroke(Color.raidOrange, lineWidth: 3) }
                    }
                }
            }
            if let scope = store.containerScope {
                Button {
                    store.beginUpdate(updates.count == 1 ? .one(updates[0].id) : .all, from: scope)
                } label: {
                    HStack(spacing: 10) {
                        Text(updates.count == 1 ? "Update now" : "Update all")
                            .font(.body.weight(.medium))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, typeSize.isAccessibilitySize ? 10 : 42)
                            .frame(maxWidth: .infinity)
                        Image(systemName: "arrow.down.to.line").foregroundStyle(Color.ink)
                            .frame(width: 42, height: 42).background(.white, in: Circle())
                    }
                    .foregroundStyle(.white).padding(6)
                    .background(Color.ink, in: Capsule()).contentShape(Capsule())
                }
                .accessibilityIdentifier("updateAll")
            }
        }
        .foregroundStyle(Color.ink)
        .padding(18)
        .background(Color.raidOrange, in: .rect(cornerRadius: 30))
    }

    @ViewBuilder private func controls(_ scope: ContainerUpdates.Scope) -> some View {
        VStack(spacing: 8) {
            Button { store.beginUpdate(.check, from: scope) } label: {
                Label("Check for updates", systemImage: "arrow.clockwise")
                    .foregroundStyle(.primary)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 46)
                    .background(Color.raidCard, in: Capsule())
            }.accessibilityIdentifier("checkUpdates")
            if store.updates.checked {
                Text("Sample data checked").accessibilityIdentifier("updateChecked")
            }
            if !store.updates.applied.isEmpty {
                Text("Update simulation complete").accessibilityIdentifier("updatesCompleted")
                Button("Reset simulation") { store.resetUpdates(from: scope) }
                    .foregroundStyle(.primary).frame(minHeight: 44)
                    .accessibilityIdentifier("resetUpdates")
            } else {
                Text("Offline simulation")
            }
        }
        .frame(maxWidth: .infinity)
        .font(.footnote).foregroundStyle(.secondary)
    }

    @ViewBuilder private func rows(_ title: LocalizedStringKey, _ services: [Overview.Service]) -> some View {
        if !services.isEmpty {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            ForEach(services) { item in
                NavigationLink(value: item.id) {
                    HStack(spacing: 12) {
                        ContainerIcon(item: item, circle: false)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: item.name).font(.headline)
                            HStack {
                                switch item.state {
                                case .running: Text("Running")
                                case .paused: Text("Paused")
                                case .stopped: Text("Stopped")
                                case .crashed: Text("Crashed")
                                case .unknown: Text("Unknown")
                                }
                                if item.update { Text("Update available").bold() }
                            }
                            .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        if pins.contains(item.id) { Image(systemName: "pin.fill").font(.caption) }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 50)
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("container-" + item.name)
            }
        }
    }
}

struct ContainerIcon: View {
    let item: Overview.Service
    let circle: Bool

    var machine = false

    var body: some View {
        let active = (!machine && circle) || item.running || item.state == .paused
        let brand = ServiceBrand.find(item.name, image: item.image, system: machine)
        let rgb = brand?.rgb ?? 0x44608C
        let tint = Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                         blue: Double(rgb & 255) / 255)
        let size: CGFloat = machine ? 60 : (circle ? 46 : 50)
        ZStack {
            RoundedRectangle(cornerRadius: circle ? size / 2 : 17).fill(active ? tint : (machine ? Color.raidSoft : .raidCard))
            if let brand {
                Image("Container_" + brand.name).resizable().scaledToFit().frame(width: size * 0.52)
            } else {
                Text(verbatim: item.name.prefix(1).uppercased()).font(.title3.bold())
            }
        }
        .foregroundStyle(active ? Color.white : .secondary)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct ContainerUpdatePanel: View {
    let store: OverviewStore
    let job: ContainerUpdates.Job
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var lifecycle

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Label("Offline simulation", systemImage: "play.rectangle")
                    Text("Only the demo changes. No software will be installed.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    LabeledContent("Profile", value: DemoProfile.tower.name)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Profile")
                        .accessibilityValue(Text(verbatim: DemoProfile.tower.name))
                        .accessibilityIdentifier("updateProfile")
                }
                if !job.targets.isEmpty {
                    Section {
                        ForEach(job.targets) { item in
                            HStack {
                                ContainerIcon(item: item, circle: false)
                                Text(verbatim: item.name)
                            }
                        }
                    }
                }
                Section {
                    if store.updates.running {
                        HStack {
                            if job.action == .check {
                                Image(systemName: "arrow.clockwise")
                                    .foregroundStyle(.tint)
                                    .symbolEffect(.rotate, options: .repeating, isActive: !reduceMotion)
                                    .accessibilityLabel("Checking for updates…")
                                    .accessibilityIdentifier("updateCheckArrow")
                            } else {
                                ProgressView()
                            }
                            Text(job.action == .check ? "Checking for updates…" : "Updating…")
                                .accessibilityIdentifier("updateProgress")
                        }
                    } else {
                        Button("Confirm simulation") {
                            guard lifecycle == .active else { return }
                            store.confirmUpdate(job)
                        }.accessibilityIdentifier("confirmUpdates")
                    }
                    Button("Cancel", role: .cancel) { store.cancelUpdate(job) }
                        .accessibilityIdentifier("cancelUpdates")
                }
            }
            .navigationTitle("Containers")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task(id: store.updates.running) {
            guard store.updates.running else { return }
            do {
                try await Task.sleep(for: job.action == .check ? .milliseconds(2200) : .seconds(3))
                guard lifecycle == .active else { store.cancelUpdate(job); return }
                await store.finishUpdate(job)
            } catch { store.cancelUpdate(job) }
        }
        .coveredWhenInactive(also: job != store.updates.job || store.containerScope != job.scope)
    }
}
