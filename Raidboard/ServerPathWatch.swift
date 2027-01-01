// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation
import Network
import os

/// A path is scoped to one anonymous check and its authenticated session.
/// A local server can be reachable even without a default Internet route.
final class ServerPathWatch: Sendable {
    typealias Source = @Sendable (@escaping @Sendable () -> Void) -> @Sendable () -> Void

    static func immediate(_ callback: @escaping @Sendable () -> Void) -> @Sendable () -> Void {
        callback()
        return {}
    }

    private enum State { case waiting, ready, lost, stopped }
    private let state = OSAllocatedUnfairLock(initialState: State.waiting)
    private let baseline = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingOldest(1))
    private let cancel: @Sendable () -> Void
    let signal: @Sendable () -> Void

    init(source: Source, onLoss: @escaping @Sendable () -> Void) {
        let signal: @Sendable () -> Void = { [state, sink = baseline.continuation] in
            // Mark invalid on the monitor's queue, before scheduling UI cleanup.
            // Two Wi-Fi paths need not lead to the same server.
            let previous = state.withLock { step in
                let before = step
                switch step {
                case .waiting: step = .ready
                case .ready: step = .lost
                case .lost, .stopped: break
                }
                return before
            }
            switch previous {
            case .waiting: sink.yield(()); sink.finish()
            case .ready: onLoss()
            case .lost, .stopped: break
            }
        }
        self.signal = signal
        cancel = source(signal)
    }

    func wait(for timeout: Duration) async throws {
        if state.withLock({ $0 == .waiting }) {
            do {
                try await withReadDeadline(timeout) { [stream = baseline.stream] in
                    var iterator = stream.makeAsyncIterator()
                    guard await iterator.next() != nil else { throw ReadFailure.connectionLost }
                }
            } catch ReadFailure.unavailable {
                throw ReadFailure.connectionLost
            }
        }
        try Task.checkCancellation()
        try requireCurrent()
    }

    var valid: Bool { state.withLock { $0 == .ready } }

    func requireCurrent() throws {
        guard valid else { throw ReadFailure.connectionLost }
    }

    // Only for the nonblocking send syscall. Serialize the final validity
    // check with path invalidation on the monitor's queue.
    func whileCurrent(_ send: @Sendable () -> Int) throws -> Int {
        try state.withLock { step in
            guard step == .ready else { throw ReadFailure.connectionLost }
            return send()
        }
    }

    func stop() {
        let running = state.withLock { step in
            guard step != .stopped else { return false }
            step = .stopped
            return true
        }
        if running {
            baseline.continuation.finish()
            cancel()
        }
    }

    deinit { stop() }
}
