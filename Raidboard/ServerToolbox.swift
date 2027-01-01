// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import Observation

enum ServerToolbox {
    /// The disconnected simulator also exercises the Unraid-only fallback.
    @MainActor static let checks: (any ServerChecks)? = {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorTools.enabled { return SampleChecks() }
        if SimulatorServer.enabled && !ReleaseFixture.enabled { return nil }
        #endif
        return WarningDelivery.shared.monitor
    }()

    @MainActor static func make(for target: ReadingTarget) -> (any ServerTools)? {
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorTools.enabled { return SimulatorTools() }
        if SimulatorServer.enabled, ProcessInfo.processInfo.arguments.contains("-RBToolWire"),
           target.endpoint.url.host == "dashboard.invalid" {
            return ConnectedTools(ToolEnvironment(target: target, vault: .serverStore, approve: { true },
                                                  channel: { _ in OfflineToolChannel() }))
        }
        guard !SimulatorServer.enabled,
              let host = target.endpoint.url.host?.lowercased(), !host.hasSuffix(".invalid"),
              !["localhost", "127.0.0.1", "[::1]", "::1"].contains(host) else { return nil }
        #endif
        return ConnectedTools(ToolEnvironment(target: target, vault: .serverStore), requirePath: true)
    }

    @MainActor static func forget(_ server: SavedServer) async {
        (checks as? WarningMonitor)?.forget(server.id)
        await forget(server, in: .serverStore)
    }

    static func forget(_ server: SavedServer, in vault: DeviceKeychain) async {
        UserDefaults.standard.removeObject(forKey: ToolEnvironment.portKey(server.id))
        try? await vault.removeSSHPin(server.id)
        try? await vault.removeSSHIdentity(server.id)
        try? await vault.remove(.init(profile: server.id, kind: .wake))
    }
}

@MainActor @Observable
final class ConnectedTools: ServerTools {
    private struct Child { weak var model: RootConnection? }
    @ObservationIgnored private var children = [Child]()
    private let environment: ToolEnvironment
    private var ended = false
    var offersTerminal: Bool { !ended }
    var offersFiles: Bool { !ended }
    private var powerSource: ServerExtras?
    @ObservationIgnored private weak var powerSession: WebPower?
    var offersPower: Bool { !ended && powerSource?.watch.valid == true && !ToolEnvironment.viewOnly }
    private let localWake: LocalWakeModel
    var wake: (any WakeModel)? { ended ? nil : localWake }
    private let livePlugin = LivePlugin()
    var plugin: (any PluginModel)? { ended ? nil : livePlugin }

    @ObservationIgnored private lazy var liveKey = KeyLogin(
        environment: { [weak self, environment] in self?.bound ?? environment },
        register: { [weak self] in _ = self?.register($0) })
    var keyLogin: (any KeyLoginModel)? { ended || environment.target.endpoint.url.scheme != "https" ? nil : liveKey }

    @ObservationIgnored private var liveUsage: RemoteUsage?
    var usage: (any UsageModel)? {
        guard !ended else { return nil }
        if let liveUsage { return liveUsage }
        let model = register(RemoteUsage(bound))
        liveUsage = model
        return model
    }

    private let requirePath: Bool
    init(_ environment: ToolEnvironment, requirePath: Bool = false) {
        self.environment = environment
        self.requirePath = requirePath
        localWake = LocalWakeModel(environment)
        localWake.restore()
    }

    @ObservationIgnored private var activePath: ServerPathWatch?

    func connected(_ path: ServerPathWatch, probe: @escaping ServerAccess.Probe) {
        guard !ended, path.valid, path !== activePath else { return }
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled {
            if ReleaseFixture.enabled, environment.target.endpoint.url.host == "dashboard.invalid" {
                powerSession?.close()
                activePath = path
                powerSource = ServerExtras(target: environment.target, watch: path, store: environment.vault,
                                           probe: ReleaseFixture.probe)
            }
            return
        }
        #endif
        activePath = path
        let extras = ServerExtras(target: environment.target, watch: path, store: environment.vault, probe: probe)
        powerSession?.close()
        powerSource = environment.target.endpoint.url.scheme == "https" ? extras : nil
        localWake.connected { try await extras.wakeAddresses() }
        livePlugin.connect(read: { try await extras.plugin(includeExpired: true) }, write: { try await extras.changePlugin($0, password: $1) })
    }

    func pause() {
        liveUsage?.close()
        activePath = nil
        powerSession?.close()
        powerSource = nil
        localWake.stop()
        livePlugin.stop()
    }

    private func register<Model: RootConnection>(_ model: Model) -> Model {
        if ended { model.retire() }
        else {
            children.removeAll { $0.model == nil }
            children.append(Child(model: model))
        }
        return model
    }

    private var bound: ToolEnvironment {
        var session = environment
        // Capture a path once per attempt, not once per screen. A retry
        // after foregrounding needs the new verified path for this target.
        if requirePath || activePath != nil {
            session.currentPath = { [weak self] in self?.activePath }
        }
        return session
    }

    func terminal(_ place: TerminalPlace) -> any TerminalModel { register(RemoteTerminal(bound, place: place)) }
    func files() -> any FilesModel { register(RemoteFiles(bound, .files)) }
    func log(id: String, name: String) -> any LogModel { register(RemoteLog(bound, id: id, name: name)) }
    func power(_ action: ServerPower) -> any PowerModel {
        powerSession?.close()
        var transfer: PluginWeb.Transfer?
        #if DEBUG && targetEnvironment(simulator)
        if SimulatorServer.enabled { transfer = ReleaseFixture.web }
        #endif
        let model = WebPower(action, source: powerSource, approve: environment.approve, transfer: transfer)
        powerSession = model
        return model
    }

    func end() {
        ended = true
        powerSession?.close()
        powerSource = nil
        activePath = nil
        localWake.end()
        livePlugin.stop()
        liveKey.close()
        for child in children { child.model?.retire() }
        children.removeAll()
    }
}
