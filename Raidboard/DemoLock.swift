// SPDX-FileCopyrightText: 2026 Philipp Niebler
// SPDX-License-Identifier: GPL-3.0-only
// Additional terms in ADDITIONAL-TERMS.md. Native iOS adaptation of Raidboard.

import Foundation

/// Local demo only. A simulated response is not device or server authentication.
struct DemoLock {
    enum Break { case ordinary, browser, documentPicker }
    enum Result { case approved, canceled, denied, unavailable, expired }

    private struct Absence {
        let start: ContinuousClock.Instant
        let limit: Duration
    }

    struct Attempt {
        let id = UUID()
        let session: UUID
        let start: ContinuousClock.Instant
        var deadline: ContinuousClock.Instant { start.advanced(by: .seconds(30)) }

        func valid(at now: ContinuousClock.Instant) -> Bool {
            start <= now && now < deadline
        }
    }

    private var absence: Absence?
    private(set) var enabled = false
    private(set) var locked = false
    private(set) var attempt: Attempt?
    private(set) var feedback: Result?

    mutating func lock() {
        enabled = true
        locked = true
        absence = nil
        attempt = nil
        feedback = nil
    }

    mutating func interrupt() {
        if attempt != nil {
            attempt = nil
            feedback = .canceled
        }
    }

    mutating func leave(at now: ContinuousClock.Instant, reason: Break) {
        guard enabled, !locked, absence == nil else { return }
        absence = Absence(start: now, limit: .seconds(reason == .documentPicker ? 300 : 30))
    }

    mutating func resume(at now: ContinuousClock.Instant) {
        guard let absence else { return }
        self.absence = nil
        let elapsed = absence.start.duration(to: now)
        if elapsed < .zero || elapsed > absence.limit { lock() }
    }

    mutating func begin(session: UUID, at now: ContinuousClock.Instant) -> UUID? {
        guard locked, attempt?.valid(at: now) != true else { return nil }
        feedback = nil
        let request = Attempt(session: session, start: now)
        attempt = request
        return request.id
    }

    mutating func finish(_ id: UUID, session: UUID, result: Result, at now: ContinuousClock.Instant) -> Bool {
        guard locked, let attempt, attempt.id == id, attempt.session == session else { return false }
        self.attempt = nil
        guard attempt.valid(at: now) else {
            feedback = .expired
            return false
        }
        guard result == .approved else {
            feedback = result
            return false
        }
        locked = false
        feedback = nil
        return true
    }
}
