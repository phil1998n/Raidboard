// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// Two ways to hear about a problem: Raidboard asks now and then, or Unraid
/// sends at once. The page says what each of them can do.
struct NotificationSettings: View {
    let home: ServerHome
    private let checks = ServerToolbox.checks
    @AppStorage("server.viewOnly") private var viewOnly = false
    @Environment(\.scenePhase) private var lifecycle
    @State private var servers: [SavedServer] = []

    private var watching: Bool { servers.contains { checks?.stage(of: $0.id) != .off } }

    var body: some View {
        AboutPage(title: "Notifications") {
            if let checks { background(checks) }
            SectionTitle(checks == nil ? "Unraid sends at once" : "Need it at once?").padding(.top, 8)
            VStack(alignment: .leading, spacing: 18) {
                Text("Unraid can send messages itself, for example through ntfy or Pushover and their apps. They arrive within seconds, but pass through that service.")
                    .font(.raidBody).foregroundStyle(Color.raidMuted)
                if viewOnly {
                    Text("View only is on. Administration pages are hidden.").font(.raidSmall).foregroundStyle(Color.raidMuted)
                } else if let page = AdminPage.groups.flatMap(\.1).first(where: { $0.path == "/Settings/Notifications" }) {
                    AdminButton(home: home, page: page, style: .named("Open Unraid settings"))
                }
            }.raidCard()
        }
        .task { servers = (try? await home.access.store.profiles()) ?? [] }
        .onChange(of: lifecycle, initial: true) { _, phase in if phase == .active { checks?.refresh() } }
    }

    @ViewBuilder private func background(_ checks: any ServerChecks) -> some View {
        Text("Raidboard asks your server in the background for new warnings and alerts. iOS decides when, sometimes only after hours. Nothing passes through other services.")
            .font(.raidBody).foregroundStyle(Color.raidMuted)
        if checks is WarningMonitor {
            Text(String(localized: "warning.access", table: "ReleaseTech", bundle: LanguageStore.shared.bundle))
                .font(.raidSmall).foregroundStyle(Color.raidMuted)
                .accessibilityIdentifier("warningAccess")
        }
        if checks.allowed == false, watching {
            VStack(spacing: 14) {
                HStack(spacing: 14) {
                    IconDisc(symbol: "bell.slash", fill: .raidOrange, tint: .ink)
                    Text("Notifications for Raidboard are turned off on this iPhone.").font(.raidBody)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("alertsDenied")
                }
                if let url = URL(string: UIApplication.openNotificationSettingsURLString) {
                    Link(destination: url) { SoftLabel(title: "Open iPhone settings", symbol: "gearshape") }
                }
            }.raidCard()
        }
        VStack(alignment: .leading, spacing: 18) {
            ForEach(servers) { server in
                let stage = checks.stage(of: server.id)
                Toggle(isOn: Binding(get: { stage != .off }, set: { checks.watch(server, $0) })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: server.name).font(.raidTitle)
                        text(stage).font(.raidSmall).foregroundStyle(bad(stage) ? Color.raidBad : .raidMuted)
                    }
                }
                .tint(.raidOrange).accessibilityIdentifier("watch-" + server.name)
            }
        }.raidCard()
        VStack(alignment: .leading, spacing: 8) {
            Label("The server has to be reachable from this iPhone, at home or through a VPN.", systemImage: "wifi")
            Label("If you swipe Raidboard away, the checks stop until you open it again.", systemImage: "hand.draw")
        }
        .font(.raidSmall).foregroundStyle(Color.raidMuted)
        Button { checks.test() } label: { SoftLabel(title: "Send a test message", symbol: "bell", fill: .raidCard) }
            .accessibilityIdentifier("testAlert")
        if let tested = checks.tested {
            Text(tested ? "The test message was sent." : "The test message could not be sent.")
                .font(.raidSmall).foregroundStyle(tested ? Color.raidGood : .raidBad)
        }
    }

    private func bad(_ stage: CheckStage) -> Bool { if case .failed = stage { true } else { false } }

    private func text(_ stage: CheckStage) -> Text {
        switch stage {
        case .off: Text("Off")
        case .waiting: Text("Not checked yet")
        case .checked(let date): Text("Last checked: \(Moment.text(date))")
        case .unreachable(let date): Text("Not reachable at the last check, \(Moment.text(date))")
        case .failed(let date): Text("The last check failed, \(Moment.text(date)). Open the server in the app.")
        }
    }
}
