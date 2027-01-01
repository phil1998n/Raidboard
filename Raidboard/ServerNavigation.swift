// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.


import Foundation
import Observation

/// Identifiers only. Every visible value is resolved from the current read.
enum ServerPage: Hashable {
    case network, power(String?), drive(String), container(String), machine(String)
    case shares, share(String), alerts, notice(String, archived: Bool), tabs

    func available(in value: Overview) -> Bool {
        switch self {
        case .network: value.canReadNetwork
        case .power(let name): value.power != nil && value.power?.name == name
        case .drive(let id): value.drive(id) != nil
        case .container(let id): value.canReadContainers && value.dockerAvailable && value.containers.contains { $0.id == id }
        case .machine(let id): value.canReadVMs && value.vmsAvailable && value.machines.contains { $0.id == id }
        case .share(let id): value.shares.items?.contains { $0.id == id } == true
        case .notice(let id, let archived): value.notice(id, archived: archived) != nil
        case .alerts, .shares, .tabs: true
        }
    }

    func follows(_ parent: ServerPage?, in area: DashboardArea) -> Bool {
        if let parent {
            switch (parent, self) {
            case (.shares, .share), (.alerts, .notice): return true
            default: return false
            }
        }
        switch self {
        case .network, .power, .alerts: return area == .overview || area == .manage
        case .drive: return area == .storage || area == .overview
        case .share: return area == .storage
        case .shares: return area == .manage
        case .container: return area == .containers
        case .machine: return area == .machines
        case .tabs: return area == .overview
        case .notice: return false
        }
    }
}

extension Overview {
    func drive(_ id: String) -> Disk? {
        (disks + pools + parities).first { $0.id == id }
    }

    func notice(_ id: String, archived: Bool) -> Notice? {
        (archived ? self.archived : unread).items?.first { $0.id == id }
    }
}

/// One instance for one session. Prune hidden tabs at publication time too,
/// before a later permission grant or an ID reused by a different server.
@MainActor @Observable
final class ServerNavigation {
    init() {}

    private(set) var value: Overview?
    private var paths: [DashboardArea: [ServerPage]] = [:]

    subscript(area: DashboardArea) -> [ServerPage] {
        get { paths[area] ?? [] }
        set {
            guard let value else { return }
            var valid: [ServerPage] = []
            for page in newValue {
                guard page.follows(valid.last, in: area), page.available(in: value) else { break }
                valid.append(page)
            }
            if self[area] != valid { paths[area] = valid }
        }
    }

    func publish(_ next: Overview) {
        let retainPower = value?.hasUniquePowerName == true && next.hasUniquePowerName
        value = next
        for area in DashboardArea.allCases {
            let path = self[area]
            if case .power = path.first, !retainPower { self[area] = [] }
            else { self[area] = path }
        }
    }

    func clearRates() { value?.clearRates() }

    /// A frozen copy for the time the server is being asked again. Live
    /// actions never use it, because it does not belong to a session.
    convenience init(copying other: ServerNavigation) {
        self.init()
        value = other.value
        paths = other.paths
    }

    /// Return to the pages that were open before. The setter drops every page
    /// whose subject no longer exists in the new reading.
    func adopt(_ other: ServerNavigation) {
        for area in DashboardArea.allCases where !other[area].isEmpty { self[area] = other[area] }
    }

    func clear() {
        paths.removeAll()
        value = nil
    }
}
