// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import QuickLook
import SwiftUI
import UniformTypeIdentifiers

enum FileOrder: CaseIterable {
    case name, newest, largest
    var title: LocalizedStringKey {
        switch self {
        case .name: "Name"
        case .newest: "Newest first"
        case .largest: "Largest first"
        }
    }

    /// Folders first, then the chosen order. Equal rows keep the order by name.
    func sorted(_ rows: [FileRow], query: String = "") -> [FileRow] {
        let wanted = query.trimmingCharacters(in: .whitespaces)
        let rows = wanted.isEmpty ? rows : rows.filter { $0.name.localizedStandardContains(wanted) }
        return rows.sorted { first, second in
            if (first.kind == .folder) != (second.kind == .folder) { return first.kind == .folder }
            switch self {
            case .newest where first.modified != second.modified:
                return (first.modified ?? .distantPast) > (second.modified ?? .distantPast)
            case .largest where first.size != second.size:
                return (first.size ?? -1) > (second.size ?? -1)
            default: return first.name.localizedStandardCompare(second.name) == .orderedAscending
            }
        }
    }
}

extension FileRow {
    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && name.utf8.count <= 255 && !name.contains("/")
            && !name.unicodeScalars.contains { $0.properties.generalCategory == .control }
    }

    var symbol: String {
        if kind == .folder { return "folder" }
        if kind == .link { return "link" }
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension) else { return "doc" }
        if type.conforms(to: .image) { return "photo" }
        if type.conforms(to: .audiovisualContent) { return "film" }
        if type.conforms(to: .audio) { return "music.note" }
        if type.conforms(to: .archive) { return "doc.zipper" }
        return type.conforms(to: .text) || type.conforms(to: .pdf) ? "doc.text" : "doc"
    }
}

extension FileProblem {
    var message: Text {
        switch self {
        case .notFound: Text("That no longer exists.")
        case .exists: Text("The name is already taken.")
        case .outside: Text("This link leads out of the share. Raidboard doesn’t follow it.")
        case .notMounted: Text("No shares found. Is the array stopped?")
        case .noSpace: Text("No space left on the server.")
        case .protected: Text("Raidboard doesn’t change anything here.")
        case .badName: Text("This name isn’t possible here.")
        case .otherDrive: Text("Raidboard can’t move this: its trash is on another drive.")
        case .changed: Text("Something changed the files while they were being copied. Nothing was moved.")
        case .sizeMismatch: Text("The file size differs from the size reported by the source. The upload was discarded.")
        case .lost: Text("The connection was interrupted.")
        case .phoneFull: Text("Not enough space on the iPhone.")
        case .folders: Text("Folders can’t be downloaded. Choose files only.")
        case .viewOnly: Text("View only is on. You can turn it off in the settings.")
        case .other(let detail): Text("That didn’t work: \(detail)")
        }
    }
}

private extension FileNotice {
    var message: Text {
        switch self {
        case .moved(1): Text("1 item moved")
        case .moved(let count): Text("\(count) items moved")
        case .trashed(1): Text("1 item moved to the trash")
        case .trashed(let count): Text("\(count) items moved to the trash")
        case .uploaded(1): Text("1 file uploaded")
        case .uploaded(let count): Text("\(count) files uploaded")
        case .restored(let place): Text("Restored to \(place)")
        case .done: Text("Done")
        }
    }
}

struct FilesScreen: View {
    let model: any FilesModel
    let start: [String]
    let server: String
    @Environment(\.dismiss) private var dismiss
    @State private var choice = Choice()
    /// Where to continue after a lost connection.
    @State private var last: [String]?

    /// What the pages share while moving through the folders.
    @MainActor @Observable
    final class Choice {
        var order = FileOrder.name
        var query = ""
        /// Names in the open folder, nil while not selecting.
        var selected: Set<String>?
        /// Rows on their way to another folder.
        var carried: (rows: [FileRow], source: [String])?
        /// Folders already seen, so that going back does not flash.
        var seen: [[String]: [FileRow]] = [:]
        var preview: URL?
        var share: Handover?
        var save: Handover?
        /// A transfer runs. Its progress stays out of the pages, because a
        /// redrawn page loses a tap in its open menu.
        var loading = false
        struct Handover: Identifiable { let id = UUID(); let files: [URL] }
    }

    private var path: [[String]] { model.folder.indices.map { Array(model.folder[...$0]) } }

    var body: some View {
        if model.stage == .open {
            NavigationStack(path: Binding(get: { path }, set: { model.open($0.last ?? []) })) {
                page([]).navigationDestination(for: [String].self) { page($0) }
            }
            .onAppear { if last == nil { last = start; if !start.isEmpty || model.entries == nil { model.open(start) } } }
            .onChange(of: model.folder) { _, folder in
                last = folder
                choice.query = ""
                choice.selected = nil
            }
            .onChange(of: model.entries, initial: true) { _, rows in
                if let rows { choice.seen[model.folder] = rows }
            }
            .quickLookPreview($choice.preview)
            .sheet(item: $choice.share) { ShareSheet(files: $0.files).presentationDetents([.medium, .large]) }
            .sheet(item: $choice.save) { SaveSheet(files: $0.files).ignoresSafeArea() }
        } else {
            NavigationStack {
                SSHSteps(model: model, server: server, leave: { dismiss() })
                    .navigationTitle("Files").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolClose { dismiss() } }
            }
            .onChange(of: model.stage) { _, stage in if stage == .open, let last { model.open(last) } }
        }
    }

    private func page(_ folder: [String]) -> some View {
        FolderPage(model: model, choice: choice, folder: folder, close: { dismiss() })
    }
}

private struct FolderPage: View {
    let model: any FilesModel
    @Bindable var choice: FilesScreen.Choice
    let folder: [String]
    let close: () -> Void
    @State private var naming: Naming?
    @State private var name = ""
    @State private var discarding: [FileRow] = []
    @State private var large: FileRow?
    @State private var picking = false
    @State private var trash = false

    private struct Naming: Identifiable { let id = UUID(); var row: FileRow? }

    private var current: Bool { model.folder == folder }
    private var entries: [FileRow]? { current ? model.entries : choice.seen[folder] }
    private var changes: Bool { current && !folder.isEmpty && model.access != .readOnly }
    private var selecting: Bool { choice.selected != nil }
    private var chosen: [FileRow] { entries?.filter { choice.selected?.contains($0.name) == true } ?? [] }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                hints
                if changes, !selecting, choice.carried == nil { tools }
                if let entries, !entries.isEmpty { search }
                if let problem = model.problem, current { failure(problem) }
                rows
            }
            .buttonStyle(.raid)
            .padding(.horizontal, Gutter.page).padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.immediately)
        .background(Color.raidBackground)
        .refreshable { model.reload() }
        .safeAreaInset(edge: .bottom) { bottom }
        .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(selecting)
        .toolbar { toolbar }
        .alert(naming?.row == nil ? "New folder" : "Rename", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }),
               presenting: naming) { item in
            TextField("Name", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("fileName")
            Button(item.row == nil ? "Create" : "Rename") {
                let wanted = name.trimmingCharacters(in: .whitespaces)
                guard FileRow.validName(wanted) else { return }
                if let row = item.row { if wanted != row.name { model.rename(row, to: wanted) } } else { model.createFolder(wanted) }
            }.disabled(!FileRow.validName(name.trimmingCharacters(in: .whitespaces)))
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(discarding.count == 1 ? Text("Move \(discarding[0].name) to the trash?") : Text("Move \(discarding.count) items to the trash?"),
                            isPresented: Binding(get: { !discarding.isEmpty }, set: { if !$0 { discarding = [] } }), titleVisibility: .visible) {
            Button("Move to trash", role: .destructive) { [discarding] in
                model.moveToTrash(discarding)
                choice.selected = nil
            }
        } message: { Text("You can restore it from the trash until you empty it. Until then it still takes up space.") }
        .confirmationDialog(Text("Load \(large.map { storageBytes($0.size ?? 0) } ?? "") onto the iPhone?"),
                            isPresented: Binding(get: { large != nil }, set: { if !$0 { large = nil } }), titleVisibility: .visible,
                            presenting: large) { row in
            Button("View") { view(row) }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let files) = result, !files.isEmpty { model.upload(files) }
        }
        .sheet(isPresented: $trash) { TrashPage(model: model) }
    }

    private var title: Text {
        if let count = choice.selected?.count { return count == 1 ? Text("1 selected") : Text("\(count) selected") }
        return folder.last.map { Text(verbatim: $0) } ?? Text("Files")
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if selecting {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { choice.selected = nil }.accessibilityIdentifier("endSelection")
            }
        } else {
            if folder.isEmpty { ToolClose(action: close) }
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Sort by", selection: $choice.order) {
                        ForEach(FileOrder.allCases, id: \.self) { Text($0.title) }
                    }
                    if !folder.isEmpty, entries?.isEmpty == false, choice.carried == nil {
                        Button("Select several", systemImage: "checkmark.circle") { choice.selected = [] }
                    }
                    Button("Trash", systemImage: "trash") { model.openTrash(); trash = true }
                        .accessibilityIdentifier("openTrash")
                    if !folder.isEmpty { Button("Close files", systemImage: "xmark", action: close) }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("More actions").accessibilityIdentifier("filesMenu")
            }
        }
    }

    // MARK: Head

    @ViewBuilder private var hints: some View {
        if folder.count > 1 {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(folder.dropLast().indices, id: \.self) { index in
                        Button { model.open(Array(folder[...index])) } label: {
                            Text(verbatim: folder[index]).font(.raidLabel).foregroundStyle(Color.raidMuted)
                                .padding(.horizontal, 6).frame(minHeight: 44).contentShape(Rectangle())
                        }
                        Chevron()
                    }
                    Text(verbatim: folder.last ?? "").font(.raidLabel).padding(.horizontal, 6)
                }
            }.scrollIndicators(.hidden).defaultScrollAnchor(.trailing)
        }
        if current, !folder.isEmpty {
            switch model.access {
            case .care: hint("Containers and VMs keep their data here. Stop them before you change anything.")
            case .readOnly: hint("Raidboard only shows this share.")
            case .change: EmptyView()
            }
        }
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        HStack(spacing: 14) {
            IconDisc(symbol: "exclamationmark.triangle", tint: .raidWarning, size: 40)
            Text(text).font(.raidSmall)
        }.raidCard(padding: 16, radius: 24)
    }

    private var tools: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { add; create }
            VStack(spacing: 8) { add; create }
        }.disabled(model.busy || choice.loading)
    }
    private var add: some View {
        Button { picking = true } label: { SoftLabel(title: "Upload", symbol: "arrow.up.doc", fill: .raidCard) }
            .accessibilityIdentifier("upload")
    }
    private var create: some View {
        Button { name = ""; naming = Naming() } label: { SoftLabel(title: "New folder", symbol: "folder.badge.plus", fill: .raidCard) }
            .accessibilityIdentifier("newFolder")
    }

    private var search: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.raidMuted).accessibilityHidden(true)
            TextField("Search this folder", text: $choice.query).font(.raidBody)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.done)
                .accessibilityIdentifier("searchFiles")
            if !choice.query.isEmpty {
                Button { choice.query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Color.raidMuted).frame(width: 44, height: 44)
                }.accessibilityLabel("Clear search")
            }
        }
        .padding(.leading, 18).padding(.trailing, 6).frame(minHeight: 52)
        .background(Color.raidCard, in: Capsule())
    }

    private func failure(_ problem: FileProblem) -> some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                IconDisc(symbol: "exclamationmark.triangle", fill: .raidOrange, tint: .ink)
                problem.message.font(.raidBody).frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("fileProblem")
            }
            Button { model.dismissNotice(); if model.entries == nil { model.reload() } } label: {
                if model.entries == nil { SoftLabel(title: "Try again", symbol: "arrow.clockwise") } else { SoftLabel(title: "OK") }
            }
        }.raidCard()
    }

    // MARK: Rows

    @ViewBuilder private var rows: some View {
        if let entries {
            let shown = choice.order.sorted(entries, query: choice.query)
            if entries.isEmpty {
                MessageCard(symbol: "folder", text: folder.isEmpty ? Text("No shares found. Is the array stopped?") : Text("This folder is empty."))
            } else if shown.isEmpty {
                MessageCard(symbol: "magnifyingglass", text: Text("Nothing matches."))
            }
            ForEach(shown) { row($0) }
        } else if model.problem == nil {
            ProgressView().controlSize(.large).tint(.raidOrange).frame(maxWidth: .infinity).padding(.vertical, 60)
                .accessibilityIdentifier("filesLoading")
        }
    }

    private func row(_ row: FileRow) -> some View {
        let marked = choice.selected?.contains(row.name)
        let moving = choice.carried != nil && row.kind != .folder
        return HStack(spacing: 4) {
            Button { tap(row) } label: {
                IconRow(title: Text(verbatim: row.name), text: detail(row)) {
                    if row.kind == .folder { IconDisc(symbol: row.symbol, fill: .raidOrange, tint: .ink, size: 44) }
                    else { IconDisc(symbol: row.symbol, size: 44) }
                } trailing: {
                    if let marked {
                        Image(systemName: marked ? "checkmark.circle.fill" : "circle").font(.system(size: 26))
                            .foregroundStyle(marked ? Color.raidOrange : .raidMuted)
                    } else if folder.isEmpty { Chevron() }
                }
            }
            .disabled(!row.usable || moving)
            .accessibilityAddTraits(marked == true ? .isSelected : [])
            .accessibilityIdentifier("file-" + row.name)
            if marked == nil, !folder.isEmpty, choice.carried == nil, row.usable {
                Menu { actions(row) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.raidMuted)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("More for \(row.name)").accessibilityIdentifier("more-" + row.name)
            }
        }
        .raidCard(padding: 12, radius: 24)
        .opacity(row.usable && !moving ? 1 : 0.5)
    }

    private func detail(_ row: FileRow) -> Text? {
        guard row.usable else { return Text("Name not readable, view only") }
        let parts = [row.kind == .link ? String(localized: "Link") : nil,
                     row.kind == .folder ? nil : row.size.map { storageBytes($0) }, row.modified.map { Moment.text($0) }].compactMap(\.self)
        return parts.isEmpty ? nil : Text(verbatim: parts.joined(separator: ", "))
    }

    private func tap(_ row: FileRow) {
        if choice.selected != nil {
            if choice.selected?.remove(row.name) == nil { choice.selected?.insert(row.name) }
        } else if row.kind == .folder { model.open(folder + [row.name]) }
        else if model.transfer == nil {
            // Viewing loads the whole file. Ask before it becomes expensive.
            if (row.size ?? 0) > 50_000_000 { large = row } else { view(row) }
        }
    }

    @ViewBuilder private func actions(_ row: FileRow) -> some View {
        if row.kind != .folder {
            Group {
                Button("View", systemImage: "eye") { tap(row) }
                Button("Share", systemImage: "square.and.arrow.up") { fetch([row]) { choice.share = .init(files: $0) } }
                Button("Save to iPhone", systemImage: "arrow.down.to.line") { fetch([row]) { choice.save = .init(files: $0) } }
            }.disabled(choice.loading)
        }
        if changes {
            Group {
                Button("Rename", systemImage: "pencil") { name = row.name; naming = Naming(row: row) }
                Button("Move", systemImage: "folder") { carry([row]) }
                Button("Move to trash", systemImage: "trash", role: .destructive) { discarding = [row] }
            }.disabled(model.busy)
        }
    }

    private func view(_ row: FileRow) { fetch([row]) { choice.preview = $0.first } }
    private func carry(_ rows: [FileRow]) {
        choice.selected = nil
        choice.carried = (rows, folder)
    }
    private func fetch(_ rows: [FileRow], then done: @escaping ([URL]) -> Void) {
        Task { if let files = await model.download(rows), !files.isEmpty { done(files) } }
    }

    // MARK: Bottom

    @ViewBuilder private var bottom: some View {
        VStack(spacing: 10) {
            FileStatus(model: model, choice: choice)
            if selecting { selection.floating() } else if let carried = choice.carried { drop(carried.rows, carried.source).floating() }
        }
        .buttonStyle(.raid)
        .padding(.horizontal, 16).padding(.bottom, 6)
    }

    private var selection: some View {
        let rows = chosen
        return HStack(spacing: 4) {
            part("Save", "arrow.down.to.line", "saveSelection", rows.isEmpty || rows.contains { $0.kind == .folder } || choice.loading) {
                choice.selected = nil
                fetch(rows) { choice.save = .init(files: $0) }
            }
            part("Move", "folder", "moveSelection", rows.isEmpty || !changes || model.busy) { carry(rows) }
            part("Delete", "trash", "trashSelection", rows.isEmpty || !changes || model.busy) { discarding = rows }
        }
    }

    private func part(_ title: LocalizedStringKey, _ symbol: String, _ id: String, _ off: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 20, weight: .medium))
                Text(title).font(.raid(13, .medium, relativeTo: .caption)).lineLimit(1).minimumScaleFactor(0.7)
            }.frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle()).opacity(off ? 0.4 : 1)
        }.disabled(off).accessibilityIdentifier(id)
    }

    private func drop(_ rows: [FileRow], _ source: [String]) -> some View {
        // Never into itself and never to where it already is.
        let inside = source == folder || rows.contains { folder.starts(with: source + [$0.name]) }
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    (rows.count == 1 ? Text("Move \(rows[0].name)") : Text("Move \(rows.count) items")).font(.raidTitle).lineLimit(2)
                    Text(folder.isEmpty ? "Open a share first" : (changes ? "On another drive, only a copy is created. The original stays in place."
                                                                 : "Raidboard doesn’t change anything here."))
                        .font(.raidSmall).foregroundStyle(Color.raidMuted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button { choice.carried = nil } label: { RoundLabel(symbol: "xmark", fill: .raidSoft, size: 44) }
                    .accessibilityLabel("Cancel")
            }.padding(.leading, 8)
            Button {
                choice.carried = nil
                model.move(rows, from: source)
            } label: { PillLabel(title: "Move here", symbol: "checkmark") }
            .disabled(!changes || inside || model.busy || model.entries == nil).accessibilityIdentifier("moveHere")
        }
    }
}

private extension View {
    func floating() -> some View {
        padding(12).frame(maxWidth: 480)
            .background(Color.raidCard, in: .rect(cornerRadius: 30))
            .shadow(color: .black.opacity(0.16), radius: 16, y: 6)
    }
}

/// Everything that changes by itself while a folder is on screen.
private struct FileStatus: View {
    let model: any FilesModel
    let choice: FilesScreen.Choice

    var body: some View {
        VStack(spacing: 10) {
            if let transfer = model.transfer {
                TransferRow(transfer: transfer) { model.cancelTransfer() }.floating()
            } else if model.busy {
                HStack(spacing: 12) { ProgressView().tint(.raidOrange); Text("Working…").font(.raidLabel) }
                    .frame(maxWidth: .infinity).padding(8).floating()
            }
        }
        .frame(maxWidth: .infinity)
        // Floats above the bar, so that the page does not move when it goes.
        .overlay(alignment: .top) {
            notice.fixedSize(horizontal: false, vertical: true).alignmentGuide(.top) { $0[.bottom] + 10 }
        }
        .onChange(of: model.transfer != nil, initial: true) { _, loading in choice.loading = loading }
    }

    @ViewBuilder private var notice: some View {
        if let notice = model.notice {
            notice.message.font(.raidLabel).foregroundStyle(.white)
                .padding(.horizontal, 18).padding(.vertical, 12)
                .background(Color.raidNavigation, in: .rect(cornerRadius: 24))
                .accessibilityIdentifier("fileNotice")
                .onTapGesture { model.dismissNotice() }
                .task(id: notice) {
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { model.dismissNotice() }
                }
        }
    }
}

private struct TransferRow: View {
    let transfer: FileTransfer
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    (transfer.upload ? Text("Uploading \(transfer.name)") : Text("Downloading \(transfer.name)"))
                        .font(.raidTitle).lineLimit(2)
                    Text(verbatim: amount).font(.raidSmall).monospacedDigit().foregroundStyle(Color.raidMuted)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button(action: cancel) { RoundLabel(symbol: "xmark", fill: .raidSoft, size: 44) }
                    .accessibilityLabel("Cancel transfer").accessibilityIdentifier("cancelTransfer")
            }
            if let total = transfer.total, total > 0 {
                ProgressView(value: min(1, Double(transfer.done) / Double(total))).tint(.raidOrange)
            } else { ProgressView().frame(maxWidth: .infinity) }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .accessibilityElement(children: .contain).accessibilityIdentifier("transfer")
    }

    private var amount: String {
        let size = transfer.total.map { String(localized: "\(storageBytes(transfer.done)) of \(storageBytes($0))") } ?? storageBytes(transfer.done)
        return transfer.count > 1 ? String(localized: "\(transfer.index) of \(transfer.count)") + ", " + size : size
    }
}

private struct TrashPage: View {
    let model: any FilesModel
    @Environment(\.dismiss) private var dismiss
    @State private var deleting: [TrashRow] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    Text("Only things deleted in Raidboard end up here. Nothing is removed automatically.")
                        .font(.raidSmall).foregroundStyle(Color.raidMuted)
                    if let problem = model.problem {
                        MessageCard(symbol: "exclamationmark.triangle", text: problem.message)
                        Button { model.openTrash() } label: { SoftLabel(title: "Try again", symbol: "arrow.clockwise") }
                    }
                    if let rows = model.trash {
                        if rows.isEmpty { MessageCard(symbol: "trash", text: Text("The trash is empty.")) }
                        ForEach(rows) { row($0) }
                        if !rows.isEmpty, model.access != .readOnly || model.folder.isEmpty {
                            Button { deleting = rows } label: { SoftLabel(title: "Empty trash", symbol: "trash", tint: .raidBad, fill: .raidCard) }
                                .accessibilityIdentifier("emptyTrash")
                        }
                    } else if model.problem == nil {
                        ProgressView().controlSize(.large).tint(.raidOrange).frame(maxWidth: .infinity).padding(.vertical, 60)
                    }
                }
                .buttonStyle(.raid).disabled(model.busy)
                .padding(.horizontal, Gutter.page).padding(.vertical, 12)
            }
            .background(Color.raidBackground).foregroundStyle(Color.raidText)
            .navigationTitle("Trash").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() }.accessibilityIdentifier("closeTrash") }
            .confirmationDialog(deleting.count == 1 ? Text("Delete \(deleting[0].name) permanently?") : Text("Delete \(deleting.count) items permanently?"),
                                isPresented: Binding(get: { !deleting.isEmpty }, set: { if !$0 { deleting = [] } }), titleVisibility: .visible) {
                Button("Delete permanently", role: .destructive) { [deleting] in model.deleteForever(deleting) }
            } message: { Text("This cannot be undone.") }
        }
    }

    private func row(_ row: TrashRow) -> some View {
        let parts = [String(localized: "from \(row.origin.joined(separator: "/"))"), row.size.map { storageBytes($0) },
                     row.deleted.map { Moment.text($0) }].compactMap(\.self)
        return Menu {
            Button("Restore", systemImage: "arrow.uturn.backward") { model.restore(row) }
            Button("Delete permanently", systemImage: "trash", role: .destructive) { deleting = [row] }
        } label: {
            IconRow(title: Text(verbatim: row.name), text: Text(verbatim: parts.joined(separator: ", "))) {
                IconDisc(symbol: row.isFolder ? "folder" : "doc", size: 44)
            } trailing: { Image(systemName: "ellipsis").foregroundStyle(Color.raidMuted) }
            .raidCard(padding: 12, radius: 24)
        }.accessibilityIdentifier("trash-" + row.name)
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: files, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct SaveSheet: UIViewControllerRepresentable {
    let files: [URL]
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        UIDocumentPickerViewController(forExporting: files, asCopy: true)
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
}
