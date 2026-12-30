// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

extension OverviewStore {
    var sampleScope: SampleVolume.Scope? {
        guard canAccess, case .ready(let value) = phase else { return nil }
        return SampleVolume.Scope(session: sessionID, profile: .tower, value: value)
    }
}

@Observable @MainActor
private final class FilePractice: Identifiable {
    let scope: SampleVolume.Scope
    enum Route: Hashable {
        case item(SampleVolume.Path, UUID)
        case move(SampleVolume.Path, UUID)
        case trash
    }

    enum Drive: String, CaseIterable {
        case media, backup = "Backup"
        var other: Self { self == .media ? .backup : .media }
    }

    struct Destination: Hashable {
        let drive: Drive
        let folder: SampleVolume.Folder
        var title: String { ([drive.rawValue] + folder.path).joined(separator: " / ") }
    }

    private var other: SampleVolume
    private(set) var drive = Drive.media
    private(set) var completion: String?

    func select(_ disk: Drive, scope: SampleVolume.Scope?) {
        guard !ended, self.scope == scope, routes.isEmpty, drive != disk else { return }
        volume.cancelAll()
        other.cancelAll()
        let previous = volume
        volume = other
        other = previous
        drive = disk
        completion = nil
    }

    func destinations(for path: SampleVolume.Path) -> [Destination] {
        guard !ended else { return [] }
        var local = volume
        var remote = other
        return local.folders(scope: scope).filter { !$0.path.starts(with: path) }
            .map { Destination(drive: drive, folder: $0) }
            + remote.folders(scope: scope).map { Destination(drive: drive.other, folder: $0) }
    }

    func relocate(_ path: SampleVolume.Path, revision: UUID, to target: Destination, name: String,
                  scope: SampleVolume.Scope?) throws -> UUID? {
        guard !ended else { throw SampleVolume.Failure.denied }
        completion = nil
        if target.drive == drive {
            try volume.move(path, revision: revision, to: target.folder, name: name, scope: scope)
            routes.removeAll()
            return nil
        }
        return try volume.startTransfer(path, revision: revision, to: target.folder, name: name,
                                        destination: other, scope: scope)
    }

    func publish(_ id: UUID, scope: SampleVolume.Scope?) throws {
        guard !ended else { throw SampleVolume.Failure.denied }
        let path = try volume.finishTransfer(id, into: &other, scope: scope)
        routes.removeAll()
        completion = ([drive.other.rawValue] + path).joined(separator: " / ")
    }

    var routes = [Route]() {
        didSet { if !routes.isEmpty { completion = nil } }
    }
    private var volume: SampleVolume
    private(set) var ended = false

    init(scope: SampleVolume.Scope) throws {
        self.scope = scope
        volume = try SampleVolume.sample(scope: scope)
        other = try SampleVolume(scope: scope, entries: [], capacity: 1_048_576)
    }

    // Render a value snapshot. Scoped mutations always run against the current volume.
    func files(in path: SampleVolume.Path) -> [SampleVolume.Entry] {
        var snapshot = volume
        return ended ? [] : snapshot.list(in: path, scope: scope)
    }

    func item(_ path: SampleVolume.Path, location: UUID) -> SampleVolume.Entry? {
        var snapshot = volume
        guard !ended, let entry = snapshot.entry(at: path, scope: scope), entry.locationID == location else { return nil }
        return entry
    }

    var trash: [SampleVolume.TrashItem] {
        var snapshot = volume
        return ended ? [] : snapshot.trash(scope: scope)
    }

    func close() {
        ended = true
        volume.cancelAll()
        other.cancelAll()
    }

    func create(_ name: String, in path: SampleVolume.Path, parent: UUID?, scope: SampleVolume.Scope?) throws {
        guard !ended, path.isEmpty || volume.entry(at: path, scope: scope)?.id == parent else {
            throw SampleVolume.Failure.changed
        }
        try volume.createFolder(name, in: path, scope: scope)
        completion = nil
    }

    func prepare(_ change: SampleVolume.Change, scope: SampleVolume.Scope?) throws -> UUID {
        guard !ended else { throw SampleVolume.Failure.denied }
        return try volume.prepare(change, scope: scope)
    }

    func confirm(_ token: UUID, scope: SampleVolume.Scope?) throws {
        guard !ended else { throw SampleVolume.Failure.denied }
        try volume.confirm(token, scope: scope)
    }

    func cancelChange(_ token: UUID) { volume.cancelChange(token) }

    func restore(_ id: UUID, scope: SampleVolume.Scope?) throws -> SampleVolume.Path {
        guard !ended else { throw SampleVolume.Failure.denied }
        return try volume.restore(id, scope: scope)
    }

    func start(_ entry: SampleVolume.Entry, scope: SampleVolume.Scope?) throws -> UUID {
        guard !ended, let target = entry.copyName else { throw SampleVolume.Failure.denied }
        return try volume.enqueue(entry.name, to: target, scope: scope, expected: entry.bytes.count, revision: entry.id)
    }

    func cancel(_ id: UUID) { volume.cancel(id) }

    func step(_ id: UUID, scope: SampleVolume.Scope?, count: Int) throws -> Int {
        guard !ended else { throw SampleVolume.Failure.denied }
        try volume.advance(id, scope: scope, limit: count)
        return volume.stagedBytes
    }

    func finish(_ id: UUID, scope: SampleVolume.Scope?) throws {
        guard !ended else { throw SampleVolume.Failure.denied }
        try volume.finish(id, scope: scope)
    }
}

struct SampleFilesButton: View {
    var inManagement = false
    @Environment(OverviewStore.self) private var store
    @Environment(\.scenePhase) private var lifecycle
    @State private var practice: FilePractice?

    var body: some View {
        let scope = store.sampleScope
        Button {
            guard lifecycle == .active, let scope, scope == store.sampleScope else { return }
            practice = try? FilePractice(scope: scope)
        } label: {
            if inManagement {
                ManagementRow(title: "Sample files", subtitle: "Offline simulation", icon: "doc.on.doc")
            } else {
                Label("Sample files", systemImage: "doc.on.doc")
            }
        }
        .disabled(scope == nil)
        .accessibilityIdentifier("sampleFiles")
        .sheet(item: $practice) { panel in
            @Bindable var panel = panel
            NavigationStack(path: $panel.routes) {
                SampleDirectory(panel: panel, path: [], folder: nil)
                    .navigationTitle("Sample files")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("Close") { panel.close(); practice = nil }
                            .accessibilityIdentifier("closeFiles")
                    }
                    .navigationDestination(for: FilePractice.Route.self) { route in
                        switch route {
                        case .item(let path, let location):
                            if let entry = panel.item(path, location: location) {
                                if entry.isFolder {
                                    SampleDirectory(panel: panel, path: path, folder: entry)
                                        .navigationTitle(entry.name)
                                } else {
                                    SamplePreview(path: path, panel: panel, file: entry)
                                }
                            } else { Text("Unavailable") }
                        case .move(let path, let revision):
                            if let entry = panel.files(in: Array(path.dropLast())).first(where: { $0.id == revision }) {
                                SampleMoveScreen(panel: panel, path: path, entry: entry)
                            } else { Text("Unavailable") }
                        case .trash:
                            SampleTrash(panel: panel)
                        }
                    }
            }
            .coveredWhenInactive(also: panel.ended || store.sampleScope != panel.scope)
            .onDisappear { panel.close() }
        }
        .onChange(of: lifecycle) { _, state in
            if state != .active { practice?.close(); practice = nil }
        }
        .onChange(of: scope) { _, _ in practice?.close(); practice = nil }
    }
}

private struct SampleDirectory: View {
    let panel: FilePractice
    let path: SampleVolume.Path
    let folder: SampleVolume.Entry?
    @Environment(OverviewStore.self) private var store
    @Environment(\.scenePhase) private var lifecycle
    @State private var creating = false
    @State private var name = ""
    @State private var error: LocalizedStringKey?

    var body: some View {
        List {
            if path.isEmpty {
                Section {
                    Picker("Sample drive", selection: Binding(
                        get: { panel.drive },
                        set: { if lifecycle == .active { panel.select($0, scope: store.sampleScope) } }
                    )) {
                        ForEach(FilePractice.Drive.allCases, id: \.self) { disk in
                            Text(verbatim: disk.rawValue).tag(disk)
                        }
                    }.pickerStyle(.segmented)
                    if let target = panel.completion {
                        Text("Copy complete. Original kept.").accessibilityIdentifier("moveComplete")
                        HStack {
                            Text("Destination")
                            Spacer()
                            Text(verbatim: target).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section {
                let files = panel.files(in: path)
                if files.isEmpty { Text("No entries") }
                ForEach(files, id: \.locationID) { file in
                    NavigationLink(value: FilePractice.Route.item(path + [file.name], file.locationID)) {
                        if file.isFolder {
                            Label(file.name, systemImage: "folder")
                        } else {
                            LabeledContent {
                                Text(verbatim: bytes(Int64(file.bytes.count)))
                            } label: { Label(file.name, systemImage: "doc.text") }
                        }
                    }
                    .accessibilityIdentifier((file.isFolder ? "folder-" : "file-") + file.name)
                }
            } header: {
                Text(verbatim: (["Demo-Tower", panel.drive.rawValue] + path).joined(separator: " / ")).textCase(nil)
            }
            Section {
                Button("New folder", systemImage: "folder.badge.plus") {
                    name = ""
                    error = nil
                    creating = true
                }
                .accessibilityIdentifier("newFolder")
                .alert("New folder", isPresented: $creating) {
                    TextField("Name", text: $name).autocorrectionDisabled().textInputAutocapitalization(.never)
                    Button("Create") {
                        guard lifecycle == .active else { return }
                        do { try panel.create(name, in: path, parent: folder?.id, scope: store.sampleScope) }
                        catch SampleVolume.Failure.conflict { self.error = "That name is already in use." }
                        catch { self.error = "Could not create the folder. Check the name and try again." }
                    }
                    Button("Cancel", role: .cancel) {}
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                if let folder {
                    MoveLink(path: path, entry: folder)
                    SampleChangeButton(panel: panel, path: path, change: .move(path, folder.id))
                } else {
                    NavigationLink(value: FilePractice.Route.trash) {
                        Label("Trash", systemImage: "trash")
                            .badge(panel.trash.count)
                    }.accessibilityIdentifier("sampleTrash")
                }
            } footer: {
                Text("These files exist only in this simulation. Closing it discards all changes.")
            }
        }
        .onChange(of: panel.drive) { _, _ in
            error = nil
            name = ""
            creating = false
        }
        .onChange(of: panel.routes) { _, _ in error = nil }
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct MoveLink: View {
    let path: SampleVolume.Path
    let entry: SampleVolume.Entry

    var body: some View {
        NavigationLink(value: FilePractice.Route.move(path, entry.id)) {
            Label("Rename or move", systemImage: "folder.badge.gearshape")
        }
        .accessibilityIdentifier("moveItem")
    }
}

private struct SampleMoveScreen: View {
    let panel: FilePractice
    let path: SampleVolume.Path
    let entry: SampleVolume.Entry
    let choices: [FilePractice.Destination]
    @Environment(OverviewStore.self) private var store
    @Environment(\.scenePhase) private var lifecycle
    @State private var name = ""
    @State private var chosen: FilePractice.Destination?
    @State private var job: UUID?
    @State private var message: LocalizedStringKey?
    @FocusState private var editing: Bool

    init(panel: FilePractice, path: SampleVolume.Path, entry: SampleVolume.Entry) {
        self.panel = panel
        self.path = path
        self.entry = entry
        choices = panel.destinations(for: path)
    }

    private var destination: FilePractice.Destination? {
        chosen ?? choices.first { $0.drive == panel.drive && $0.folder.path == Array(path.dropLast()) }
    }

    var body: some View {
        List {
            Section {
                Text(verbatim: ([panel.drive.rawValue] + path).joined(separator: " / ")).font(.headline)
                HStack {
                    TextField("New name", text: $name)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .focused($editing)
                        .submitLabel(.done).onSubmit { editing = false }
                        .accessibilityIdentifier("moveName")
                    if !name.isEmpty {
                        Button("Clear name", systemImage: "xmark.circle.fill") { name = ""; editing = true }
                            .buttonStyle(.borderless).labelStyle(.iconOnly)
                            .accessibilityIdentifier("clearMoveName")
                    }
                }
                if let destination {
                    Menu {
                        ForEach(choices, id: \.self) { item in
                            Button {
                                message = nil
                                chosen = item
                            } label: {
                                Text(verbatim: item.title)
                            }
                        }
                    } label: {
                        LabeledContent("Destination", value: destination.title)
                    }
                    .accessibilityIdentifier("moveDestination")
                }
            } header: { Text("Offline simulation") } footer: {
                Text("Leave the name blank to keep the current name.")
            }
            .disabled(job != nil)
            if let destination {
                let copying = destination.drive != panel.drive
                Section {
                    if copying {
                        Label("Across drives, a copy is created. The original stays here.", systemImage: "doc.on.doc")
                            .font(.subheadline)
                            .accessibilityIdentifier("keepsOriginal")
                    }
                    if let id = job {
                        ProgressView("Preparing sample copy…")
                        Button("Cancel", role: .cancel) { cancel(id) }.accessibilityIdentifier("cancelMove")
                    } else {
                        Button(copying ? "Copy to other drive" : "Apply changes") { start(destination) }
                            .accessibilityIdentifier("applyMove")
                    }
                    if let message {
                        Text(message).font(.footnote).accessibilityIdentifier("moveError")
                    }
                }
            } else { Text("Unavailable") }
        }
        .navigationTitle("Rename or move")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: name) { _, _ in message = nil }
        .onDisappear { if let id = job { cancel(id) } }
        .task(id: job) { [id = job] in
            guard let id else { return }
            do {
                // Leave time to cancel the small, in-memory snapshot before publication.
                try await Task.sleep(for: .seconds(4))
                try Task.checkCancellation()
                guard lifecycle == .active, job == id else { cancel(id); return }
                try panel.publish(id, scope: store.sampleScope)
                job = nil
            } catch {
                panel.cancel(id)
                guard job == id else { return }
                job = nil
                message = feedback(error)
            }
        }
    }

    private func start(_ destination: FilePractice.Destination) {
        guard job == nil, lifecycle == .active else { return }
        editing = false
        message = nil
        do {
            job = try panel.relocate(path, revision: entry.id, to: destination,
                                     name: name.isEmpty ? entry.name : name, scope: store.sampleScope)
        } catch { message = feedback(error) }
    }

    private func cancel(_ id: UUID) {
        panel.cancel(id)
        guard job == id else { return }
        job = nil
        message = "Canceled"
    }

    private func feedback(_ error: Error) -> LocalizedStringKey {
        switch error as? SampleVolume.Failure {
        case .conflict: "That name is already in use."
        case .noSpace: "Not enough space on the destination drive."
        case .invalid: "Check the name and destination."
        default: "The item changed or is no longer available."
        }
    }
}

private struct SampleChangeButton: View {
    let panel: FilePractice
    let path: SampleVolume.Path
    let change: SampleVolume.Change
    var item: SampleVolume.TrashItem? = nil
    @Environment(OverviewStore.self) private var store
    @Environment(\.scenePhase) private var lifecycle
    @State private var token: UUID?
    @State private var showing = false
    @State private var failed = false

    private var erasing: Bool {
        if case .erase = change { return true }
        return false
    }

    var body: some View {
        let title: LocalizedStringKey = erasing ? "Delete permanently" : "Move to Trash"
        Button(role: .destructive) {
            guard lifecycle == .active else { return }
            failed = false
            do {
                token = try panel.prepare(change, scope: store.sampleScope)
                showing = true
            } catch { failed = true }
        } label: {
            Label(title, systemImage: erasing ? "trash.slash" : "trash")
        }
        .accessibilityIdentifier(erasing ? "erase-" + (item?.buttonID ?? "") : "trashEntry")
        .alert(title, isPresented: $showing) {
            Button(title, role: .destructive) {
                guard lifecycle == .active, let token else { cancel(); return }
                self.token = nil
                do {
                    try panel.confirm(token, scope: store.sampleScope)
                    if !erasing, !panel.routes.isEmpty { panel.routes.removeLast() }
                } catch { failed = true }
            }
            Button("Cancel", role: .cancel) { cancel() }
        } message: {
            let origin = (["Demo-Tower", panel.drive.rawValue] + path).joined(separator: " / ")
            Text(verbatim: origin + (item.map { "\n#\($0.number) · " + $0.summary } ?? ""))
        }
        .onDisappear { cancel() }
        if failed { Text("The item is no longer available.").font(.footnote) }
    }

    private func cancel() {
        if let token { panel.cancelChange(token) }
        token = nil
    }
}

private extension SampleVolume.TrashItem {
    var buttonID: String { name + "-" + String(number) }

    var summary: String {
        if isFolder { return String(localized: "Items inside") + " · " + itemCount.formatted() }
        return bytes(Int64(byteCount))
    }
}

private struct SampleTrash: View {
    let panel: FilePractice
    @Environment(OverviewStore.self) private var store
    @Environment(\.scenePhase) private var lifecycle
    @State private var restored: String?
    @State private var failed = false

    var body: some View {
        List {
            if let restored {
                Section("Restored to") {
                    Text(verbatim: restored).accessibilityIdentifier("restoredPath")
                }
            }
            if failed { Text("Could not restore the item. It remains in Trash.") }
            if panel.trash.isEmpty { Text("No entries") }
            ForEach(panel.trash) { item in
                Section {
                    VStack(alignment: .leading, spacing: 5) {
                        Label(item.name + " · #" + String(item.number), systemImage: item.isFolder ? "folder" : "doc.text")
                            .font(.headline)
                        Text(verbatim: item.summary).font(.subheadline)
                        Text(verbatim: ([panel.drive.rawValue] + item.original.dropLast()).joined(separator: " / "))
                            .accessibilityLabel("Original location")
                            .accessibilityValue(([panel.drive.rawValue] + item.original.dropLast()).joined(separator: " / "))
                        Text(item.date.formatted(date: .abbreviated, time: .shortened))
                            .accessibilityLabel("Deleted")
                            .accessibilityValue(item.date.formatted(date: .abbreviated, time: .shortened))
                    }
                    .font(.footnote).foregroundStyle(.secondary)
                    Button("Restore", systemImage: "arrow.uturn.backward") {
                        guard lifecycle == .active else { return }
                        failed = false
                        restored = nil
                        do {
                            let path = try panel.restore(item.id, scope: store.sampleScope)
                            restored = ([panel.drive.rawValue] + path).joined(separator: " / ")
                        } catch { failed = true }
                    }
                    .accessibilityIdentifier("restore-" + item.buttonID)
                    SampleChangeButton(panel: panel, path: item.original, change: .erase(item.id), item: item)
                }
            }
        }
        .navigationTitle("Trash")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SamplePreview: View {
    let path: SampleVolume.Path
    let panel: FilePractice
    let file: SampleVolume.Entry
    @Environment(OverviewStore.self) private var store
    @Environment(\.scenePhase) private var lifecycle
    @State private var job: UUID?
    @State private var transferred = 0
    @State private var outcome: Outcome?

    private enum Outcome { case canceled, complete, conflict, failed }

    var body: some View {
        List {
            Section("Preview") {
                Text(verbatim: String(decoding: file.bytes, as: UTF8.self))
                    .accessibilityIdentifier("sampleText")
            }
            if let target = file.copyName {
                Section("Offline simulation") {
                    LabeledContent("Destination", value: target)
                    if let id = job {
                        ProgressView(value: Double(transferred), total: Double(max(file.bytes.count, 1)))
                        Button("Cancel", role: .cancel) { cancel(id) }
                            .accessibilityIdentifier("cancelSample")
                    } else {
                        Button("Simulate copy", systemImage: "doc.on.doc") { start() }
                            .accessibilityIdentifier("copySample")
                        switch outcome {
                        case .complete: Text("Copy complete").accessibilityIdentifier("copyComplete")
                        case .conflict: Text("The copy already exists. Nothing was replaced.").accessibilityIdentifier("copyConflict")
                        case .canceled: Text("Canceled")
                        case .failed: Text("Copy failed. The original is unchanged.")
                        case nil: EmptyView()
                        }
                    }
                }
            }
            if job == nil {
                Section {
                    MoveLink(path: path, entry: file)
                    SampleChangeButton(panel: panel, path: path, change: .move(path, file.id))
                }
            }
        }
        .navigationTitle(file.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: job) { [id = job] in
            if let id { await run(id) }
        }
        .onDisappear { if let id = job { cancel(id) } }
    }

    private func start() {
        guard lifecycle == .active, job == nil else { return }
        outcome = nil
        transferred = 0
        do { job = try panel.start(file, scope: store.sampleScope) }
        catch SampleVolume.Failure.conflict { outcome = .conflict }
        catch { outcome = .failed }
    }

    private func cancel(_ id: UUID) {
        panel.cancel(id)
        guard job == id else { return }
        outcome = .canceled
        job = nil
    }

    private func run(_ id: UUID) async {
        do {
            // Slow down the small in-memory example so the cancellation path is usable.
            let chunk = max(1, (file.bytes.count + 11) / 12)
            while job == id, transferred < file.bytes.count {
                try await Task.sleep(for: .milliseconds(350))
                guard job == id, lifecycle == .active else { cancel(id); return }
                transferred = try panel.step(id, scope: store.sampleScope, count: chunk)
            }
            try Task.checkCancellation()
            guard job == id, lifecycle == .active else { cancel(id); return }
            try panel.finish(id, scope: store.sampleScope)
            outcome = .complete
            job = nil
        } catch is CancellationError {
            cancel(id)
        } catch {
            panel.cancel(id)
            guard job == id else { return }
            outcome = .failed
            job = nil
        }
    }
}
