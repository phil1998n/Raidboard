// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// A local overlay on the original Tower fixture. No reader or transport receives commands.
struct MachineDemo {
    typealias VM = Overview.Service

    typealias Command = VMAction

    struct Scope: Equatable {
        let session, revision, generation: UUID
        let machines: [VM]

        func allows(_ command: Command, on target: VM) -> Bool {
            machines.contains(target) &&
                (Command.primary(target.state) == command || Command.more(target.state).contains(command))
        }
    }

    struct Request: Identifiable, Equatable {
        let id = UUID()
        let scope: Scope
        let target: VM
        let command: Command
    }

    private(set) var generation = UUID()
    private(set) var pending: Request?
    private(set) var last: Request?
    private var states: [String: VM.State] = [:]

    func display(_ vm: VM) -> VM {
        guard let state = states[vm.id] else { return vm }
        return VM(id: vm.id, name: vm.name, state: state, update: false)
    }

    mutating func begin(_ command: Command, on target: VM, from scope: Scope) {
        guard pending == nil, scope.allows(command, on: target) else { return }
        pending = Request(scope: scope, target: target, command: command)
    }

    mutating func cancel(_ request: Request) {
        if pending == request { pending = nil }
    }

    mutating func confirm(_ request: Request) {
        guard pending == request else { return }
        pending = nil
        states[request.target.id] = request.command.result
        last = request
        generation = UUID()
    }
}

extension VMAction {
    var result: Overview.Service.State {
        switch self {
        case .start, .restart, .resume: .running
        case .pause: .paused
        case .stop, .forceStop: .stopped
        }
    }
}
