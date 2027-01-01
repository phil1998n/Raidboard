// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

extension ServerAction {
    var label: LocalizedStringKey {
        switch self {
        case .containers(let kind, _):
            switch kind {
            case .start: "Start"
            case .stop: "Stop"
            case .restart: "Restart"
            case .pause: "Pause"
            case .resume: "Resume"
            case .update: "Update now"
            }
        case .archive: "Archive"
        case .archiveAll: "Archive all"
        case .array(let command, _): command.title
        case .vm(let command, _): command.title
        case .updateAll: "Update all"
        case .checkForUpdates: "Check for updates"
        }
    }

    var symbol: String {
        switch self {
        case .containers(let kind, _):
            switch kind {
            case .start, .resume: "play.fill"
            case .stop: "stop.fill"
            case .restart: "arrow.clockwise"
            case .pause: "pause.fill"
            case .update: "arrow.down.circle.fill"
            }
        case .archive, .archiveAll: "archivebox"
        case .array(let command, _): command.icon
        case .vm(let command, _): command.icon
        case .updateAll: "arrow.down.circle.fill"
        case .checkForUpdates: "arrow.triangle.2.circlepath"
        }
    }

    var warning: String {
        if case .archiveAll = self { return String(localized: "Archive every unread notification, including any outside this list.") }
        if case .array(.correct, _) = self { return String(localized: "This check can write corrections to parity disks.") }
        if case .array(.check, _) = self { return String(localized: "Check parity without writing corrections.") }
        if case .vm(.forceStop, _) = self { return String(localized: "Forcing a stop can cause unsaved data to be lost.") }
        return updateWarning ? String(localized: "Updating stops and recreates the affected containers.") : ""
    }

    private var updateWarning: Bool {
        switch self {
        case .containers(.update, _), .updateAll: true
        default: false
        }
    }
}

/// For menus. Everything else uses ActionControl with its own look.
struct ActionButton: View {
    let run: ServerUpdates?
    let action: ServerAction
    @Environment(\.scenePhase) private var lifecycle

    private var risky: Bool {
        switch action {
        case .array(.stop, _), .vm(.forceStop, _): true
        default: false
        }
    }

    var body: some View {
        Button(role: risky ? .destructive : nil) {
            guard lifecycle == .active else { return }
            run?.propose(action)
        } label: {
            Label(action.label, systemImage: action.symbol)
        }
        .accessibilityIdentifier(action.identifier)
        .disabled(run.map { $0.executing || !$0.ready(for: action) } ?? true)
    }
}

/// Result of the last action, floating above the navigation, and the sheet
/// that asks before anything is sent.
struct ControlFeedback: View {
    let run: ServerUpdates

    var body: some View {
        VStack {
            if let outcome = run.outcome {
                Button { run.dismissOutcome() } label: {
                    HStack(spacing: 10) {
                        Image(systemName: outcome == .completed ? "checkmark" : "exclamationmark.triangle")
                            .foregroundStyle(outcome == .completed ? Color.raidOrange : .ink).accessibilityHidden(true)
                        text(outcome).multilineTextAlignment(.leading).accessibilityIdentifier("actionResult")
                    }
                    .capsule(fill: outcome == .completed ? .raidNavigation : .raidOrange,
                             tint: outcome == .completed ? .white : .ink)
                }
                .buttonStyle(.raid)
                .task {
                    // Anything that needs attention stays until it is tapped.
                    guard outcome == .completed else { return }
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { run.dismissOutcome() }
                }
            } else if run.executing {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small).tint(.raidOrange)
                    Text("Working…")
                }.capsule(fill: .raidNavigation, tint: .white)
            }
        }
        .animation(.snappy, value: run.executing)
        .sheet(item: Binding(get: { run.confirmation }, set: { if $0 == nil { run.dismissConfirmation() } })) { ticket in
            ConfirmationSheet(run: run, ticket: ticket)
        }
    }

    private func text(_ outcome: ServerUpdates.Outcome) -> Text {
        switch outcome {
        case .completed: Text("Action completed")
        case .changed: Text("Action blocked. Check the current state and permissions.")
        case .uncertain: Text("Result uncertain. Check the server before trying again.")
        }
    }
}

private extension View {
    func capsule(fill: Color, tint: Color) -> some View {
        font(.raidLabel).foregroundStyle(tint)
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(fill, in: .rect(cornerRadius: 24))
            .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
            .padding(.horizontal, 24)
    }
}

extension ServerAction {
    /// The question names the target. The button names the action.
    fileprivate var question: Text {
        let one = targets.count == 1 ? targets[0].name : nil
        switch self {
        case .containers(let kind, let items):
            switch kind {
            case .restart: return one.map { Text("Restart \($0)?") } ?? Text("Restart \(items.count) containers?")
            case .update: return one.map { Text("Update \($0)?") } ?? Text("Update \(items.count) containers?")
            default: return one.map { Text("Stop \($0)?") } ?? Text("Stop \(items.count) containers?")
            }
        case .updateAll: return Text("Update all containers?")
        case .vm(.restart, let vm): return Text("Restart \(vm.name)?")
        case .vm(.forceStop, let vm): return Text("Force \(vm.name) to stop?")
        case .vm(_, let vm): return Text("Shut down \(vm.name)?")
        case .array(.stop, _): return Text("Stop the array?")
        case .array(.start, _): return Text("Start the array?")
        case .array(.cancel, _): return Text("Cancel the parity check?")
        case .array: return Text("Start a parity check?")
        case .archiveAll: return Text("Archive all alerts?")
        default: return Text(label)
        }
    }

    fileprivate var risky: Bool {
        switch self {
        case .array(.cancel, _), .vm(.forceStop, _): true
        default: false
        }
    }
}

/// Every confirmation names the server, so nothing lands on the wrong one.
struct ConfirmationSheet: View {
    let run: ServerUpdates
    let ticket: ServerUpdates.Approval
    @State private var password = ""
    @State private var height: CGFloat = 320
    @Environment(\.scenePhase) private var lifecycle

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    ticket.action.question.font(.raid(26, .semibold, relativeTo: .title)).tracking(-0.5)
                        .accessibilityAddTraits(.isHeader)
                    explanation.font(.raidBody).foregroundStyle(Color.raidMuted)
                }
                IconRow(title: Text(verbatim: ticket.server), text: nil) {
                    IconDisc(symbol: "server.rack", fill: .raidCard)
                } trailing: { EmptyView() }
                controls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, 34).padding(.bottom, 12)
            .accessibilityElement(children: .contain).accessibilityIdentifier("confirmation")
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .foregroundStyle(Color.raidText)
        .background(Color.raidBackground)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(36)
        .privacySensitive()
        .onDisappear { password = "" }
        .onChange(of: lifecycle) { _, phase in
            if phase != .active { password = ""; run.dismissConfirmation() }
        }
    }

    @ViewBuilder private var explanation: some View {
        switch ticket.action {
        case .array(.stop, _): Text("Stopping the array interrupts services and any active parity check.")
        case .array(.start, let target):
            if target.encrypted {
                Text("Encrypted drives detected. Leave the password empty if the server already has its key.")
            }
        case .containers(_, let items) where items.count > 1:
            Text(verbatim: items.map(\.name).joined(separator: ", "))
            if !ticket.action.warning.isEmpty { Text(verbatim: ticket.action.warning) }
        default:
            if !ticket.action.warning.isEmpty { Text(verbatim: ticket.action.warning) }
        }
    }

    @ViewBuilder private var controls: some View {
        switch ticket.action {
        case .array(.stop, let target):
            if let impact = ticket.impact { effects(impact, target) }
            VStack(spacing: 4) {
                SlideToConfirm(title: "Slide to stop") { run.confirmArray(ticket, slid: true) }
                cancel
            }
        case .array(.start, let target):
            if target.encrypted {
                VStack(alignment: .leading, spacing: 8) {
                    SecureField("Array password", text: $password)
                        .font(.raidBody).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(.horizontal, 20).frame(minHeight: 56)
                        .background(Color.raidCard, in: .rect(cornerRadius: 24))
                        .accessibilityIdentifier("arrayPassword")
                    if !ArrayAction.validPassword(password) {
                        Text("Use printable ASCII characters only.").font(.raidSmall).foregroundStyle(Color.raidBad)
                    }
                }
            }
            VStack(spacing: 4) {
                confirm("Start array", "play.fill", id: "confirmArrayStart") {
                    run.confirmArray(ticket, slid: false, password: password)
                    password = ""
                }.disabled(!ArrayAction.validPassword(password))
                cancel
            }
        default:
            VStack(spacing: 4) {
                confirm(ticket.action.label, ticket.action.symbol, id: "confirmAction", risky: ticket.action.risky) {
                    run.confirm(ticket)
                }
                cancel
            }
        }
    }

    private func confirm(_ title: LocalizedStringKey, _ symbol: String, id: String, risky: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button {
            guard lifecycle == .active else { run.dismissConfirmation(); return }
            action()
        } label: { PillLabel(title: title, symbol: symbol, look: risky ? .danger : .action) }
        .buttonStyle(.raid).accessibilityIdentifier(id)
    }

    private var cancel: some View {
        Button { password = ""; run.dismissConfirmation() } label: {
            Text("Cancel").font(.raidAction).frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.raid).accessibilityIdentifier("cancelAction")
    }

    /// What ends with it. Unknown values are named, not shown as nothing.
    private func effects(_ impact: StopImpact, _ target: ArrayTarget) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            effect("Containers still running", impact.containers?.count, "shippingbox")
            effect("Running VMs", impact.machines?.count, "desktopcomputer")
            if target.active {
                IconRow(title: Text("Parity check"), text: Text("Will be canceled")) {
                    IconDisc(symbol: "internaldrive", fill: .raidCard)
                } trailing: { EmptyView() }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("arrayEffects")
    }

    private func effect(_ title: LocalizedStringKey, _ count: Int?, _ symbol: String) -> some View {
        IconRow(title: Text(title), text: count.map { Text(verbatim: "\($0)") } ?? Text("Unknown")) {
            IconDisc(symbol: symbol, fill: .raidCard)
        } trailing: { EmptyView() }
    }
}

/// For everything that ends all services. Only a complete slide confirms.
struct SlideToConfirm: View {
    let title: LocalizedStringKey
    var id = "arraySlide"
    let confirm: () -> Void
    @Environment(\.scenePhase) private var lifecycle
    @GestureState private var displacement = CGFloat.zero

    var body: some View {
        GeometryReader { proxy in
            let distance = max(1, proxy.size.width - 60)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.raidDanger)
                Text(title).font(.raidAction).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.5)
                    .padding(.leading, 62).padding(.trailing, 20).frame(maxWidth: .infinity)
                    .opacity(1 - min(1, displacement / (distance * 0.6)))
                Image(systemName: "chevron.right.2").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.raidDanger)
                    .frame(width: 50, height: 50).background(.white, in: Circle())
                    .padding(5).offset(x: min(distance, max(0, displacement)))
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 12)
                .updating($displacement) { drag, value, _ in
                    if drag.startLocation.x <= 60 { value = drag.translation.width }
                }
                .onEnded { drag in
                    guard lifecycle == .active, distance > 80, drag.startLocation.x <= 60,
                          drag.translation.width >= distance * 0.94, abs(drag.translation.height) <= 55 else { return }
                    confirm()
                })
            .accessibilityElement(children: .ignore).accessibilityLabel(title)
            .accessibilityIdentifier(id)
        }.frame(height: 60)
    }
}
