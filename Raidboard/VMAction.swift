// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

enum VMAction: String, CaseIterable, Sendable {
    case start = "VmStart", stop = "VmStop", pause = "VmPause", resume = "VmResume"
    case restart = "VmReboot", forceStop = "VmForceStop"

    var field: String {
        switch self {
        case .start: "start"
        case .stop: "stop"
        case .pause: "pause"
        case .resume: "resume"
        case .restart: "reboot"
        case .forceStop: "forceStop"
        }
    }

    var needsConfirmation: Bool { self == .stop || self == .restart || self == .forceStop }

    static func primary(_ state: Overview.Service.State) -> Self? {
        switch state {
        case .running: .stop
        case .paused: .resume
        case .stopped, .crashed: .start
        case .unknown: nil
        }
    }

    static func more(_ state: Overview.Service.State) -> [Self] {
        switch state {
        case .running: [.restart, .pause, .forceStop]
        case .paused: [.forceStop]
        default: []
        }
    }

    func applies(to vm: Overview.Service) -> Bool {
        self == Self.primary(vm.state) || Self.more(vm.state).contains(self)
    }
}

extension ServicesReply.VMs.VM {
    var service: Overview.Service {
        let phase: Overview.Service.State = switch state {
        case "RUNNING", "IDLE", "SHUTDOWN": .running
        case "PMSUSPENDED", "PAUSED": .paused
        case "SHUTOFF": .stopped
        case "CRASHED": .crashed
        default: .unknown
        }
        let text = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return Overview.Service(id: id, name: text.isEmpty ? id : text, state: phase, update: false)
    }
}
