// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import SwiftUI

/// A page above the dashboard with its own way back.
enum ToolPage: Hashable, Identifiable {
    case terminal(TerminalPlace), files([String]), log(id: String, name: String), usage, power(ServerPower), plugin, history, plans
    var id: Self { self }
}

extension EnvironmentValues {
    /// Opens a tool above the dashboard. Without tools it does nothing.
    @Entry var openTool: @MainActor (ToolPage) -> Void = { _ in }
}

/// The session of the open tool. A preview or a share sheet also covers the
/// page, so only really leaving it may close the connection.
@MainActor @Observable
final class ToolSession {
    fileprivate(set) var terminal: (any TerminalModel)?
    fileprivate(set) var files: (any FilesModel)?
    fileprivate(set) var power: (any PowerModel)?
    fileprivate(set) var log: (any LogModel)?
    fileprivate(set) var usage: (any UsageModel)?

    fileprivate func open(_ page: ToolPage, with tools: any ServerTools) {
        switch page {
        case .terminal(let place) where terminal == nil:
            terminal = tools.terminal(place)
            terminal?.connect()
        case .files where files == nil:
            files = tools.files()
            files?.connect()
        case .log(let id, let name) where log == nil:
            log = tools.log(id: id, name: name)
            log?.connect()
        case .usage where usage == nil:
            usage = tools.usage
            if usage?.stage != .open { usage?.connect() }
        // Connects only after the slide.
        case .power(let action) where power == nil: power = tools.power(action)
        default: break
        }
    }

    func close() {
        terminal?.close()
        files?.close()
        power?.close()
        log?.close()
        // Once it is open it goes on for the pages with its values.
        if usage?.stage != .open { usage?.close() }
        log = nil
        usage = nil
        terminal = nil
        files = nil
        power = nil
    }
}

struct ToolHost: View {
    let page: ToolPage
    let tools: any ServerTools
    let session: ToolSession
    let server: String
    let containers: [Overview.Service]

    var body: some View {
        ZStack {
            // Also there before the session exists, otherwise nothing appears.
            Color.raidBackground.ignoresSafeArea()
            switch page {
            case .terminal(let place):
                if let model = session.terminal { TerminalScreen(model: model, place: place, server: server) }
            case .files(let start):
                if let model = session.files { FilesScreen(model: model, start: start, server: server) }
            case .log(_, let name):
                if let model = session.log { LogScreen(model: model, name: name, server: server) }
            case .usage:
                if let model = session.usage { UsageScreen(model: model, server: server) }
            case .power(let action):
                if let model = session.power { PowerScreen(model: model, action: action, server: server) }
            case .plugin, .history, .plans:
                if let plugin = tools.plugin {
                    PluginPages(model: plugin, start: page, server: server, containers: containers)
                }
            }
        }
        .foregroundStyle(Color.raidText)
        .privacySensitive()
        .coveredWhenInactive()
        .onAppear { session.open(page, with: tools) }
    }
}

/// Everything to see before a root connection is open and after it ended.
struct SSHSteps: View {
    let model: any SSHModel
    let server: String
    let leave: () -> Void
    /// Words for a connection that ended as expected.
    var ended: LocalizedStringKey = "Session ended"

    var body: some View {
        ScrollView {
            VStack(spacing: Gutter.gap) {
                switch model.stage {
                case .connecting, .open:
                    VStack(spacing: 18) {
                        ProgressView().controlSize(.large).tint(.raidOrange)
                        Text("Connecting…").font(.raidBody).foregroundStyle(Color.raidMuted)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 40).raidCard()
                    .accessibilityElement(children: .combine).accessibilityIdentifier("sshConnecting")
                case .confirmHost(let key): ConfirmHost(model: model, key: key, leave: leave).id(key.text)
                case .login(let rejected): Login(model: model, server: server, rejected: rejected)
                case .ended(let noShell):
                    message("terminal", noShell
                        ? Text("This container has no program for a console. That is normal for very slim containers.") : Text(ended))
                case .failed(let problem): failure(problem)
                }
            }
            .padding(.horizontal, Gutter.page).padding(.vertical, 12)
            .frame(maxWidth: 560).frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(Color.raidBackground)
    }

    private func message(_ symbol: String, _ text: Text, retry: LocalizedStringKey = "Connect again") -> some View {
        VStack(spacing: 20) {
            IconDisc(symbol: symbol, size: 72)
            text.font(.raidBody).multilineTextAlignment(.center).accessibilityIdentifier("sshMessage")
            if (model as? WebPower)?.uncertain != true {
                Button { model.connect() } label: { PillLabel(title: retry, symbol: "arrow.clockwise") }
                    .buttonStyle(.raid).accessibilityIdentifier("sshReconnect")
            }
        }
        .frame(maxWidth: .infinity).raidCard(padding: 24)
    }

    @ViewBuilder private func failure(_ problem: SSHProblem) -> some View {
        switch problem {
        case .viewOnly:
            MessageCard(symbol: "eye", text: Text("View only is on. You can turn it off in the settings."))
        case .unreachable: message("wifi.slash", Text("The server is not reachable."), retry: "Try again")
        case .refused:
            message("exclamationmark.triangle",
                    Text("Nothing answers on this port. SSH is probably turned off in Unraid."), retry: "Try again")
        case .incompatible:
            message("exclamationmark.triangle",
                    Text("The server offers no encryption that Raidboard considers secure."), retry: "Try again")
        case .other(let detail):
            message("exclamationmark.triangle", Text("The connection failed: \(detail)"), retry: "Try again")
        }
        if problem == .unreachable || problem == .refused { Port(model: model) }
    }

    private struct ConfirmHost: View {
        let model: any SSHModel
        let key: SSHFingerprint
        let leave: () -> Void

        private var file: String {
            if key.algorithm.hasPrefix("ecdsa") { return "ecdsa" }
            return key.algorithm.contains("ed25519") ? "ed25519" : "rsa"
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                IconDisc(symbol: key.changed ? "exclamationmark.triangle" : "checkmark.shield",
                         fill: key.changed ? .raidDanger : .raidSoft, tint: key.changed ? .white : .raidText, size: 56)
                VStack(alignment: .leading, spacing: 8) {
                    Text(key.changed ? "Host key changed" : "First SSH connection").font(.raidSection)
                        .accessibilityAddTraits(.isHeader)
                    Text(key.changed
                         ? "This happens after a new Unraid installation, but it can also be a different device. Only continue if you know the reason."
                         : "Compare this fingerprint with your server before you continue. To see it there, run the command below in Unraid’s web terminal.")
                        .font(.raidBody).foregroundStyle(Color.raidMuted)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text(verbatim: key.text).font(.system(.subheadline, design: .monospaced).weight(.semibold))
                        .accessibilityIdentifier("sshFingerprint")
                    Text(verbatim: "ssh-keygen -lf /etc/ssh/ssh_host_\(file)_key.pub")
                        .font(.system(.footnote, design: .monospaced)).foregroundStyle(Color.raidMuted)
                }
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16).background(Color.raidSoft, in: .rect(cornerRadius: 22))
                // A new key may be a foreign device. Then the safe way stands out.
                VStack(spacing: 4) {
                    Button { if key.changed { leave() } else { model.trustHost() } } label: {
                        PillLabel(title: key.changed ? "Cancel" : "Fingerprint matches", symbol: key.changed ? "xmark" : "checkmark")
                    }.accessibilityIdentifier(key.changed ? "sshCancel" : "sshTrust")
                    Button { if key.changed { model.trustHost() } else { leave() } } label: {
                        Text(key.changed ? "Trust the new key" : "Cancel").font(.raidAction)
                            .foregroundStyle(key.changed ? Color.raidBad : .raidText)
                            .frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                    }.accessibilityIdentifier(key.changed ? "sshTrust" : "sshCancel")
                }.buttonStyle(.raid)
            }.raidCard()
        }
    }

    private struct Login: View {
        let model: any SSHModel
        let server: String
        let rejected: Bool
        /// Only in memory. It is cleared as soon as it was handed over.
        @State private var password = ""
        @FocusState private var focused: Bool

        private func submit() {
            guard !password.isEmpty else { return }
            let secret = password
            password = ""
            focused = false
            model.signIn(password: secret)
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 20) {
                IconDisc(symbol: "key", size: 56)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Sign in over SSH").font(.raidSection).accessibilityAddTraits(.isHeader)
                    Text("The password goes encrypted to \(server) and is not stored.")
                        .font(.raidBody).foregroundStyle(Color.raidMuted)
                    if (model as? RootConnection)?.keyRejected == true {
                        Text("The server no longer accepts the key of this iPhone. Turn “Sign in without a password” off and on again in the settings.")
                            .font(.raidBody).foregroundStyle(Color.raidBad).accessibilityIdentifier("sshKeyRejected")
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    SecureField("Root password", text: $password)
                        .font(.raidBody).textContentType(.password)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focused).submitLabel(.go).onSubmit(submit)
                        .padding(.horizontal, 20).frame(minHeight: 56)
                        .background(Color.raidSoft, in: .rect(cornerRadius: 24))
                        .accessibilityIdentifier("sshPassword")
                    if rejected {
                        Text("The server rejected the sign-in.").font(.raidSmall).foregroundStyle(Color.raidBad)
                            .accessibilityIdentifier("sshRejected")
                    }
                }
                Button(action: submit) { PillLabel(title: "Connect", symbol: "arrow.right") }
                    .buttonStyle(.raid).disabled(password.isEmpty).accessibilityIdentifier("sshConnect")
            }
            .raidCard()
            .onDisappear { password = "" }
        }
    }

    private struct Port: View {
        let model: any SSHModel
        @State private var text = ""

        var body: some View {
            let value = Int(text).flatMap { (1...65535).contains($0) ? $0 : nil }
            VStack(alignment: .leading, spacing: 14) {
                Text("SSH port").font(.raidTitle)
                TextField("22", text: $text).font(.raidBody).keyboardType(.numberPad)
                    .padding(.horizontal, 20).frame(minHeight: 56)
                    .background(Color.raidSoft, in: .rect(cornerRadius: 24))
                    .accessibilityLabel("SSH port").accessibilityIdentifier("sshPort")
                if let value, value != model.port {
                    Button { model.use(port: value) } label: { PillLabel(title: "Connect") }.buttonStyle(.raid)
                }
            }
            .raidCard().onAppear { text = String(model.port) }
        }
    }
}

/// Restart or shut down: first the slide, then the root connection.
struct PowerScreen: View {
    let model: any PowerModel
    let action: ServerPower
    let server: String
    @State private var confirmed = false
    @Environment(\.dismiss) private var dismiss

    private var effect: Text {
        action == .restart ? Text("\(server) will be unreachable until it has started again.")
            : Text("\(server) stays off. Raidboard can only turn it back on in your home network, and only if it supports Wake-on-LAN.")
    }

    var body: some View {
        NavigationStack {
            Group {
                if !confirmed {
                    page {
                        MessageCard(symbol: "power", title: action == .restart ? "Restart the server?" : "Shut down the server?",
                                    text: effect, fill: .raidDanger, tint: .white)
                        SlideToConfirm(title: action == .restart ? "Slide to restart" : "Slide to shut down", id: "powerSlide") {
                            confirmed = true
                            model.connect()
                        }
                        Button { dismiss() } label: {
                            Text("Cancel").font(.raidAction).frame(maxWidth: .infinity, minHeight: 52).contentShape(Rectangle())
                        }.buttonStyle(.raid)
                    }
                } else if model.stage == .open {
                    page {
                        MessageCard(symbol: "checkmark", title: "Command sent", text: effect)
                            .accessibilityElement(children: .combine).accessibilityIdentifier("powerSent")
                    }
                } else { SSHSteps(model: model, server: server, leave: { dismiss() }) }
            }
            .navigationTitle(Text(verbatim: server))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolClose { dismiss() } }
        }
    }

    private func page<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ScrollView {
            VStack(spacing: Gutter.gap) { content() }
                .padding(.horizontal, Gutter.page).padding(.vertical, 12)
                .frame(maxWidth: 560).frame(maxWidth: .infinity)
        }.background(Color.raidBackground)
    }
}

struct ToolClose: ToolbarContent {
    let action: () -> Void
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(action: action) { Image(systemName: "xmark") }
                .accessibilityLabel("Close").accessibilityIdentifier("closeTool")
        }
    }
}
