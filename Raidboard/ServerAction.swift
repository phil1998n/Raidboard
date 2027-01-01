// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

enum DockerAction: String, CaseIterable, Sendable {
    case start = "ContainerStart", stop = "ContainerStop", restart = "ContainerRestart"
    case pause = "ContainerPause", resume = "ContainerUnpause", update = "ContainerUpdate"

    var field: String {
        switch self {
        case .start: "start"
        case .stop: "stop"
        case .restart: "restart"
        case .pause: "pause"
        case .resume: "unpause"
        case .update: "updateContainer"
        }
    }

    var needsConfirmation: Bool { self == .stop || self == .restart || self == .update }

    func applies(to item: Overview.Service) -> Bool {
        switch self {
        case .start: item.state == .stopped
        case .stop: item.running || item.state == .paused
        case .restart, .pause: item.running
        case .resume: item.state == .paused
        case .update: item.update
        }
    }
}

enum ServerAction: Sendable {
    case containers(DockerAction, [Overview.Service])
    case updateAll([Overview.Service])
    case checkForUpdates
    case vm(VMAction, Overview.Service)
    case array(ArrayAction, ArrayTarget)
    case archive(Notice)
    case archiveAll([Notice])

    var special: Bool {
        if case .array(let kind, _) = self { return kind.special }
        return false
    }

    var area: ServerArea {
        switch self {
        case .archive, .archiveAll: .notifications
        case .array: .array
        case .vm: .vms
        case .containers, .updateAll, .checkForUpdates: .docker
        }
    }

    var tab: DashboardArea {
        switch area {
        case .vms: .machines
        case .docker: .containers
        case .array: .storage
        case .notifications: .manage
        }
    }

    var needsConfirmation: Bool {
        switch self {
        case .archive: false
        case .archiveAll: true
        case .array(let kind, _): kind.needsConfirmation
        case .vm(let kind, _): kind.needsConfirmation
        case .containers(let kind, _): kind.needsConfirmation
        case .updateAll: true
        case .checkForUpdates: false
        }
    }

    var targets: [Overview.Service] {
        switch self {
        case .containers(_, let items), .updateAll(let items): items
        case .vm(_, let vm): [vm]
        case .archive, .archiveAll, .array, .checkForUpdates: []
        }
    }

    var steps: [Self] {
        if case .containers(let kind, let items) = self {
            return items.map { .containers(kind, [$0]) }
        }
        return [self]
    }

    var name: String {
        switch self {
        case .containers(let action, _): action.rawValue
        case .updateAll: "ContainerUpdateAll"
        case .archive: "NotificationArchive"
        case .archiveAll: "NotificationArchiveAll"
        case .array(let command, _): command.operation
        case .vm(let command, _): command.rawValue
        case .checkForUpdates: "CheckForUpdates"
        }
    }

    func allowed(in value: Overview) -> Bool {
        guard value.controlAreas.contains(area) else { return false }
        if case .array(let command, let target) = self { return target == value.arrayTarget && target.permits(command) }
        if area == .notifications { return matchesUnread(value.unread.items ?? []) }
        if area == .vms { return value.canReadVMs && value.vmsAvailable && matches(value.machines) }
        return value.canReadContainers && value.dockerAvailable && matches(value.containers)
    }

    func matchesUnread(_ rows: [Notice]) -> Bool {
        guard Overview.validIDs(rows.map(\.id)), rows.allSatisfy({ $0.type == "UNREAD" }) else { return false }
        switch self {
        case .archive(let item):
            return rows.contains { $0 == item && item.id.utf8.elementsEqual($0.id.utf8) }
        case .archiveAll(let items):
            return items.count > 1 && items.count == rows.count && items.allSatisfy { item in
                rows.contains { $0 == item && item.id.utf8.elementsEqual($0.id.utf8) }
            } && Overview.validIDs(items.map(\.id))
        default: return false
        }
    }

    func matches(_ inventory: [Overview.Service]) -> Bool {
        guard Overview.validIDs(inventory.map(\.id)), Overview.validIDs(targets.map(\.id)) else { return false }
        switch self {
        case .containers(let kind, let items):
            guard !items.isEmpty, items.allSatisfy(kind.applies) else { return false }
        case .updateAll(let items):
            guard !items.isEmpty, items.allSatisfy(\.update),
                  inventory.filter(\.update).count == items.count else { return false }
        case .vm(let command, let vm):
            guard command.applies(to: vm) else { return false }
        case .archive, .archiveAll, .array: return false
        case .checkForUpdates: return true
        }
        return targets.allSatisfy { item in inventory.contains(where: item.sameTarget) }
    }

    func request(for endpoint: ServerEndpoint, key: String, password: String = "") throws -> URLRequest {
        guard endpoint.url.scheme == "https" else { throw ReadFailure.denied }
        if case .array(let command, let target) = self {
            return try command.request(target, endpoint: endpoint, key: key, password: password)
        }
        guard password.isEmpty else { throw ReadFailure.invalid }
        let selection: String
        var variables = [String: Any]()
        switch self {
        case .containers(let kind, let items):
            guard items.count == 1, let item = items.first, kind.applies(to: item) else { throw ReadFailure.invalid }
            selection = "($id: PrefixedID!) { docker { \(kind.field)(id: $id) { id } } }"
            variables["id"] = item.id
        case .vm(let command, let vm):
            guard command.applies(to: vm) else { throw ReadFailure.invalid }
            selection = "($id: PrefixedID!) { vm { \(command.field)(id: $id) } }"
            variables["id"] = vm.id
        case .archive(let item):
            selection = "($id: PrefixedID!) { archiveNotification(id: $id) { id } }"
            variables["id"] = item.id
        case .archiveAll: selection = "{ archiveAll { unread { total } } }"
        case .array: throw ReadFailure.invalid
        case .updateAll: selection = "{ docker { updateAllContainers { id } } }"
        case .checkForUpdates: selection = "{ refreshDockerDigests }"
        }
        return try endpoint.graphQL(name, document: "mutation \(name) \(selection)", variables: variables, key: key)
    }

    private struct ResultData: Decodable {
        let data: Payload
        struct Payload: Decodable {
            let docker: Docker?
            let vm: [String: Bool]?
            let archiveNotification: Item?
            struct Overview: Decodable {
                struct Counts: Decodable { let total: Int }
                let unread: Counts
            }
            let archiveAll: Overview?
            let refreshDockerDigests: Bool?
        }
        struct Docker: Decodable {
            let start, stop, restart, pause, unpause, updateContainer: Item?
            let updateAllContainers: [Item]?
        }
        struct Item: Decodable { let id: String }
    }

    func validate(_ reply: ServerReply, endpoint: ServerEndpoint) throws {
        guard reply.status == 200, reply.url.absoluteString == endpoint.url.absoluteString,
              ["application/json", "application/graphql-response+json"].contains(reply.mime?.lowercased()),
              reply.data.count <= 1_048_576 else { throw ReadFailure.invalid }
        let decoder = JSONDecoder()
        let header = try decoder.decode(Errors.self, from: reply.data)
        guard header.errors?.isEmpty != false,
              try decoder.decode(ServerMetadata.self, from: reply.data).extensions?.fixtureProfile == nil
        else { throw ReadFailure.partial }
        let data = try decoder.decode(ResultData.self, from: reply.data).data
        switch self {
        case .containers(let kind, let items):
            let result = switch kind {
            case .start: data.docker?.start
            case .stop: data.docker?.stop
            case .restart: data.docker?.restart
            case .pause: data.docker?.pause
            case .resume: data.docker?.unpause
            case .update: data.docker?.updateContainer
            }
            // An update can replace the container and assign a new ID.
            guard let item = items.first, let id = result?.id, Overview.validIDs([id]),
                  kind == .update || item.id.utf8.elementsEqual(id.utf8) else { throw ReadFailure.invalid }
        case .vm(let command, _):
            guard data.vm?[command.field] == true else { throw ReadFailure.invalid }
        case .archive(let item):
            guard data.archiveNotification?.id.utf8.elementsEqual(item.id.utf8) == true else { throw ReadFailure.invalid }
        case .archiveAll:
            guard data.archiveAll?.unread.total == 0 else { throw ReadFailure.invalid }
        case .array(let command, let target):
            try command.validate(reply.data, for: target)
        case .updateAll(let expected):
            guard let ids = data.docker?.updateAllContainers?.map(\.id), !ids.isEmpty, ids.count == expected.count,
                  Overview.validIDs(ids) else { throw ReadFailure.invalid }
        case .checkForUpdates:
            guard data.refreshDockerDigests == true else { throw ReadFailure.invalid }
        }
    }
}
