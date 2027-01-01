// SPDX-FileCopyrightText: 2027 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Network
import Foundation

struct ConnectionProgress {
    private(set) var ready = false
    private(set) var terminal: NWError?
    private var waiting: NWError?

    mutating func record(_ state: NWConnection.State) {
        guard terminal == nil else { return }
        switch state {
        case .waiting(let error): waiting = error; ready = false
        case .ready: ready = true; waiting = nil
        case .failed(let error): terminal = error; ready = false
        default: break
        }
    }

    func failure(at phase: ConnectionDiagnostic.Stage, timedOut: Bool = true) -> ConnectionDiagnostic {
        let detail = (terminal ?? waiting).map(ConnectionDiagnostic.network)
        return ConnectionDiagnostic(phase, detail?.reason ?? .connectionLost, code: detail?.code,
                                    timeout: timedOut && terminal == nil, subsystem: detail?.stage)
    }
}
