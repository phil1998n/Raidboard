// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// Settings and tools of Unraid, grouped as on Android.
struct AdminPagesButton: View {
    let home: ServerHome
    @State private var showPages = false
    @AppStorage("server.viewOnly") private var viewOnly = false

    var body: some View {
        if !viewOnly {
            Button { showPages = true } label: {
                IconRow(Text("Settings and tools"), Text("System, network, services and logs")) {
                    IconDisc(symbol: "gearshape")
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("serverWebPages")
            .sheet(isPresented: $showPages) {
                NavigationStack {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            Text("Sign in directly on the Unraid page. Closing the page discards this browser session.")
                                .font(.raidSmall).foregroundStyle(Color.raidMuted)
                            ForEach(AdminPage.groups.indices.dropFirst(2), id: \.self) { index in
                                let group = AdminPage.groups[index]
                                SectionTitle(LocalizedStringKey(group.0)).padding(.top, 8)
                                VStack(alignment: .leading, spacing: 18) {
                                    ForEach(group.1) { AdminButton(home: home, page: $0, style: .row) }
                                }.raidCard()
                            }
                        }.padding(.horizontal, Gutter.page).padding(.vertical, 12)
                    }
                    .background(Color.raidBackground).foregroundStyle(Color.raidText)
                    .navigationTitle(home.access.value?.name ?? "")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("Done") { showPages = false }.accessibilityIdentifier("closeAdminPages")
                    }
                }
                .coveredWhenInactive()
            }
        }
    }
}

struct AdminButton: View {
    enum Style { case row, soft, named(LocalizedStringKey) }
    let home: ServerHome
    let page: AdminPage
    let style: Style
    @Environment(\.scenePhase) private var lifecycle
    @AppStorage("server.viewOnly") private var viewOnly = false
    @State private var request: AdminRequest?

    var body: some View {
        if !viewOnly {
            Button {
                guard lifecycle == .active else { return }
                request = home.access.beginAdmin(page)
            } label: {
                switch style {
                case .row: IconRow(Text(page.title), nil) { IconDisc(symbol: page.symbol) }
                case .soft: SoftLabel(title: page.title, symbol: "pencil", fill: .raidCard)
                case .named(let title): SoftLabel(title: title, symbol: page.symbol)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier)
            .disabled(home.access.stale || home.access.checkingArea || home.access.updates?.executing != false)
            // The navigation container can transition through an off-screen
            // sizing view. Revoke at dismissal, not on a child's disappearance.
            .sheet(item: Binding(get: { request }, set: { next in
                if next == nil { request?.close() }
                request = next
            })) { item in
                ProtectedPage(request: item)
            }
        }
    }

    private var identifier: String {
        switch page.target {
        case .server: "admin-" + page.path.dropFirst()
        case .share: "adminShare"
        case .template: "adminTemplate"
        }
    }
}

private struct ProtectedPage: View {
    let request: AdminRequest
    @Environment(\.scenePhase) private var lifecycle
    @Environment(\.dismiss) private var dismiss
    @State private var active = false
    @State private var denied = false
    @AppStorage("server.viewOnly") private var viewOnly = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Text(verbatim: String(request.endpoint.url.absoluteString.dropLast("/graphql".count)))
                    .font(.footnote.monospaced()).padding(.horizontal).padding(.bottom, 8)
                    .accessibilityIdentifier("adminOrigin")
                if denied {
                    Text("Device authentication was not completed. Close this page to try again.")
                        .padding().accessibilityIdentifier("adminDenied")
                } else if request.closed || viewOnly {
                    Text("The protected connection ended. Check the server and open the page again.")
                        .padding().accessibilityIdentifier("adminWebError")
                } else if request.valid && active {
                    AdminBrowser(request: request)
                } else {
                    ProgressView("Checking access…")
                }
            }
            .navigationTitle(request.page.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("Close") { request.close(); dismiss() }
                    .accessibilityIdentifier("closeAdmin")
            }
        }
        .privacySensitive()
        .coveredWhenInactive()
        .onChange(of: lifecycle, initial: true) { _, phase in
            active = phase == .active
            if phase == .background || (!active && request.certificate != nil) { request.close() }
        }
        .onChange(of: viewOnly) { _, enabled in if enabled { request.close() } }
        .task {
            guard !request.valid, !request.closed else { return }
            guard lifecycle == .active, !viewOnly else { request.close(); return }
            await request.authenticate()
            guard !Task.isCancelled, !request.closed else { return }
            guard request.approved else { denied = true; request.close(); return }
            // Face ID may finish before the system makes our scene active.
            for _ in 0..<100 where !active && !request.closed {
                do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            }
            guard active, !viewOnly, !Task.isCancelled else { request.close(); return }
            await request.prepare(probe: ServerAccessScreen.probe)
            if !request.valid { request.close() }
        }
    }
}
