// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

extension ServicesReply.Docker.Container {
    var service: Overview.Service {
        let phase: Overview.Service.State = switch state {
        case "RUNNING": .running
        case "PAUSED": .paused
        case "EXITED": .stopped
        default: .unknown
        }
        let line = status?.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(id: id, name: displayName, state: phase, update: isUpdateAvailable == true,
                     image: image, ports: Set(ports?.compactMap(\.display) ?? []).sorted(),
                     status: line?.isEmpty == false ? line : nil, autoStart: autoStart,
                     webUI: webUiUrl.flatMap(Self.webAddress))
    }

    // Do not load remote icons or trigger an external application from a server-supplied scheme.
    static func webAddress(_ input: String) -> URL? {
        guard input.utf8.count <= 2048, !input.contains("\\"),
              let url = URL(string: input, encodingInvalidCharacters: false),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              (1...65535).contains(url.port ?? 443) else { return nil }
        return url
    }
}

extension Overview.Service {
    func sameDetail(as other: Self) -> Bool {
        var normalized = self
        normalized.status = other.status
        return normalized == other && sameTarget(as: other)
    }

    // Relative uptime text changes constantly. Match the exact server ID and image
    // and the state the user acted on, independently of incidental display details.
    func sameTarget(as other: Self) -> Bool {
        id.utf8.elementsEqual(other.id.utf8) && name.utf8.elementsEqual(other.name.utf8) &&
            image.map { Data($0.utf8) } == other.image.map { Data($0.utf8) } && state == other.state && update == other.update
    }
}
